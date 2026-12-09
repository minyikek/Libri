import Foundation
import GRDB

/// The app's database: books, categories and annotations in SQLite via GRDB.
public final class LibriStore: Sendable {
    public let writer: any DatabaseWriter

    /// Opens (or creates) the database at `path` and runs migrations.
    public init(path: String) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        writer = try DatabasePool(path: path, configuration: config)
        try Self.migrator.migrate(writer)
    }

    /// An in-memory database, for tests and previews.
    public init() throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        writer = try DatabaseQueue(configuration: config)
        try Self.migrator.migrate(writer)
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        #if DEBUG
        migrator.eraseDatabaseOnSchemaChange = false
        #endif

        migrator.registerMigration("v1") { db in
            try db.create(table: "book") { t in
                t.primaryKey("id", .blob)
                t.column("title", .text).notNull()
                t.column("author", .text)
                t.column("contentHash", .text).notNull().unique()
                t.column("fileName", .text).notNull()
                t.column("pageCount", .integer).notNull()
                t.column("addedAt", .datetime).notNull()
                t.column("openedAt", .datetime)
                t.column("lastPageIndex", .integer).notNull().defaults(to: 0)
                t.column("pagesPerView", .integer).notNull().defaults(to: 1)
                t.column("isContinuous", .boolean).notNull().defaults(to: true)
                t.column("displaysAsBook", .boolean).notNull().defaults(to: true)
            }

            try db.create(table: "category") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("sectionTitle", .text).notNull()
                t.column("colorHex", .text).notNull()
                t.column("emoji", .text).notNull()
                t.column("symbol", .text).notNull()
                t.column("sortOrder", .integer).notNull()
                t.column("isBuiltIn", .boolean).notNull()
                t.column("isHidden", .boolean).notNull().defaults(to: false)
            }
            for category in Category.builtIns {
                try category.insert(db)
            }

            try db.create(table: "annotation") { t in
                t.primaryKey("id", .blob)
                t.belongsTo("book", onDelete: .cascade).notNull()
                t.column("categoryId", .text).notNull()
                    .references("category", onDelete: .setDefault)
                    .defaults(to: Category.highlightID)
                t.column("pageIndex", .integer).notNull()
                t.column("pageLabel", .text)
                t.column("chapter", .text)
                t.column("rects", .jsonText).notNull()
                t.column("quote", .text).notNull()
                t.column("prefix", .text)
                t.column("suffix", .text)
                t.column("title", .text)
                t.column("note", .text)
                t.column("isResolved", .boolean).notNull().defaults(to: false)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(index: "annotation_on_book_page", on: "annotation", columns: ["bookId", "pageIndex"])
        }
        migrator.registerMigration("v2-keep-notes-of-removed-books") { db in
            try db.alter(table: "book") { t in
                t.add(column: "removedAt", .datetime)
            }
        }

        migrator.registerMigration("v3-search-and-tags") { db in
            try db.create(table: "tag") { t in
                t.primaryKey("id", .blob)
                t.column("name", .text).notNull().unique(onConflict: .ignore).collate(.nocase)
            }
            try db.create(table: "annotationTag") { t in
                t.belongsTo("annotation", onDelete: .cascade).notNull()
                t.belongsTo("tag", onDelete: .cascade).notNull()
                t.primaryKey(["annotationId", "tagId"])
            }
            // Full-text index of highlights and notes, kept in step with the annotation table.
            try db.create(virtualTable: "annotationText", using: FTS5()) { t in
                t.synchronize(withTable: "annotation")
                t.tokenizer = .unicode61()
                t.column("quote")
                t.column("title")
                t.column("note")
            }
            // Full-text index of each book's pages, filled in the background after import.
            try db.create(virtualTable: "pageText", using: FTS5()) { t in
                t.tokenizer = .unicode61()
                t.column("bookId").notIndexed()
                t.column("pageIndex").notIndexed()
                t.column("text")
            }
            try db.create(table: "pageIndexState") { t in
                t.primaryKey("bookId", .blob)
                    .references("book", onDelete: .cascade)
                t.column("pageCount", .integer).notNull()
            }
        }
        return migrator
    }

    /// Books in the library (removed ones are left out), newest added first. The order stays put
    /// when you open or switch books.
    static var libraryRequest: QueryInterfaceRequest<Book> {
        Book.filter(Column("removedAt") == nil)
            .order(Column("addedAt").desc, Column("title").collating(.localizedCaseInsensitiveCompare))
    }

    // MARK: Books

    public func books() throws -> [Book] {
        try writer.read { db in
            try Self.libraryRequest.fetchAll(db)
        }
    }

    /// Every book, including removed ones (whose notes are kept).
    public func allBooks() throws -> [Book] {
        try writer.read { db in try Book.fetchAll(db) }
    }

    public func book(id: UUID) throws -> Book? {
        try writer.read { db in try Book.fetchOne(db, key: id) }
    }

    public func book(contentHash: String) throws -> Book? {
        try writer.read { db in
            try Book.filter(Column("contentHash") == contentHash).fetchOne(db)
        }
    }

    public func save(_ book: Book) throws {
        try writer.write { db in try book.save(db) }
    }

    /// Takes a book out of the library but keeps its notes, so re-adding the PDF restores them.
    public func removeBook(id: UUID) throws {
        try writer.write { db in
            guard var book = try Book.fetchOne(db, key: id) else { return }
            book.removedAt = Date()
            try book.update(db)
        }
    }

    /// Brings a removed book back into the library.
    public func restoreBook(id: UUID) throws {
        try writer.write { db in
            guard var book = try Book.fetchOne(db, key: id) else { return }
            book.removedAt = nil
            try book.update(db)
        }
    }

    /// Deletes a book and all of its notes for good.
    public func deleteBook(id: UUID) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM pageText WHERE bookId = ?", arguments: [id.uuidString])
            try Book.deleteOne(db, key: id)
            // Tags nobody uses any more.
            try db.execute(sql: "DELETE FROM tag WHERE id NOT IN (SELECT tagId FROM annotationTag)")
        }
    }

    // MARK: Categories

    public func categories() throws -> [Category] {
        try writer.read { db in try Category.order(Column("sortOrder")).fetchAll(db) }
    }

    public func save(_ category: Category) throws {
        try writer.write { db in try category.save(db) }
    }

    /// Restores built-in categories' original names and colours.
    public func resetBuiltInCategories() throws {
        try writer.write { db in
            for category in Category.builtIns { try category.save(db) }
        }
    }

    // MARK: Annotations

    public func annotations(bookId: UUID) throws -> [Annotation] {
        try writer.read { db in
            try Annotation.filter(Column("bookId") == bookId).fetchAll(db)
                .sorted(by: Annotation.readingOrder)
        }
    }

    public func save(_ annotation: Annotation) throws {
        var annotation = annotation
        annotation.updatedAt = Date()
        try writer.write { [annotation] db in try annotation.save(db) }
    }

    public func deleteAnnotation(id: UUID) throws {
        _ = try writer.write { db in try Annotation.deleteOne(db, key: id) }
    }

    // MARK: Observation

    /// Emits the library whenever it changes.
    public func observeBooks() -> AsyncValueObservation<[Book]> {
        ValueObservation
            .tracking { db in try Self.libraryRequest.fetchAll(db) }
            .values(in: writer, scheduling: .mainActor)
    }

    public func observeCategories() -> AsyncValueObservation<[Category]> {
        ValueObservation
            .tracking { db in try Category.order(Column("sortOrder")).fetchAll(db) }
            .values(in: writer, scheduling: .mainActor)
    }

    public func observeAnnotations(bookId: UUID) -> AsyncValueObservation<[Annotation]> {
        ValueObservation
            .tracking { db in
                try Annotation.filter(Column("bookId") == bookId).fetchAll(db)
                    .sorted(by: Annotation.readingOrder)
            }
            .values(in: writer, scheduling: .mainActor)
    }
}
