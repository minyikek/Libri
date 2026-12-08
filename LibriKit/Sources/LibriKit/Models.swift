import Foundation
import GRDB

// MARK: - Book

/// A PDF in the user's library. The PDF file itself lives on disk; this row holds
/// its identity, reading position and per-book reader preferences.
public struct Book: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var author: String?
    /// SHA-256 of the file, used to recognise the same book on another device or re-import.
    public var contentHash: String
    /// File name inside the app's books directory.
    public var fileName: String
    public var pageCount: Int
    public var addedAt: Date
    public var openedAt: Date?
    public var lastPageIndex: Int
    /// 1 = single page, 2 = two pages side by side (Mac).
    public var pagesPerView: Int
    public var isContinuous: Bool
    /// In two-page mode, show the cover alone so spreads pair like a printed book.
    public var displaysAsBook: Bool
    /// Set when the book is removed from the library. Its notes are kept, and adding the same
    /// PDF again brings the book back with them.
    public var removedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        author: String? = nil,
        contentHash: String,
        fileName: String,
        pageCount: Int,
        addedAt: Date = Date(),
        openedAt: Date? = nil,
        lastPageIndex: Int = 0,
        pagesPerView: Int = 1,
        isContinuous: Bool = true,
        displaysAsBook: Bool = true,
        removedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.contentHash = contentHash
        self.fileName = fileName
        self.pageCount = pageCount
        self.addedAt = addedAt
        self.openedAt = openedAt
        self.lastPageIndex = lastPageIndex
        self.pagesPerView = pagesPerView
        self.isContinuous = isContinuous
        self.displaysAsBook = displaysAsBook
        self.removedAt = removedAt
    }
}

extension Book: FetchableRecord, PersistableRecord {
    public static let annotations = hasMany(Annotation.self)
}

// MARK: - Category

/// What a highlight means. Every category owns one colour, so picking a colour picks the category.
public struct Category: Codable, Identifiable, Hashable, Sendable {
    /// Built-in categories use stable ids ("concept", "idea"…); custom ones use a UUID string.
    public var id: String
    public var name: String
    /// Plural heading used in the notebook, e.g. "Concepts".
    public var sectionTitle: String
    public var colorHex: String
    /// Colour square used as the notebook heading marker.
    public var emoji: String
    /// SF Symbol shown next to highlights in lists, so colour is never the only cue.
    public var symbol: String
    public var sortOrder: Int
    public var isBuiltIn: Bool
    public var isHidden: Bool

    public init(
        id: String, name: String, sectionTitle: String, colorHex: String, emoji: String,
        symbol: String, sortOrder: Int, isBuiltIn: Bool = false, isHidden: Bool = false
    ) {
        self.id = id
        self.name = name
        self.sectionTitle = sectionTitle
        self.colorHex = colorHex
        self.emoji = emoji
        self.symbol = symbol
        self.sortOrder = sortOrder
        self.isBuiltIn = isBuiltIn
        self.isHidden = isHidden
    }
}

extension Category: FetchableRecord, PersistableRecord {}

public extension Category {
    static let conceptID = "concept"
    static let ideaID = "idea"
    static let questionID = "question"
    static let lookBackID = "lookBack"
    static let keyQuoteID = "keyQuote"
    static let exampleID = "example"
    static let pushbackID = "pushback"
    static let connectionID = "connection"
    static let actionID = "action"
    static let highlightID = "highlight"

    /// The categories Libri ships with. Blue, yellow and red come first: they are the
    /// reader's core habit (concept, possible idea, needs clarification).
    static let builtIns: [Category] = [
        .init(id: conceptID, name: "Concept", sectionTitle: "Concepts", colorHex: "#3B82F6", emoji: "🟦", symbol: "lightbulb.max", sortOrder: 0, isBuiltIn: true),
        .init(id: ideaID, name: "Idea", sectionTitle: "Ideas", colorHex: "#FACC15", emoji: "🟨", symbol: "sparkles", sortOrder: 1, isBuiltIn: true),
        .init(id: questionID, name: "Question", sectionTitle: "Questions", colorHex: "#EF4444", emoji: "🟥", symbol: "questionmark.circle", sortOrder: 2, isBuiltIn: true),
        .init(id: lookBackID, name: "Look back", sectionTitle: "Look backs", colorHex: "#A855F7", emoji: "🟪", symbol: "arrow.uturn.backward.circle", sortOrder: 3, isBuiltIn: true),
        .init(id: keyQuoteID, name: "Key quote", sectionTitle: "Key quotes", colorHex: "#22C55E", emoji: "🟩", symbol: "quote.opening", sortOrder: 4, isBuiltIn: true),
        .init(id: exampleID, name: "Example", sectionTitle: "Examples", colorHex: "#14B8A6", emoji: "🩵", symbol: "list.bullet.rectangle", sortOrder: 5, isBuiltIn: true),
        .init(id: pushbackID, name: "Pushback", sectionTitle: "Pushback", colorHex: "#F97316", emoji: "🟧", symbol: "hand.raised", sortOrder: 6, isBuiltIn: true),
        .init(id: connectionID, name: "Connection", sectionTitle: "Connections", colorHex: "#EC4899", emoji: "🩷", symbol: "link", sortOrder: 7, isBuiltIn: true),
        .init(id: actionID, name: "Action", sectionTitle: "Actions", colorHex: "#6B7280", emoji: "⬛", symbol: "checkmark.circle", sortOrder: 8, isBuiltIn: true),
        .init(id: highlightID, name: "Highlight", sectionTitle: "Highlights", colorHex: "#C4C9D2", emoji: "⬜", symbol: "highlighter", sortOrder: 99, isBuiltIn: true),
    ]
}

