import Foundation
import PDFKit
import LibriKit
import Observation

/// State for one open book: the PDF, its annotations, the current selection and layout.
@Observable
final class ReaderModel {
    let app: AppModel
    private(set) var book: Book
    let document: PDFDocument?
    let outline: [OutlineItem]

    private(set) var annotations: [Annotation] = []
    /// Tags of each highlight in this book.
    private(set) var tagMap: [UUID: [Tag]] = [:]
    /// True while the user has text selected in the PDF (shows the colour palette).
    var hasTextSelection = false
    /// The highlight the user tapped, shown in the palette for recolouring / notes / delete.
    var selectedAnnotationID: UUID?
    var currentPageIndex = 0
    /// Right-hand panel (Mac): your notes so far, or the book's notebook. Starts closed.
    var showInspector = false
    var inspectorTab: InspectorTab = .annotations

    /// ⇧⌘N / ⇧⌘B: open the panel on that tab, or close it if it's already showing.
    func togglePanel(_ tab: InspectorTab) {
        if showInspector && inspectorTab == tab {
            showInspector = false
        } else {
            inspectorTab = tab
            showInspector = true
        }
    }
    /// Set when annotations changed since the last notebook export.
    private(set) var notebookIsStale = false

    @ObservationIgnored weak var pdfView: LibriPDFView?
    /// Makes the document's pages `ThemedPage`s (PDFDocument holds its delegate weakly).
    @ObservationIgnored private let documentDelegate = ThemedDocumentDelegate()
    @ObservationIgnored private var drawn: [UUID: [PDFAnnotation]] = [:]
    @ObservationIgnored private var drawnColors: [String: String] = [:]
    @ObservationIgnored private var observation: Task<Void, Never>?
    @ObservationIgnored private var categoryObservation: Task<Void, Never>?
    @ObservationIgnored private var savePositionTask: Task<Void, Never>?

    init(app: AppModel, book: Book) {
        self.app = app
        self.book = book
        let document = PDFDocument(url: app.fileURL(for: book))
        document?.delegate = documentDelegate // before any page is loaded
        self.document = document
        self.outline = OutlineItem.items(from: document)
        self.currentPageIndex = book.lastPageIndex

        var opened = book
        opened.openedAt = Date()
        app.save(opened)
        self.book = opened

        let store = app.store
        observation = Task { [weak self] in
            do {
                var isFirst = true
                for try await list in store.observeAnnotations(bookId: book.id) {
                    guard let self else { return }
                    self.annotations = list
                    self.reloadTags()
                    self.redrawHighlights()
                    if !isFirst { self.notebookIsStale = true }
                    isFirst = false
                }
            } catch {}
        }
        categoryObservation = Task { [weak self] in
            do {
                for try await _ in store.observeCategories() { self?.redrawHighlights() }
            } catch {}
        }
    }

    func stop() {
        observation?.cancel()
        categoryObservation?.cancel()
        savePositionTask?.cancel()
        saveReadingPosition()
    }

    var selectedAnnotation: Annotation? {
        annotations.first { $0.id == selectedAnnotationID }
    }

    // MARK: PDF view wiring

    func attach(_ view: LibriPDFView) {
        pdfView = view
        view.reader = self
        view.backgroundColor = app.readingTheme.surround
        view.document = document
        applyLayout(keepPage: false)
        if let page = document?.page(at: min(book.lastPageIndex, max((document?.pageCount ?? 1) - 1, 0))) {
            view.go(to: page)
        }
        drawn.removeAll()
        redrawHighlights()
        if let jump = app.pendingJump, jump.book == book.id {
            app.pendingJump = nil
            go(to: jump)
        }
    }

