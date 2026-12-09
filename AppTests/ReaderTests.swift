import XCTest
import PDFKit
import ImageIO
import LibriKit
@testable import Libri

@MainActor
final class ReaderTests: XCTestCase {
    var app: AppModel!
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        app = AppModel(store: try LibriStore(),
                       booksDirectory: tmp.appendingPathComponent("Books"),
                       notebooksDirectory: tmp.appendingPathComponent("Notebooks"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func importSample() throws -> Book {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "systems-sampler", withExtension: "pdf"))
        return try XCTUnwrap(app.importPDF(from: url))
    }

    private func openReader(_ book: Book) -> (ReaderModel, LibriPDFView) {
        let reader = ReaderModel(app: app, book: book)
        let view = LibriPDFView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        reader.attach(view)
        return (reader, view)
    }

    private func select(_ text: String, in view: LibriPDFView) throws {
        let selection = try XCTUnwrap(view.document?.findString(text, withOptions: []).first)
        view.setCurrentSelection(selection, animate: false)
        // The notification-driven flag, set directly here since there is no window.
        (view.reader)?.hasTextSelection = true
    }

    func testImportReadsMetadataAndDeduplicates() throws {
        let book = try importSample()
        XCTAssertEqual(book.title, "Systems Sampler")
        XCTAssertEqual(book.author, "Libri Test")
        XCTAssertEqual(book.pageCount, 6)
        let again = try importSample()
        XCTAssertEqual(again.id, book.id, "same file imports once")
    }

