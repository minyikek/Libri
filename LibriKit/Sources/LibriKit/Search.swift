import Foundation
import GRDB

// MARK: - Tags

/// A user tag on highlights, e.g. "method" or "exam". Names are unique, ignoring case.
public struct Tag: Codable, Identifiable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public var id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }

    /// "#Exam prep " → "exam-prep". Tags are short, lowercase words joined by dashes.
    public static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix("#") { s.removeFirst() }
        s = s.lowercased()
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)(\"'"))
        return s.isEmpty ? nil : String(s.prefix(40))
    }

    /// Finds `#tags` written inside a note, e.g. "Compare with #ch2 and #exam".
    public static func hashtags(in text: String) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for word in text.components(separatedBy: .whitespacesAndNewlines) where word.hasPrefix("#") && word.count > 1 {
            let body = word.dropFirst()
            guard let first = body.first, first.isLetter || first.isNumber,
                  let tag = normalize(String(body)), seen.insert(tag).inserted else { continue }
            out.append(tag)
        }
        return out
    }
}

struct AnnotationTag: Codable, FetchableRecord, PersistableRecord {
    var annotationId: UUID
    var tagId: UUID
}

// MARK: - Search types

/// What to search, and how to narrow it down.
public struct SearchFilter: Equatable, Sendable {
    /// Only this book; nil searches every book in the library.
    public var bookId: UUID?
    /// Only these categories (colours); empty means all.
    public var categoryIds: Set<String>
    /// Only highlights with any of these tags; empty means any.
    public var tagNames: Set<String>
    /// Only this chapter (outline title).
    public var chapter: String?
    /// Also search the books' own text (not just your highlights and notes).
    public var includeBookText: Bool

    public init(bookId: UUID? = nil, categoryIds: Set<String> = [], tagNames: Set<String> = [],
                chapter: String? = nil, includeBookText: Bool = true) {
        self.bookId = bookId
        self.categoryIds = categoryIds
        self.tagNames = tagNames
        self.chapter = chapter
        self.includeBookText = includeBookText
    }

    /// True when a category, tag or chapter filter is on (book text has none of those, so it's skipped).
    public var narrowsNotes: Bool { !categoryIds.isEmpty || !tagNames.isEmpty || chapter != nil }
}

public struct NoteHit: Identifiable, Hashable, Sendable {
    public var annotation: Annotation
    public var book: Book
    /// Matching text with the hits wrapped in `**` (Markdown bold).
    public var snippet: String
    public var id: UUID { annotation.id }
}

public struct PageHit: Identifiable, Hashable, Sendable {
    public var book: Book
    public var pageIndex: Int
    public var snippet: String
    public var id: String { "\(book.id.uuidString)-\(pageIndex)" }
}

public struct SearchResults: Sendable {
    public var notes: [NoteHit] = []
    public var pages: [PageHit] = []
    public var isEmpty: Bool { notes.isEmpty && pages.isEmpty }
    public init(notes: [NoteHit] = [], pages: [PageHit] = []) {
        self.notes = notes
        self.pages = pages
    }
}

// MARK: - Store: tags, page text, search

public extension LibriStore {
    func allTags() throws -> [Tag] {
        try writer.read { db in try Tag.order(Column("name").collating(.nocase)).fetchAll(db) }
    }

