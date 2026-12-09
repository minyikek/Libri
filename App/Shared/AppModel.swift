import Foundation
import PDFKit
import CryptoKit
import LibriKit
import Observation

/// App-wide state: the database, where files live, the library, and categories.
@Observable
final class AppModel {
    let store: LibriStore
    /// The PDFs: "Books" inside the notebooks folder, so the books and their Markdown notebooks sit
    /// together (and travel together if Documents is synced with iCloud Drive).
    let booksDirectory: URL
    let notebooksDirectory: URL
    /// Where books were kept before (Application Support/Libri/Books). Still read as a fallback.
    let legacyBooksDirectory: URL?

    private(set) var books: [Book] = []
    private(set) var categories: [LibriKit.Category] = Category.builtIns
    var lastError: String?

    /// Where a `libri://` link asked to go, consumed by the reader for that book.
    var pendingJump: LibriLink.Target?
    /// Words to select when a book-text search result is opened.
    var pendingFindText: String?
    /// Set by ⌘F / ⇧⌘F to open the search panel.
    var searchRequest: SearchScope?

    /// The book open in the front window, so the sidebar can show its contents.
    weak var activeReader: ReaderModel?

    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    /// Page tone (Original, E-ink, Soft White, Sage, Night). Applies to every book.
    var readingTheme: ReadingTheme = ReadingTheme(saved: UserDefaults.standard.string(forKey: "readingTheme")) ?? .eInk {
        didSet {
            UserDefaults.standard.set(readingTheme.rawValue, forKey: "readingTheme")
            applyPageStyle()
        }
    }
    /// A fine paper grain over the page, to take the glare off.
    var matteTexture: Bool = UserDefaults.standard.object(forKey: "matteTexture") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(matteTexture, forKey: "matteTexture")
            applyPageStyle()
        }
    }

    /// T in the reader: steps through the tones in menu order, then back to Original.
    func cycleReadingTheme() {
        let all = ReadingTheme.allCases
        readingTheme = all[(all.firstIndex(of: readingTheme)! + 1) % all.count]
    }

    private func applyPageStyle() {
        PageStyle.current = .init(theme: readingTheme, matte: matteTexture)
        activeReader?.refreshTheme()
    }

    /// For tests: an isolated store and folders.
    init(store: LibriStore, booksDirectory: URL, notebooksDirectory: URL) {
        self.store = store
        self.booksDirectory = booksDirectory
        self.notebooksDirectory = notebooksDirectory
        self.legacyBooksDirectory = nil
        try? FileManager.default.createDirectory(at: booksDirectory, withIntermediateDirectories: true)
        categories = (try? store.categories()) ?? Category.builtIns
        PageStyle.current = .init(theme: readingTheme, matte: matteTexture)
        startObserving()
    }

    init() {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Libri", isDirectory: true)
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if isTesting {
            // Unit tests: never touch the real library or ~/Documents.
            let tmp = fm.temporaryDirectory.appendingPathComponent("LibriTests-\(UUID().uuidString)", isDirectory: true)
            notebooksDirectory = tmp.appendingPathComponent("Notebooks", isDirectory: true)
            legacyBooksDirectory = nil
        } else {
            // Visible to the user: ~/Documents/Libri Notebooks on Mac, Files ▸ On My iPhone ▸ Libri ▸ Notebooks on iPhone.
            let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            #if os(macOS)
            notebooksDirectory = documents.appendingPathComponent("Libri Notebooks", isDirectory: true)
            #else
            notebooksDirectory = documents.appendingPathComponent("Notebooks", isDirectory: true)
            #endif
            legacyBooksDirectory = support.appendingPathComponent("Books", isDirectory: true)
        }
        booksDirectory = notebooksDirectory.appendingPathComponent("Books", isDirectory: true)
        try? fm.createDirectory(at: booksDirectory, withIntermediateDirectories: true)

        do {
            store = isTesting ? try LibriStore() : try LibriStore(path: support.appendingPathComponent("libri.sqlite").path)
        } catch {
            fatalError("Could not open Libri database: \(error)")
        }
        PageStyle.current = .init(theme: readingTheme, matte: matteTexture)
        if let legacyBooksDirectory { moveBooks(from: legacyBooksDirectory) }
        startObserving()
    }

    private func startObserving() {
        let store = store
        tasks.append(Task { [weak self] in
            do {
                for try await books in store.observeBooks() {
                    self?.books = books
                    self?.indexBookTextIfNeeded(books)
                }
            } catch { self?.lastError = error.localizedDescription }
        })
        tasks.append(Task { [weak self] in
            do {
                for try await categories in store.observeCategories() { self?.categories = categories }
            } catch { self?.lastError = error.localizedDescription }
        })
    }

    // MARK: Book text index (for search)

    @ObservationIgnored private var indexing: Set<UUID> = []
    /// Books whose text is still being indexed, for "indexing…" in search.
    private(set) var booksBeingIndexed = 0

    /// Extracts each new book's page text off the main thread and stores it for full-text search.
    func indexBookTextIfNeeded(_ books: [Book]) {
        let store = store
        for book in books where !indexing.contains(book.id) {
            guard (try? store.isPageTextIndexed(bookId: book.id)) == false else { continue }
            indexing.insert(book.id)
            booksBeingIndexed += 1
            let url = fileURL(for: book)
            let id = book.id
            Task.detached(priority: .utility) {
                var pages: [String] = []
                if let document = PDFDocument(url: url) {
                    for i in 0..<document.pageCount {
                        pages.append(document.page(at: i)?.string ?? "")
                    }
                }
                if !pages.isEmpty { try? store.indexPageText(bookId: id, pages: pages) }
                await MainActor.run { [weak self] in self?.booksBeingIndexed -= 1 }
            }
        }
    }

    // MARK: Categories

    /// Categories in picker order (hidden ones and plain Highlight left out of the number keys).
    var pickerCategories: [LibriKit.Category] {
        categories.filter { !$0.isHidden }.sorted { $0.sortOrder < $1.sortOrder }
    }

    func category(id: String) -> LibriKit.Category {
        categories.first { $0.id == id }
            ?? categories.first { $0.id == Category.highlightID }
            ?? Category.builtIns.last!
    }

    func save(_ category: LibriKit.Category) {
        do { try store.save(category) } catch { lastError = error.localizedDescription }
    }

    func resetCategories() {
        do { try store.resetBuiltInCategories() } catch { lastError = error.localizedDescription }
    }

    // MARK: Library

    func fileURL(for book: Book) -> URL {
        let url = booksDirectory.appendingPathComponent(book.fileName)
        // A book that couldn't be moved yet is still read from the old folder.
        if let legacy = legacyBooksDirectory?.appendingPathComponent(book.fileName),
           !FileManager.default.fileExists(atPath: url.path), FileManager.default.fileExists(atPath: legacy.path) {
            return legacy
        }
        return url
    }

    /// "Title — Author.pdf", made unique within the Books folder (and among the library's books).
    func readableFileName(title: String, author: String?, excludingBookID: UUID? = nil) -> String {
        let probe = Book(title: title, author: author, contentHash: "", fileName: "", pageCount: 0)
        let base = String(NotebookRenderer.fileName(for: probe).dropLast(2)) // "Title — Author."
        let taken = Set(((try? store.allBooks()) ?? []).filter { $0.id != excludingBookID }.map { $0.fileName.lowercased() })
        var candidate = base + "pdf"
        var n = 2
        while taken.contains(candidate.lowercased())
                || FileManager.default.fileExists(atPath: booksDirectory.appendingPathComponent(candidate).path) {
            candidate = "\(base.dropLast()) (\(n)).pdf"
            n += 1
        }
        return candidate
    }

    /// One-time move of the PDFs from the old private folder into the Books folder, renaming
    /// "UUID.pdf" to "Title — Author.pdf". Anything that can't be moved is left where it was
    /// (and still opens from there).
    func moveBooks(from legacy: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacy.path), let books = try? store.allBooks() else { return }
        for var book in books {
            let old = legacy.appendingPathComponent(book.fileName)
            guard fm.fileExists(atPath: old.path) else { continue }
            let name = readableFileName(title: book.title, author: book.author, excludingBookID: book.id)
            do {
                try fm.moveItem(at: old, to: booksDirectory.appendingPathComponent(name))
                book.fileName = name
                try store.save(book)
            } catch {
                lastError = "Couldn’t move “\(book.title)” to the Books folder: \(error.localizedDescription)"
            }
        }
        // Remove the old folder once it's empty (ignoring Finder's .DS_Store).
        let left = ((try? fm.contentsOfDirectory(atPath: legacy.path)) ?? []).filter { $0 != ".DS_Store" }
        if left.isEmpty { try? fm.removeItem(at: legacy) }
    }

    /// Copies a PDF into the library. Returns the existing book if the same file was imported before.
    @discardableResult
    func importPDF(from url: URL) -> Book? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if var existing = try store.book(contentHash: hash) {
                // Same PDF as before. If it was removed, bring it back with all its notes.
                if !FileManager.default.fileExists(atPath: fileURL(for: existing).path) {
                    existing.fileName = readableFileName(title: existing.title, author: existing.author, excludingBookID: existing.id)
                    try data.write(to: booksDirectory.appendingPathComponent(existing.fileName), options: .atomic)
                    try store.save(existing)
                }
                if existing.removedAt != nil {
                    try store.restoreBook(id: existing.id)
                    existing.removedAt = nil
                }
                return existing
            }

            guard let document = PDFDocument(data: data) else {
                lastError = "“\(url.lastPathComponent)” isn’t a readable PDF."
                return nil
            }
            let attributes = document.documentAttributes ?? [:]
            let metaTitle = (attributes[PDFDocumentAttribute.titleAttribute] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let author = (attributes[PDFDocumentAttribute.authorAttribute] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (metaTitle?.isEmpty == false ? metaTitle! : url.deletingPathExtension().lastPathComponent)

            let id = UUID()
            let fileName = readableFileName(title: title, author: author?.isEmpty == true ? nil : author)
            try data.write(to: booksDirectory.appendingPathComponent(fileName), options: .atomic)
            let book = Book(id: id, title: title, author: author?.isEmpty == true ? nil : author,
                            contentHash: hash, fileName: fileName, pageCount: document.pageCount)
            try store.save(book)
            return book
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// Removes a book from the library. Its notes are kept (and its notebook file is written
    /// first, from the notes as they are now); adding the same PDF again restores everything.
    func remove(_ book: Book) {
        do {
            if (try store.annotations(bookId: book.id)).isEmpty == false {
                exportNotebook(for: book)
            }
            try store.removeBook(id: book.id)
            try? FileManager.default.removeItem(at: fileURL(for: book))
        } catch { lastError = error.localizedDescription }
    }

    /// Removes a book and deletes its notes for good. An exported notebook file is left alone.
    func deleteWithNotes(_ book: Book) {
        do {
            try store.deleteBook(id: book.id)
            try? FileManager.default.removeItem(at: fileURL(for: book))
        } catch { lastError = error.localizedDescription }
    }

    func save(_ book: Book) {
        do { try store.save(book) } catch { lastError = error.localizedDescription }
    }

    // MARK: Notebook

    func notebookMarkdown(for book: Book) -> String {
        let annotations = (try? store.annotations(bookId: book.id)) ?? []
        let tags = ((try? store.tagMap(bookId: book.id)) ?? [:]).mapValues { $0.map(\.name) }
        return NotebookRenderer.render(book: book, annotations: annotations, categories: categories, tags: tags)
    }

    func notebookURL(for book: Book) -> URL {
        notebooksDirectory.appendingPathComponent(NotebookRenderer.fileName(for: book))
    }

    /// Writes the book's notebook to the Notebooks folder and returns its URL.
    @discardableResult
    func exportNotebook(for book: Book) -> URL? {
        let url = notebookURL(for: book)
        do {
            try FileManager.default.createDirectory(at: notebooksDirectory, withIntermediateDirectories: true)
            try notebookMarkdown(for: book).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            lastError = "Couldn’t write the notebook: \(error.localizedDescription)"
            return nil
        }
    }
}