// MARK: - Annotation

/// A rectangle in PDF page space (origin bottom-left, in points).
public struct PageRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// A highlighted passage on one page, with its category and the reader's own words.
public struct Annotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var bookId: UUID
    public var categoryId: String
    public var pageIndex: Int
    /// The printed page label ("xii", "18") when the PDF has one.
    public var pageLabel: String?
    /// Title of the outline entry (chapter) containing this page, if any.
    public var chapter: String?
    /// Line rectangles of the highlight, in page space.
    public var rects: [PageRect]
    /// The exact highlighted text, plus a little context to re-find it in another copy.
    public var quote: String
    public var prefix: String?
    public var suffix: String?
    /// Concept name, or the question you're asking.
    public var title: String?
    /// Your own note / definition / answer.
    public var note: String?
    /// Question answered, or action done.
    public var isResolved: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        bookId: UUID,
        categoryId: String,
        pageIndex: Int,
        pageLabel: String? = nil,
        chapter: String? = nil,
        rects: [PageRect],
        quote: String,
        prefix: String? = nil,
        suffix: String? = nil,
        title: String? = nil,
        note: String? = nil,
        isResolved: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.bookId = bookId
        self.categoryId = categoryId
        self.pageIndex = pageIndex
        self.pageLabel = pageLabel
        self.chapter = chapter
        self.rects = rects
        self.quote = quote
        self.prefix = prefix
        self.suffix = suffix
        self.title = title
        self.note = note
        self.isResolved = isResolved
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Printed page label if present, otherwise the 1-based page number.
    public var displayPage: String {
        if let pageLabel, !pageLabel.isEmpty { return pageLabel }
        return String(pageIndex + 1)
    }

    /// Reading order: page, then top-to-bottom (PDF y grows upward), then left-to-right.
    public static func readingOrder(_ a: Annotation, _ b: Annotation) -> Bool {
        if a.pageIndex != b.pageIndex { return a.pageIndex < b.pageIndex }
        let aTop = a.rects.map { $0.y + $0.height }.max() ?? 0
        let bTop = b.rects.map { $0.y + $0.height }.max() ?? 0
        if abs(aTop - bTop) > 1 { return aTop > bTop }
        let aLeft = a.rects.map(\.x).min() ?? 0
        let bLeft = b.rects.map(\.x).min() ?? 0
        if aLeft != bLeft { return aLeft < bLeft }
        return a.createdAt < b.createdAt
    }
}

extension Annotation: FetchableRecord, PersistableRecord {
    public static let book = belongsTo(Book.self)
}

// MARK: - Deep links

public enum LibriLink {
    /// `libri://open?book=<id>&page=<1-based>&a=<annotation id>`
    public static func url(book: UUID, pageIndex: Int, annotation: UUID? = nil) -> URL {
        var c = URLComponents()
        c.scheme = "libri"
        c.host = "open"
        c.queryItems = [
            URLQueryItem(name: "book", value: book.uuidString),
            URLQueryItem(name: "page", value: String(pageIndex + 1)),
        ]
        if let annotation { c.queryItems?.append(URLQueryItem(name: "a", value: annotation.uuidString)) }
        return c.url!
    }

    public struct Target: Equatable, Sendable {
        public var book: UUID
        public var pageIndex: Int
        public var annotation: UUID?

        public init(book: UUID, pageIndex: Int, annotation: UUID? = nil) {
            self.book = book
            self.pageIndex = pageIndex
            self.annotation = annotation
        }
    }

    public static func parse(_ url: URL) -> Target? {
        guard url.scheme == "libri", url.host == "open",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let bookString = items.first(where: { $0.name == "book" })?.value,
              let book = UUID(uuidString: bookString)
        else { return nil }
        let page = items.first(where: { $0.name == "page" })?.value.flatMap(Int.init) ?? 1
        let annotation = items.first(where: { $0.name == "a" })?.value.flatMap(UUID.init(uuidString:))
        return Target(book: book, pageIndex: max(page - 1, 0), annotation: annotation)
    }
}

// MARK: - Highlight geometry

public extension PageRect {
    var minY: Double { y }
    var maxY: Double { y + height }
    var maxX: Double { x + width }

    /// PDF line selections span the full line height (ascender, descender and leading), so
    /// neighbouring lines overlap and the overlaps show as dark bands. This trims each line to
    /// roughly the text's own height and makes sure no two lines of one highlight overlap.
    static func highlightRects(_ rects: [PageRect], topInset: Double = 0.14, bottomInset: Double = 0.08) -> [PageRect] {
        var lines = rects
            .filter { $0.width > 0 && $0.height > 0 }
            .sorted { $0.maxY > $1.maxY } // top of the page first
            .map { r -> PageRect in
                let top = r.height * topInset
                let bottom = r.height * bottomInset
                return PageRect(x: r.x, y: r.y + bottom, width: r.width, height: r.height - top - bottom)
            }
        guard lines.count > 1 else { return lines }

        for i in 0..<(lines.count - 1) {
            for j in (i + 1)..<lines.count {
                var upper = lines[i], lower = lines[j]
                let horizontallyOverlap = upper.x < lower.maxX && lower.x < upper.maxX
                let overlap = lower.maxY - upper.minY
                // Only separate different lines (small overlap), not two pieces of the same line.
                guard horizontallyOverlap, overlap > 0, overlap < 0.5 * min(upper.height, lower.height) else { continue }
                let mid = (upper.minY + lower.maxY) / 2
                upper.height = upper.maxY - mid
                upper.y = mid
                lower.height = mid - lower.y
                lines[i] = upper
                lines[j] = lower
            }
        }
        return lines
    }
}
