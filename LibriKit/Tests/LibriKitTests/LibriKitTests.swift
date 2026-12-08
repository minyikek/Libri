import Foundation
import Testing
@testable import LibriKit

@Suite struct StoreTests {
    @Test func seedsBuiltInCategoriesWithCoreColours() throws {
        let store = try LibriStore()
        let categories = try store.categories()
        #expect(categories.count == Category.builtIns.count)
        #expect(categories.prefix(3).map(\.id) == ["concept", "idea", "question"])
        #expect(categories.first { $0.id == "concept" }?.colorHex == "#3B82F6") // blue
        #expect(categories.first { $0.id == "idea" }?.colorHex == "#FACC15")    // yellow
        #expect(categories.first { $0.id == "question" }?.colorHex == "#EF4444") // red
    }

    @Test func savesBooksAndAnnotationsInReadingOrder() throws {
        let store = try LibriStore()
        let book = Book(title: "Test", contentHash: "abc", fileName: "abc.pdf", pageCount: 10)
        try store.save(book)

        let lower = Annotation(bookId: book.id, categoryId: "idea", pageIndex: 2,
                               rects: [PageRect(x: 50, y: 100, width: 200, height: 12)], quote: "lower")
        let upper = Annotation(bookId: book.id, categoryId: "concept", pageIndex: 2,
                               rects: [PageRect(x: 50, y: 600, width: 200, height: 12)], quote: "upper")
        let earlier = Annotation(bookId: book.id, categoryId: "question", pageIndex: 0,
                                 rects: [PageRect(x: 50, y: 10, width: 200, height: 12)], quote: "earlier")
        for a in [lower, upper, earlier] { try store.save(a) }

        let loaded = try store.annotations(bookId: book.id)
        #expect(loaded.map(\.quote) == ["earlier", "upper", "lower"])
        #expect(loaded[1].rects == upper.rects)
    }

    @Test func remembersLayoutPerBook() throws {
        let store = try LibriStore()
        var book = Book(title: "Spread", contentHash: "h", fileName: "h.pdf", pageCount: 4)
        try store.save(book)
        book.pagesPerView = 2
        book.displaysAsBook = false
        try store.save(book)
        let reloaded = try #require(try store.book(id: book.id))
        #expect(reloaded.pagesPerView == 2)
        #expect(reloaded.displaysAsBook == false)
    }

    @Test func removingBookKeepsNotesAndRestoreBringsItBack() throws {
        let store = try LibriStore()
        let book = Book(title: "Kept", contentHash: "k", fileName: "k.pdf", pageCount: 1)
        try store.save(book)
        try store.save(Annotation(bookId: book.id, categoryId: "idea", pageIndex: 0, rects: [], quote: "x", note: "mine"))
        try store.removeBook(id: book.id)
        #expect(try store.books().isEmpty, "removed books leave the library")
        #expect(try store.annotations(bookId: book.id).count == 1, "notes are kept")
        #expect(try store.book(contentHash: "k")?.removedAt != nil, "still found by its file")
        try store.restoreBook(id: book.id)
        #expect(try store.books().map(\.id) == [book.id])
        #expect(try store.annotations(bookId: book.id).first?.note == "mine")
    }

    @Test func deletingBookDeletesItsAnnotations() throws {
        let store = try LibriStore()
        let book = Book(title: "Gone", contentHash: "g", fileName: "g.pdf", pageCount: 1)
        try store.save(book)
        try store.save(Annotation(bookId: book.id, categoryId: "idea", pageIndex: 0, rects: [], quote: "x"))
        try store.deleteBook(id: book.id)
        #expect(try store.annotations(bookId: book.id).isEmpty)
    }

    @Test func recolouringCategoryPersists() throws {
        let store = try LibriStore()
        var idea = try #require(try store.categories().first { $0.id == "idea" })
        idea.colorHex = "#FFAA00"
        try store.save(idea)
        #expect(try store.categories().first { $0.id == "idea" }?.colorHex == "#FFAA00")
        try store.resetBuiltInCategories()
        #expect(try store.categories().first { $0.id == "idea" }?.colorHex == "#FACC15")
    }
}

@Suite struct NotebookTests {
    let book = Book(id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
                    title: "Thinking in Systems", author: "Donella Meadows",
                    contentHash: "deadbeef", fileName: "x.pdf", pageCount: 200)

    func a(_ category: String, page: Int, y: Double = 500, quote: String, title: String? = nil,
           note: String? = nil, resolved: Bool = false, chapter: String? = nil) -> Annotation {
        Annotation(bookId: book.id, categoryId: category, pageIndex: page, pageLabel: nil, chapter: chapter,
                   rects: [PageRect(x: 10, y: y, width: 100, height: 10)], quote: quote,
                   title: title, note: note, isResolved: resolved)
    }