    func pageChanged() {
        guard let view = pdfView, let page = view.currentPage, let document else { return }
        currentPageIndex = document.index(for: page)
        savePositionTask?.cancel()
        savePositionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveReadingPosition()
        }
    }

    private func saveReadingPosition() {
        guard book.lastPageIndex != currentPageIndex else { return }
        book.lastPageIndex = currentPageIndex
        app.save(book)
    }

    func go(to target: LibriLink.Target) {
        guard let page = document?.page(at: target.pageIndex) else { return }
        if let id = target.annotation, let annotation = annotations.first(where: { $0.id == id }) {
            go(to: annotation)
        } else if let query = app.pendingFindText, let view = pdfView, let document,
                  let match = Self.firstMatch(of: query, on: page, in: document) {
            // A search hit in the book's text: show and select the words that matched.
            view.go(to: match)
            view.setCurrentSelection(match, animate: true)
        } else {
            pdfView?.go(to: page)
        }
        app.pendingFindText = nil
    }

    /// The first place on `page` where the search words appear (falls back to the first word).
    static func firstMatch(of query: String, on page: PDFPage, in document: PDFDocument) -> PDFSelection? {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        for candidate in [query] + words where !candidate.isEmpty {
            if let hit = document.findString(candidate, withOptions: [.caseInsensitive, .diacriticInsensitive])
                .first(where: { $0.pages.contains(page) }) {
                return hit
            }
        }
        return nil
    }

    func go(to annotation: Annotation) {
        guard let view = pdfView, let page = document?.page(at: annotation.pageIndex) else { return }
        if let r = annotation.rects.first {
            let rect = CGRect(x: r.x, y: r.y, width: r.width, height: r.height).insetBy(dx: 0, dy: -80)
            view.go(to: rect, on: page)
        } else {
            view.go(to: page)
        }
        selectedAnnotationID = annotation.id
        flash(annotation)
    }

    func go(toPageIndex index: Int) {
        guard let page = document?.page(at: index) else { return }
        pdfView?.go(to: page)
    }

    // MARK: Layout (single / two pages)

    var pagesPerView: Int { book.pagesPerView }
    var isContinuous: Bool { book.isContinuous }
    var displaysAsBook: Bool { book.displaysAsBook }

    func setPagesPerView(_ n: Int) {
        guard book.pagesPerView != n else { return }
        book.pagesPerView = n
        app.save(book)
        applyLayout(keepPage: true)
    }

    func setContinuous(_ value: Bool) {
        book.isContinuous = value
        app.save(book)
        applyLayout(keepPage: true)
    }

    func setDisplaysAsBook(_ value: Bool) {
        book.displaysAsBook = value
        app.save(book)
        applyLayout(keepPage: true)
    }

    private func applyLayout(keepPage: Bool) {
        guard let view = pdfView else { return }
        let page = view.currentPage
        #if os(macOS)
        let pages = book.pagesPerView
        #else
        let pages = 1 // iPhone stays single page
        #endif
        switch (pages, book.isContinuous) {
        case (2, true): view.displayMode = .twoUpContinuous
        case (2, false): view.displayMode = .twoUp
        case (_, true): view.displayMode = .singlePageContinuous
        case (_, false): view.displayMode = .singlePage
        }
        view.displaysAsBook = pages == 2 && book.displaysAsBook
        view.displaysPageBreaks = true
        view.autoScales = true
        if keepPage, let page { view.go(to: page) }
    }

    // MARK: Highlighting

    /// Highlights the current text selection in `category`'s colour. One annotation per page touched.
    func highlightSelection(as category: LibriKit.Category) {
        guard let view = pdfView, let selection = view.currentSelection, let document else { return }
        let lines = selection.selectionsByLine()
        var created: Annotation?
        for page in selection.pages {
            let pageLines = lines.filter { $0.pages.contains(page) }
            let rects = pageLines
                .map { $0.bounds(for: page) }
                .filter { $0.width > 0.5 && $0.height > 0.5 }
            guard !rects.isEmpty else { continue }
            let quote = pageLines.compactMap(\.string).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !quote.isEmpty else { continue }
            let pageIndex = document.index(for: page)
            let (prefix, suffix) = context(for: quote, in: page.string ?? "")
            let annotation = Annotation(
                bookId: book.id,
                categoryId: category.id,
                pageIndex: pageIndex,
                pageLabel: page.label,
                chapter: OutlineItem.chapterTitle(forPage: pageIndex, in: outline),
                rects: rects.map { PageRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) },
                quote: quote,
                prefix: prefix,
                suffix: suffix
            )
            save(annotation)
            created = created ?? annotation
        }
        view.clearSelection()
        hasTextSelection = false
        if let created {
            selectedAnnotationID = created.id
            if opensNoteAfterHighlighting { view.showNoteEditor(for: created.id) }
        }
    }

    /// Open the note box next to a new highlight (Settings ▸ "Write a note after highlighting").
    var opensNoteAfterHighlighting: Bool {
        UserDefaults.standard.object(forKey: "opensNoteAfterHighlighting") as? Bool ?? true
    }

    /// Number keys 1–9: highlight the selected text in that colour, or, with no text selected,
    /// recolour the highlight you just made or clicked.
    @discardableResult
    func applyCategory(number n: Int) -> Bool {
        let list = app.pickerCategories
        guard n >= 1, n <= list.count else { return false }
        if hasTextSelection {
            highlightSelection(as: list[n - 1])
            return true
        }
        if let selected = selectedAnnotation {
            recolor(selected, to: list[n - 1])
            return true
        }
        return false
    }

    /// Kept for callers that only want to highlight a selection.
    func highlightSelection(categoryNumber n: Int) -> Bool {
        guard hasTextSelection else { return false }
        return applyCategory(number: n)
    }

    /// Saves what was typed in the note box. For a red Question the text is the question itself;
    /// for every other colour it's the note. Empty text leaves just the highlight.
    func saveInlineNote(annotationID: UUID, text: String) {
        guard var a = annotations.first(where: { $0.id == annotationID }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? nil : trimmed
        // #tags typed in the note are added to the highlight's tags.
        let hashtags = Tag.hashtags(in: trimmed)
        if !hashtags.isEmpty {
            setTags(tags(for: annotationID) + hashtags, for: annotationID)
        }
        if a.categoryId == Category.questionID {
            guard a.title != value else { return }
            a.title = value
        } else {
            guard a.note != value else { return }
            a.note = value
        }
        save(a)
    }

    // MARK: Tags

    func reloadTags() {
        tagMap = (try? app.store.tagMap(bookId: book.id)) ?? [:]
    }

    func tags(for annotationID: UUID) -> [String] {
        tagMap[annotationID]?.map(\.name) ?? []
    }

    /// All tags used in this book, for the filter menu.
    var tagsInBook: [String] {
        Array(Set(tagMap.values.flatMap { $0.map(\.name) })).sorted()
    }

    func setTags(_ names: [String], for annotationID: UUID) {
        do { try app.store.setTags(names, forAnnotation: annotationID) } catch { app.lastError = error.localizedDescription }
        reloadTags()
        notebookIsStale = true
    }

    /// The text the note box starts with for an existing highlight.
    func inlineNoteText(for annotation: Annotation) -> String {
        (annotation.categoryId == Category.questionID ? annotation.title : annotation.note) ?? ""
    }

    func recolor(_ annotation: Annotation, to category: LibriKit.Category) {
        var a = annotation
        a.categoryId = category.id
        save(a)
    }

    func update(_ annotation: Annotation) {
        save(annotation)
    }

    func delete(_ annotation: Annotation) {
        if selectedAnnotationID == annotation.id { selectedAnnotationID = nil }
        do { try app.store.deleteAnnotation(id: annotation.id) } catch { app.lastError = error.localizedDescription }
        reloadAnnotations()
    }

    private func save(_ annotation: Annotation) {
        do { try app.store.save(annotation) } catch { app.lastError = error.localizedDescription }
        reloadAnnotations()
    }

    /// Updates the page immediately after an edit, without waiting for the database observation.
    private func reloadAnnotations() {
        guard let list = try? app.store.annotations(bookId: book.id) else { return }
        annotations = list
        reloadTags()
        notebookIsStale = true
        redrawHighlights()
    }

    /// Up to 32 characters either side of the quote on its page, to re-find it in another copy.
    private func context(for quote: String, in pageText: String) -> (String?, String?) {
        let normalizedPage = pageText.replacingOccurrences(of: "\n", with: " ")
        let probe = String(quote.prefix(40))
        guard let range = normalizedPage.range(of: probe) else { return (nil, nil) }
        let before = normalizedPage[..<range.lowerBound].suffix(32)
        let endIndex = normalizedPage.index(range.lowerBound, offsetBy: min(quote.count, normalizedPage.distance(from: range.lowerBound, to: normalizedPage.endIndex)))
        let after = normalizedPage[endIndex...].prefix(32)
        return (before.isEmpty ? nil : String(before), after.isEmpty ? nil : String(after))
    }

    // MARK: Drawing highlights on the pages

    /// Syncs PDFKit highlight annotations with the database rows (display only: the PDF file is never modified).
    func redrawHighlights() {
        guard let document, pdfView != nil else { return }
        let colors = Dictionary(uniqueKeysWithValues: app.categories.map { ($0.id, $0.colorHex) })
        let colorsChanged = colors != drawnColors
        drawnColors = colors

        let current = Dictionary(uniqueKeysWithValues: annotations.map { ($0.id, $0) })
        // Remove deleted ones, and everything if colours changed.
        for (id, pdfAnnotations) in drawn where current[id] == nil || colorsChanged {
            for a in pdfAnnotations { a.page?.removeAnnotation(a) }
            drawn[id] = nil
        }
        for annotation in annotations {
            let hex = colors[annotation.categoryId] ?? colors[Category.highlightID] ?? "#C4C9D2"
            if let existing = drawn[annotation.id] {
                // Category may have changed.
                let want = PlatformColor(hex: hex, alpha: 0.38)
                if existing.first?.color != want {
                    existing.forEach { $0.color = want }
                }
                continue
            }
            guard let page = document.page(at: annotation.pageIndex) else { continue }
            var made: [PDFAnnotation] = []
            for r in PageRect.highlightRects(annotation.rects) {
                let rect = CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
                let highlight = LibriHighlight(bounds: rect, forType: .highlight, withProperties: nil)
                highlight.color = PlatformColor(hex: hex, alpha: 0.38)
                highlight.userName = annotation.id.uuidString
                page.addAnnotation(highlight)
                made.append(highlight)
            }
            drawn[annotation.id] = made
        }
    }

    /// Repaints the pages after the reading theme changes, staying at the same spot.
    func refreshTheme() {
        guard let view = pdfView else { return }
        view.backgroundColor = app.readingTheme.surround
        // Swapping the document is what makes PDFKit drop its cached page tiles. Keep the reader's
        // zoom and place across it: resetting to "fit" here left zoom stuck until the book reopened.
        let destination = view.currentDestination
        let page = view.currentPage
        let fitsToWindow = view.autoScales
        let scale = view.scaleFactor
        view.document = nil
        view.document = document
        view.autoScales = fitsToWindow
        if !fitsToWindow { view.scaleFactor = scale }
        if let destination, destination.page != nil { view.go(to: destination) } else if let page { view.go(to: page) }
    }

    /// Finds the Libri highlight under a point in view coordinates.
    func annotationID(at point: CGPoint, in view: PDFView) -> UUID? {
        guard let page = view.page(for: point, nearest: false) else { return nil }
        let pagePoint = view.convert(point, to: page)
        for (id, pdfAnnotations) in drawn where pdfAnnotations.contains(where: { $0.page == page && $0.bounds.insetBy(dx: -1, dy: -2).contains(pagePoint) }) {
            return id
        }
        return nil
    }

    private func flash(_ annotation: Annotation) {
        guard let pdfAnnotations = drawn[annotation.id] else { return }
        let original = pdfAnnotations.first?.color
        let hex = app.category(id: annotation.categoryId).colorHex
        pdfAnnotations.forEach { $0.color = PlatformColor(hex: hex, alpha: 0.75) }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard self != nil else { return }
            pdfAnnotations.forEach { $0.color = original ?? PlatformColor(hex: hex, alpha: 0.38) }
        }
    }

    // MARK: Notebook

    func exportNotebookIfNeeded() {
        guard notebookIsStale else { return }
        // The book was removed or deleted while open: its notebook was already written (or
        // deliberately deleted), so don't overwrite it.
        guard let current = try? app.store.book(id: book.id), current.removedAt == nil else { return }
        if app.exportNotebook(for: book) != nil { notebookIsStale = false }
    }

    @discardableResult
    func exportNotebook() -> URL? {
        let url = app.exportNotebook(for: book)
        if url != nil { notebookIsStale = false }
        return url
    }
}

// MARK: - Outline

struct OutlineItem: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let pageIndex: Int?
    let children: [OutlineItem]?

    static func items(from document: PDFDocument?) -> [OutlineItem] {
        guard let document, let root = document.outlineRoot else { return [] }
        return children(of: root, in: document)
    }

    private static func children(of node: PDFOutline, in document: PDFDocument) -> [OutlineItem] {
        (0..<node.numberOfChildren).compactMap { i in
            guard let child = node.child(at: i) else { return nil }
            let page = child.destination?.page.map { document.index(for: $0) }
            let kids = children(of: child, in: document)
            return OutlineItem(title: child.label ?? "Untitled", pageIndex: page, children: kids.isEmpty ? nil : kids)
        }
    }

    /// Title of the top-level outline entry whose start page is at or before `page`.
    static func chapterTitle(forPage page: Int, in items: [OutlineItem]) -> String? {
        items.filter { ($0.pageIndex ?? Int.max) <= page }
            .max { ($0.pageIndex ?? 0) < ($1.pageIndex ?? 0) }?.title
    }
}