    /// Tags of every highlight in a book, keyed by annotation id.
    func tagMap(bookId: UUID) throws -> [UUID: [Tag]] {
        try writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT annotationTag.annotationId AS aid, tag.id AS tid, tag.name AS name
                FROM annotationTag
                JOIN tag ON tag.id = annotationTag.tagId
                JOIN annotation ON annotation.id = annotationTag.annotationId
                WHERE annotation.bookId = ?
                ORDER BY tag.name COLLATE NOCASE
                """, arguments: [bookId])
            var map: [UUID: [Tag]] = [:]
            for row in rows {
                let aid: UUID = row["aid"]
                map[aid, default: []].append(Tag(id: row["tid"], name: row["name"]))
            }
            return map
        }
    }

    /// Replaces a highlight's tags. New tag names are created; unused ones are cleaned up.
    func setTags(_ names: [String], forAnnotation annotationId: UUID) throws {
        let normalized = Array(NSOrderedSet(array: names.compactMap(Tag.normalize))) as? [String] ?? []
        try writer.write { db in
            try db.execute(sql: "DELETE FROM annotationTag WHERE annotationId = ?", arguments: [annotationId])
            for name in normalized {
                let tag = try Tag.filter(sql: "name = ? COLLATE NOCASE", arguments: [name]).fetchOne(db)
                    ?? { let t = Tag(name: name); try t.insert(db); return t }()
                try AnnotationTag(annotationId: annotationId, tagId: tag.id).insert(db)
            }
            try db.execute(sql: "DELETE FROM tag WHERE id NOT IN (SELECT tagId FROM annotationTag)")
        }
    }

    func isPageTextIndexed(bookId: UUID) throws -> Bool {
        try writer.read { db in
            try Bool.fetchOne(db, sql: "SELECT 1 FROM pageIndexState WHERE bookId = ?", arguments: [bookId]) ?? false
        }
    }

    /// Stores the text of every page of a book for full-text search (replacing any earlier index).
    func indexPageText(bookId: UUID, pages: [String]) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM pageText WHERE bookId = ?", arguments: [bookId.uuidString])
            let insert = try db.makeStatement(sql: "INSERT INTO pageText (bookId, pageIndex, text) VALUES (?, ?, ?)")
            for (index, text) in pages.enumerated() where !text.isEmpty {
                try insert.execute(arguments: [bookId.uuidString, index, text])
            }
            try db.execute(sql: "INSERT OR REPLACE INTO pageIndexState (bookId, pageCount) VALUES (?, ?)",
                           arguments: [bookId, pages.count])
        }
    }

    /// Searches highlights, notes and (optionally) book text. An empty query lists the highlights
    /// that match the filter, so filters work on their own too.
    func search(_ query: String, filter: SearchFilter = SearchFilter(), limit: Int = 300) throws -> SearchResults {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = trimmed.isEmpty ? nil : FTS5Pattern(matchingAllPrefixesIn: trimmed)
        if !trimmed.isEmpty && pattern == nil { return SearchResults() }

        return try writer.read { db in
            let books = Dictionary(uniqueKeysWithValues: try Book.fetchAll(db).map { ($0.id, $0) })
            var results = SearchResults()

            // Highlights and notes
            var sql: String
            var args = StatementArguments()
            if let pattern {
                sql = """
                    SELECT annotation.*, snippet(annotationText, -1, '**', '**', '…', 16) AS snip
                    FROM annotation
                    JOIN annotationText ON annotationText.rowid = annotation.rowid
                    JOIN book ON book.id = annotation.bookId
                    WHERE annotationText MATCH ? AND book.removedAt IS NULL
                    """
                args += [pattern]
            } else {
                sql = """
                    SELECT annotation.*, NULL AS snip
                    FROM annotation
                    JOIN book ON book.id = annotation.bookId
                    WHERE book.removedAt IS NULL
                    """
            }
            if let bookId = filter.bookId {
                sql += " AND annotation.bookId = ?"
                args += [bookId]
            }
            if !filter.categoryIds.isEmpty {
                sql += " AND annotation.categoryId IN (\(Array(repeating: "?", count: filter.categoryIds.count).joined(separator: ",")))"
                args += StatementArguments(filter.categoryIds.sorted())
            }
            if let chapter = filter.chapter {
                sql += " AND annotation.chapter = ?"
                args += [chapter]
            }
            if !filter.tagNames.isEmpty {
                sql += """
                     AND annotation.id IN (SELECT annotationTag.annotationId FROM annotationTag
                     JOIN tag ON tag.id = annotationTag.tagId
                     WHERE lower(tag.name) IN (\(Array(repeating: "?", count: filter.tagNames.count).joined(separator: ","))))
                    """
                args += StatementArguments(filter.tagNames.map { $0.lowercased() }.sorted())
            }
            sql += pattern != nil ? " ORDER BY rank" : " ORDER BY annotation.bookId, annotation.pageIndex"
            sql += " LIMIT \(limit)"

            for row in try Row.fetchAll(db, sql: sql, arguments: args) {
                let annotation = try Annotation(row: row)
                guard let book = books[annotation.bookId] else { continue }
                let snippet: String = row["snip"] ?? annotation.quote
                results.notes.append(NoteHit(annotation: annotation, book: book, snippet: snippet))
            }
            if pattern == nil {
                results.notes.sort { a, b in
                    a.book.id == b.book.id ? Annotation.readingOrder(a.annotation, b.annotation)
                                           : a.book.title.localizedCaseInsensitiveCompare(b.book.title) == .orderedAscending
                }
            }

            // The books' own text
            if let pattern, filter.includeBookText, !filter.narrowsNotes {
                var pageSQL = """
                    SELECT bookId, pageIndex, snippet(pageText, 2, '**', '**', '…', 16) AS snip
                    FROM pageText WHERE pageText MATCH ?
                    """
                var pageArgs: StatementArguments = [pattern]
                if let bookId = filter.bookId {
                    pageSQL += " AND bookId = ?"
                    pageArgs += [bookId.uuidString]
                }
                pageSQL += " ORDER BY rank LIMIT \(limit)"
                for row in try Row.fetchAll(db, sql: pageSQL, arguments: pageArgs) {
                    let idString: String = row["bookId"]
                    guard let id = UUID(uuidString: idString), let book = books[id], book.removedAt == nil else { continue }
                    results.pages.append(PageHit(book: book, pageIndex: row["pageIndex"], snippet: row["snip"]))
                }
                if filter.bookId != nil { results.pages.sort { $0.pageIndex < $1.pageIndex } }
            }
            return results
        }
    }
}