    @Test func groupsByCategoryInColourOrder() {
        let notes = [
            a("question", page: 5, quote: "the system adjusts to the goal"),
            a("idea", page: 3, quote: "delays cause overshoot", note: "Apply to hiring"),
            a("concept", page: 1, quote: "A stock is the memory of flows", title: "Stock", note: "Something that accumulates"),
        ]
        let md = NotebookRenderer.render(book: book, annotations: notes, categories: Category.builtIns,
                                         exportedAt: Date(timeIntervalSince1970: 0), timeZone: .gmt)
        let concepts = md.range(of: "## 🟦 Concepts")!.lowerBound
        let ideas = md.range(of: "## 🟨 Ideas")!.lowerBound
        let questions = md.range(of: "## 🟥 Questions")!.lowerBound
        #expect(concepts < ideas && ideas < questions)
        #expect(md.contains("### Stock\nSomething that accumulates"))
        #expect(md.contains("### Needs clarification"))
        #expect(md.contains("libri://open?book=11111111-2222-3333-4444-555555555555&page=2&a="))
        #expect(md.contains("title: \"Thinking in Systems\""))
        #expect(md.contains("exported: 1970-01-01T00:00:00Z"))
        #expect(!md.contains("Look backs"), "empty categories are left out")
    }

    @Test func questionsSplitIntoClarifyOpenAndAnswered() {
        let notes = [
            a("question", page: 1, quote: "unclear passage"),
            a("question", page: 2, quote: "loop text", title: "Why does it overshoot?"),
            a("question", page: 3, quote: "reinforcing", title: "What is reinforcing?", note: "Amplifies itself", resolved: true),
        ]
        let md = NotebookRenderer.render(book: book, annotations: notes, categories: Category.builtIns)
        #expect(md.contains("### Needs clarification\n- “unclear passage”"))
        #expect(md.contains("- [ ] Why does it overshoot?"))
        #expect(md.contains("- [x] What is reinforcing? — Amplifies itself"))
        #expect(md.contains("**Still to clarify:** 2 open questions"))
    }

    @Test func usesPrintedPageLabels() {
        var note = a("keyQuote", page: 11, quote: "Hello")
        note.pageLabel = "xii"
        let md = NotebookRenderer.render(book: book, annotations: [note], categories: Category.builtIns)
        #expect(md.contains("[p. xii]"))
    }

    @Test func longSectionsGetChapterHeadings() {
        var notes: [Annotation] = []
        for i in 0..<12 {
            notes.append(a("idea", page: i, quote: "idea \(i)", chapter: i < 6 ? "1. Basics" : "2. Zoo"))
        }
        let md = NotebookRenderer.render(book: book, annotations: notes, categories: Category.builtIns)
        #expect(md.contains("#### 1. Basics"))
        #expect(md.contains("#### 2. Zoo"))
        #expect(md.contains("### Chapter by chapter"))
    }

    @Test func hiddenCategoriesAreSkipped() {
        var cats = Category.builtIns
        cats[1].isHidden = true // idea
        let md = NotebookRenderer.render(book: book, annotations: [a("idea", page: 0, quote: "x")], categories: cats)
        #expect(!md.contains("Ideas"))
    }

    @Test func fileNameIsSafe() {
        let b = Book(title: "A/B: C?", author: "Me", contentHash: "", fileName: "", pageCount: 1)
        #expect(NotebookRenderer.fileName(for: b) == "A-B- C- — Me.md")
    }

    @Test func deepLinksRoundTrip() throws {
        let id = UUID()
        let url = LibriLink.url(book: book.id, pageIndex: 41, annotation: id)
        let target = try #require(LibriLink.parse(url))
        #expect(target.book == book.id && target.pageIndex == 41 && target.annotation == id)
    }
}

@Suite struct HighlightGeometryTests {
    @Test func neighbouringLinesNoLongerOverlap() {
        // Two lines of 15pt text, each selection box 20pt tall but only 17pt apart.
        let line1 = PageRect(x: 72, y: 700, width: 400, height: 20)
        let line2 = PageRect(x: 72, y: 683, width: 380, height: 20)
        let out = PageRect.highlightRects([line2, line1])
        #expect(out.count == 2)
        #expect(out[0].minY >= out[1].maxY - 0.0001, "top line sits above the next line")
        #expect(out.allSatisfy { $0.height < 20 })
    }

    @Test func singleLineIsTrimmedToText() {
        let out = PageRect.highlightRects([PageRect(x: 0, y: 100, width: 50, height: 20)])
        #expect(out.count == 1)
        #expect(abs(out[0].height - 20 * (1 - 0.14 - 0.08)) < 0.001)
        #expect(abs(out[0].y - (100 + 20 * 0.08)) < 0.001)
    }

    @Test func sideBySideColumnsAreLeftAlone() {
        let left = PageRect(x: 50, y: 500, width: 200, height: 20)
        let right = PageRect(x: 320, y: 495, width: 200, height: 20)
        let out = PageRect.highlightRects([left, right])
        #expect(out.allSatisfy { abs($0.height - 20 * 0.78) < 0.001 })
    }
}