    func testBooksGetReadableFileNamesInTheBooksFolder() throws {
        let book = try importSample()
        XCTAssertEqual(book.fileName, "Systems Sampler — Libri Test.pdf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.booksDirectory.appendingPathComponent(book.fileName).path))
        XCTAssertEqual(app.readableFileName(title: "Systems Sampler", author: "Libri Test"),
                       "Systems Sampler — Libri Test (2).pdf", "names never collide")
    }

    func testOldLibraryIsMovedIntoTheBooksFolder() throws {
        // A book stored the old way: "UUID.pdf" in a private folder.
        let legacy = tmp.appendingPathComponent("OldBooks", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "systems-sampler", withExtension: "pdf"))
        let id = UUID()
        try FileManager.default.copyItem(at: source, to: legacy.appendingPathComponent("\(id.uuidString).pdf"))
        try app.store.save(Book(id: id, title: "Old Book", author: nil, contentHash: "x",
                                fileName: "\(id.uuidString).pdf", pageCount: 6))

        app.moveBooks(from: legacy)

        let moved = try XCTUnwrap(app.store.book(id: id))
        XCTAssertEqual(moved.fileName, "Old Book.pdf")
        XCTAssertNotNil(PDFDocument(url: app.fileURL(for: moved)), "opens from the new place")
        XCTAssertEqual(app.fileURL(for: moved).deletingLastPathComponent().standardizedFileURL,
                       app.booksDirectory.standardizedFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path), "empty old folder is removed")
    }

    func testHighlightAsConceptSavesAnchorAndDrawsBlue() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        try select("stock is the memory of the history", in: view)
        reader.highlightSelection(as: app.category(id: Category.conceptID))

        let saved = try app.store.annotations(bookId: book.id)
        XCTAssertEqual(saved.count, 1)
        let a = try XCTUnwrap(saved.first)
        XCTAssertEqual(a.categoryId, "concept")
        XCTAssertEqual(a.pageIndex, 0)
        XCTAssertEqual(a.chapter, "1. The Basics")
        XCTAssertTrue(a.quote.contains("memory of the history"))
        XCTAssertFalse(a.rects.isEmpty)
        XCTAssertNotNil(a.suffix)

        reader.redrawHighlights()
        let drawn = view.document!.page(at: 0)!.annotations.filter { $0.userName == a.id.uuidString }
        XCTAssertFalse(drawn.isEmpty)
        XCTAssertEqual(drawn.first?.color.hexComponents, PlatformColor(hex: "#3B82F6").hexComponents)
    }

    func testNumberKeysMapToCategoriesInOrder() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        try select("balancing feedback loop", in: view)
        XCTAssertTrue(reader.highlightSelection(categoryNumber: 2)) // 2 = Idea (yellow)
        try select("Resilience is a measure", in: view)
        XCTAssertTrue(reader.highlightSelection(categoryNumber: 3)) // 3 = Question (red)
        let ids = try app.store.annotations(bookId: book.id).map(\.categoryId)
        XCTAssertEqual(ids, ["idea", "question"])
        XCTAssertFalse(reader.highlightSelection(categoryNumber: 1), "no selection, nothing happens")
    }

    func testNumberKeysRecolourTheHighlightJustMade() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        try select("balancing feedback loop", in: view)
        XCTAssertTrue(reader.applyCategory(number: 1))          // highlight as Concept
        XCTAssertFalse(reader.hasTextSelection)
        XCTAssertNotNil(reader.selectedAnnotationID, "new highlight stays selected")
        XCTAssertTrue(reader.applyCategory(number: 2))          // switch to Idea
        XCTAssertTrue(reader.applyCategory(number: 3))          // switch to Question
        let saved = try app.store.annotations(bookId: book.id)
        XCTAssertEqual(saved.count, 1, "recolouring doesn't create new highlights")
        XCTAssertEqual(saved.first?.categoryId, "question")
        reader.selectedAnnotationID = nil
        XCTAssertFalse(reader.applyCategory(number: 1), "nothing selected, nothing happens")
    }

    func testInlineNoteSavesNoteOrQuestion() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        try select("Resilience is a measure", in: view)
        reader.applyCategory(number: 2) // Idea
        let idea = try XCTUnwrap(reader.selectedAnnotationID)
        reader.saveInlineNote(annotationID: idea, text: "  Try this at work  ")
        try select("Self-organization is the capacity", in: view)
        reader.applyCategory(number: 3) // Question
        let question = try XCTUnwrap(reader.selectedAnnotationID)
        reader.saveInlineNote(annotationID: question, text: "How is this measured?")
        try select("balancing feedback loop", in: view)
        reader.applyCategory(number: 1) // Concept, note left empty
        let plain = try XCTUnwrap(reader.selectedAnnotationID)
        reader.saveInlineNote(annotationID: plain, text: "   ")

        let byID = Dictionary(uniqueKeysWithValues: try app.store.annotations(bookId: book.id).map { ($0.id, $0) })
        XCTAssertEqual(byID[idea]?.note, "Try this at work")
        XCTAssertEqual(byID[question]?.title, "How is this measured?")
        XCTAssertNil(byID[question]?.note)
        XCTAssertNil(byID[plain]?.note)
        XCTAssertEqual(reader.inlineNoteText(for: byID[question]!), "How is this measured?")
    }

    func testNotesShortcutTogglesPanel() throws {
        let (reader, _) = openReader(try importSample())
        XCTAssertFalse(reader.showInspector, "panel starts closed")
        reader.togglePanel(.annotations)                 // ⇧⌘N
        XCTAssertTrue(reader.showInspector)
        XCTAssertEqual(reader.inspectorTab, .annotations)
        reader.togglePanel(.notebook)                    // ⇧⌘B switches tab, stays open
        XCTAssertTrue(reader.showInspector)
        XCTAssertEqual(reader.inspectorTab, .notebook)
        reader.togglePanel(.notebook)                    // ⇧⌘B again closes
        XCTAssertFalse(reader.showInspector)
    }

    func testRemovingBookKeepsNotesAndReaddingRestoresThem() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        try select("Resilience is a measure", in: view)
        reader.applyCategory(number: 2)
        let id = try XCTUnwrap(reader.selectedAnnotationID)
        reader.saveInlineNote(annotationID: id, text: "Keep me")

        // Remove while the book is open, then close it: the notebook must not be blanked.
        app.remove(book)
        let notebook = app.notebookURL(for: book)
        let before = try String(contentsOf: notebook, encoding: .utf8)
        XCTAssertTrue(before.contains("Keep me"))
        reader.exportNotebookIfNeeded()
        reader.stop()
        XCTAssertEqual(try String(contentsOf: notebook, encoding: .utf8), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.fileURL(for: book).path), "PDF copy removed")
        XCTAssertTrue(try app.store.books().isEmpty)

        // Adding the same PDF again brings the book and its notes back.
        let again = try importSample()
        XCTAssertEqual(again.id, book.id)
        XCTAssertNil(again.removedAt)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.fileURL(for: again).path))
        XCTAssertEqual(try app.store.annotations(bookId: book.id).first?.note, "Keep me")
    }

    func testDeleteWithNotesRemovesEverythingButTheNotebookFile() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        try select("Resilience is a measure", in: view)
        reader.applyCategory(number: 1)
        let url = try XCTUnwrap(reader.exportNotebook())
        app.deleteWithNotes(book)
        XCTAssertTrue(try app.store.annotations(bookId: book.id).isEmpty)
        XCTAssertNil(try app.store.book(id: book.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "exported notebook is left alone")
    }

    func testRecolourMovesCategoryAndHitTestFindsHighlight() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        try select("Self-organization is the capacity", in: view)
        reader.highlightSelection(as: app.category(id: Category.ideaID))
        var a = try XCTUnwrap(try app.store.annotations(bookId: book.id).first)
        reader.recolor(a, to: app.category(id: Category.questionID))
        a = try XCTUnwrap(try app.store.annotations(bookId: book.id).first)
        XCTAssertEqual(a.categoryId, "question")
        reader.delete(a)
        XCTAssertTrue(try app.store.annotations(bookId: book.id).isEmpty)
    }

    func testTwoPageLayoutIsRememberedPerBook() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        #if os(macOS)
        reader.setPagesPerView(2)
        XCTAssertEqual(view.displayMode, .twoUpContinuous)
        XCTAssertTrue(view.displaysAsBook)
        reader.setDisplaysAsBook(false)
        XCTAssertFalse(view.displaysAsBook)
        reader.setPagesPerView(1)
        XCTAssertEqual(view.displayMode, .singlePageContinuous)
        reader.setPagesPerView(2)
        let stored = try XCTUnwrap(try app.store.book(id: book.id))
        XCTAssertEqual(stored.pagesPerView, 2)
        XCTAssertFalse(stored.displaysAsBook)
        // Reopening applies the saved layout.
        let (_, view2) = openReader(stored)
        XCTAssertEqual(view2.displayMode, .twoUpContinuous)
        #else
        reader.setPagesPerView(2)
        XCTAssertEqual(view.displayMode, .singlePageContinuous, "iPhone stays single page")
        #endif
    }

    func testNotebookExportGroupsByColourCategory() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        try select("A stock is the foundation", in: view)
        reader.highlightSelection(as: app.category(id: Category.conceptID))
        try select("Delays in feedback loops cause oscillations", in: view)
        reader.highlightSelection(as: app.category(id: Category.ideaID))
        try select("Self-organization is the capacity", in: view)
        reader.highlightSelection(as: app.category(id: Category.questionID))

        let url = try XCTUnwrap(reader.exportNotebook())
        let md = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(url.lastPathComponent, "Systems Sampler — Libri Test.md")
        let c = try XCTUnwrap(md.range(of: "## 🟦 Concepts")).lowerBound
        let i = try XCTUnwrap(md.range(of: "## 🟨 Ideas")).lowerBound
        let q = try XCTUnwrap(md.range(of: "## 🟥 Questions")).lowerBound
        XCTAssertTrue(c < i && i < q)
        XCTAssertTrue(md.contains("### Needs clarification"))
        XCTAssertTrue(md.contains("libri://open?book=\(book.id.uuidString)&page=5"))
        XCTAssertTrue(md.contains("### Chapter by chapter"))
    }
    // MARK: Search, tags and filters

    private func indexText(of book: Book) throws {
        let doc = try XCTUnwrap(PDFDocument(url: app.fileURL(for: book)))
        let pages = (0..<doc.pageCount).map { doc.page(at: $0)?.string ?? "" }
        try app.store.indexPageText(bookId: book.id, pages: pages)
    }

    func testHashtagsInInlineNoteBecomeTags() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        try select("Resilience is a measure", in: view)
        reader.applyCategory(number: 3) // Question
        let id = try XCTUnwrap(reader.selectedAnnotationID)
        reader.saveInlineNote(annotationID: id, text: "How is this measured? #exam #Ch2")
        XCTAssertEqual(reader.tags(for: id), ["ch2", "exam"])
        let md = try XCTUnwrap(app.notebookMarkdown(for: book))
        XCTAssertTrue(md.contains("#ch2 #exam"), "tags carry into the notebook")
    }

    func testSearchFindsNotesAndBookTextAndFiltersByColourTagAndChapter() throws {
        let book = try importSample()
        try indexText(of: book)
        let (reader, view) = openReader(book)
        try select("Resilience is a measure", in: view)
        reader.applyCategory(number: 3) // red Question
        let question = try XCTUnwrap(reader.selectedAnnotationID)
        reader.saveInlineNote(annotationID: question, text: "Ask about recovery time #exam")
        try select("balancing feedback loop", in: view)
        reader.applyCategory(number: 1) // blue Concept
        let concept = try XCTUnwrap(reader.selectedAnnotationID)
        reader.saveInlineNote(annotationID: concept, text: "Thermostat example")

        // Words in a note
        var r = try app.store.search("recovery")
        XCTAssertEqual(r.notes.map(\.annotation.id), [question])
        XCTAssertTrue(r.notes[0].snippet.contains("**recovery**"))
        // Words only in the book's text
        r = try app.store.search("stock memory", filter: SearchFilter(bookId: book.id))
        XCTAssertTrue(r.notes.isEmpty)
        XCTAssertEqual(r.pages.first?.pageIndex, 0)
        // Only red questions, no query
        r = try app.store.search("", filter: SearchFilter(categoryIds: [Category.questionID]))
        XCTAssertEqual(r.notes.map(\.annotation.id), [question])
        // By tag
        r = try app.store.search("", filter: SearchFilter(tagNames: ["exam"]))
        XCTAssertEqual(r.notes.map(\.annotation.id), [question])
        // By chapter
        let chapter = try XCTUnwrap(app.store.annotations(bookId: book.id).first { $0.id == concept }?.chapter)
        r = try app.store.search("", filter: SearchFilter(bookId: book.id, chapter: chapter))
        XCTAssertTrue(r.notes.contains { $0.annotation.id == concept })
        XCTAssertFalse(r.notes.contains { $0.annotation.id == question && $0.annotation.chapter != chapter })
    }

    func testOpeningABookTextHitSelectsTheMatchedWords() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        app.pendingFindText = "memory of the history"
        reader.go(to: LibriLink.Target(book: book.id, pageIndex: 0))
        let selected = try XCTUnwrap(view.currentSelection?.string)
        XCTAssertTrue(selected.lowercased().contains("memory of the history"))
        XCTAssertNil(app.pendingFindText)
    }

    // MARK: Reading themes

    /// Renders page 1 at 2× and returns its pixels (RGBA, origin top-left).
    private func render(_ page: PDFPage) -> (CGImage, (Int, Int) -> [Int]) {
        let box = page.bounds(for: .cropBox)
        let w = Int(box.width * 2), h = Int(box.height * 2)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        page.draw(with: .cropBox, to: ctx)
        let image = ctx.makeImage()!
        // Copy the pixels out: the context (and its buffer) goes away when this returns.
        let data = Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        return (image, { x, y in
            let i = (y * w + x) * 4 // bitmap memory starts at the top row
            return [Int(data[i]), Int(data[i + 1]), Int(data[i + 2])]
        })
    }

    func testReadingThemesTonePageButKeepHighlightColours() throws {
        let book = try importSample()
        let (reader, view) = openReader(book)
        XCTAssertTrue(view.document?.page(at: 0) is ThemedPage)
        try select("stock is the memory of the history", in: view)
        reader.highlightSelection(as: app.category(id: Category.conceptID))
        let a = try XCTUnwrap(app.store.annotations(bookId: book.id).first)
        reader.redrawHighlights()
        let page = try XCTUnwrap(view.document?.page(at: 0))
        let r = try XCTUnwrap(PageRect.highlightRects(a.rects).first)
        let box = page.bounds(for: .cropBox)
        // A blank margin point, and a point inside the highlight (in pixels, top-left origin).
        let margin = (20, 20)
        let mark = (Int((r.x - box.minX + 3) * 2), Int((box.maxY - (r.y + r.height / 2)) * 2))

        app.matteTexture = false
        let out = FileManager.default.temporaryDirectory
        for theme in ReadingTheme.allCases {
            app.readingTheme = theme
            let (image, pixel) = render(page)
            let bg = pixel(margin.0, margin.1)
            let want = [theme.page.0, theme.page.1, theme.page.2].map { Int(($0 * 255).rounded()) }
            for (got, exp) in zip(bg, want) { XCTAssertEqual(got, exp, accuracy: 3, "\(theme) page colour") }
            let hl = pixel(mark.0, mark.1)
            XCTAssertGreaterThan(hl[2], hl[0] + 25, "\(theme): highlight still reads as blue \(hl)")
            let url = out.appendingPathComponent("libri-theme-\(theme.rawValue).png")
            if let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, image, nil); CGImageDestinationFinalize(dest)
            }
            print("THEME_PNG", url.path)
        }
        app.matteTexture = true
        app.readingTheme = .eInk
        let (image, _) = render(page)
        let url = out.appendingPathComponent("libri-theme-paper-matte.png")
        if let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, image, nil); CGImageDestinationFinalize(dest)
        }
        print("THEME_PNG", url.path)
    }

    func testChangingPageToneKeepsZoomWorking() throws {
        let (reader, view) = openReader(try importSample())
        app.activeReader = reader
        #if os(macOS)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        #else
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        window.addSubview(view)
        #endif
        _ = window
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        view.zoomIn(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let zoomed = view.scaleFactor
        app.readingTheme = .night
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(view.scaleFactor, zoomed, accuracy: 0.01, "changing tone keeps your zoom")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        // Zoom the way a person does (⌘+ / pinch both go through zoomIn), then let layout run.
        let fit = view.scaleFactor
        view.zoomIn(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertGreaterThan(view.scaleFactor, fit * 1.1, "zoom in still works after changing tone")
        view.zoomOut(nil); view.zoomOut(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertLessThan(view.scaleFactor, fit * 0.95, "zoom out still works after changing tone")
        _ = reader
        app.readingTheme = .eInk
    }

    func testThemeKeyCyclesAndIsRemembered() throws {
        app.readingTheme = .original
        app.cycleReadingTheme()
        XCTAssertEqual(app.readingTheme, .eInk)
        app.cycleReadingTheme()
        XCTAssertEqual(app.readingTheme, .softWhite)
        app.cycleReadingTheme()
        XCTAssertEqual(app.readingTheme, .sage)
        app.cycleReadingTheme()
        XCTAssertEqual(app.readingTheme, .night)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "readingTheme"), "night")
        app.cycleReadingTheme()
        XCTAssertEqual(app.readingTheme, .original)
        XCTAssertEqual(PageStyle.current.theme, .original)
        XCTAssertEqual(ReadingTheme(saved: "paper"), .eInk, "the old warm tone maps to E-ink")
        app.readingTheme = .eInk
    }
}

private extension PlatformColor {
    var hexComponents: [Int] {
        #if os(macOS)
        let c = usingColorSpace(.sRGB)!
        return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(round($0 * 255)) }
        #else
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map { Int(round($0 * 255)) }
        #endif
    }

}