@Suite struct SearchAndTagTests {
    func setup() throws -> (LibriStore, Book, Book) {
        let store = try LibriStore()
        let a = Book(title: "Systems", contentHash: "a", fileName: "a.pdf", pageCount: 3)
        let b = Book(title: "Habits", contentHash: "b", fileName: "b.pdf", pageCount: 2)
        try store.save(a); try store.save(b)
        try store.indexPageText(bookId: a.id, pages: ["Stocks and flows", "Feedback loops oscillate with delays", ""])
        try store.indexPageText(bookId: b.id, pages: ["Habits compound like interest", "Feedback from cues"])
        return (store, a, b)
    }

    @Test func findsBookTextAcrossBooksAndInOneBook() throws {
        let (store, a, b) = try setup()
        let all = try store.search("feedback")
        #expect(Set(all.pages.map(\.book.id)) == [a.id, b.id])
        let one = try store.search("feedb", filter: SearchFilter(bookId: a.id)) // prefix match
        #expect(one.pages.map(\.pageIndex) == [1])
        #expect(one.pages.first?.snippet.contains("**Feedback**") == true)
        #expect(try store.isPageTextIndexed(bookId: a.id))
    }

    @Test func findsNotesAndFiltersByCategoryChapterAndTag() throws {
        let (store, a, b) = try setup()
        let q1 = Annotation(bookId: a.id, categoryId: "question", pageIndex: 2, chapter: "Chapter 3",
                            rects: [], quote: "why do delays cause overshoot", title: "Overshoot?")
        let q2 = Annotation(bookId: a.id, categoryId: "question", pageIndex: 0, chapter: "Chapter 1",
                            rects: [], quote: "what is a stock")
        let idea = Annotation(bookId: a.id, categoryId: "idea", pageIndex: 2, chapter: "Chapter 3",
                              rects: [], quote: "delays matter", note: "use in planning")
        let other = Annotation(bookId: b.id, categoryId: "question", pageIndex: 0, rects: [], quote: "delays again")
        for x in [q1, q2, idea, other] { try store.save(x) }
        try store.setTags(["#Exam", "planning"], forAnnotation: q1.id)
        try store.setTags(["planning"], forAnnotation: idea.id)

        // Text search over quote, title and note
        #expect(Set(try store.search("delays").notes.map(\.id)) == [q1.id, idea.id, other.id])
        #expect(try store.search("planning").notes.map(\.id) == [idea.id])

        // "Only red Questions from Chapter 3" — no text needed
        let red3 = try store.search("", filter: SearchFilter(bookId: a.id, categoryIds: ["question"], chapter: "Chapter 3"))
        #expect(red3.notes.map(\.id) == [q1.id])
        #expect(red3.pages.isEmpty)

        // Tags (case-insensitive, any of)
        #expect(Set(try store.search("", filter: SearchFilter(tagNames: ["PLANNING"])).notes.map(\.id)) == [q1.id, idea.id])
        #expect(try store.search("", filter: SearchFilter(tagNames: ["exam"])).notes.map(\.id) == [q1.id])
        #expect(try store.tagMap(bookId: a.id)[q1.id]?.map(\.name) == ["exam", "planning"])
        #expect(try store.allTags().map(\.name) == ["exam", "planning"])

        // Removing tags cleans up unused ones
        try store.setTags([], forAnnotation: q1.id)
        #expect(try store.allTags().map(\.name) == ["planning"])
    }

    @Test func removedBooksDropOutOfSearch() throws {
        let (store, a, _) = try setup()
        try store.save(Annotation(bookId: a.id, categoryId: "idea", pageIndex: 0, rects: [], quote: "stocks"))
        try store.removeBook(id: a.id)
        let r = try store.search("stocks")
        #expect(r.isEmpty)
        try store.deleteBook(id: a.id)
        #expect(try store.isPageTextIndexed(bookId: a.id) == false)
    }

    @Test func hashtagsAreReadFromNotes() {
        #expect(Tag.hashtags(in: "Compare with #ch2 and #Exam-Prep, not # or #") == ["ch2", "exam-prep"])
        #expect(Tag.normalize("  #Big Idea ") == "big-idea")
    }
}

@Suite struct NotebookTagTests {
    @Test func tagsAppearAfterEntries() {
        let book = Book(title: "T", contentHash: "", fileName: "", pageCount: 1)
        let a = Annotation(bookId: book.id, categoryId: "idea", pageIndex: 0, rects: [], quote: "q")
        let md = NotebookRenderer.render(book: book, annotations: [a], categories: Category.builtIns,
                                         tags: [a.id: ["exam", "method"]])
        #expect(md.contains(") #exam #method"))
    }
}

@Suite struct LibraryOrderTests {
    @Test func openingABookDoesNotReorderTheLibrary() throws {
        let store = try LibriStore()
        var older = Book(title: "Older", contentHash: "a", fileName: "a.pdf", pageCount: 1)
        older.addedAt = Date(timeIntervalSinceNow: -100)
        let newer = Book(title: "Newer", contentHash: "b", fileName: "b.pdf", pageCount: 1)
        try store.save(older); try store.save(newer)
        #expect(try store.books().map(\.title) == ["Newer", "Older"])
        older.openedAt = Date()
        try store.save(older)
        #expect(try store.books().map(\.title) == ["Newer", "Older"])
    }
}
