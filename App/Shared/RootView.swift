import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import LibriKit

/// One window: the library (and the open book's contents) in the left sidebar, the book on the right.
/// When a book is open the sidebar starts closed, so the page is the focus.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @SceneStorage("selectedBook") private var storedSelection: String?
    @State private var selection: UUID?
    @State private var columnVisibility: NavigationSplitViewVisibility = .detailOnly
    @State private var preferredColumn: NavigationSplitViewColumn = .detail
    @State private var showImporter = false
    @State private var isDropTargeted = false
    @State private var didRestore = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $preferredColumn) {
            SidebarView(selection: $selection, showImporter: $showImporter)
                #if os(macOS)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 380)
                #endif
        } detail: {
            if let selection, let book = app.books.first(where: { $0.id == selection }) {
                ReaderView(book: book)
                    .id(book.id)
            } else {
                ContentUnavailableView {
                    Label(app.books.isEmpty ? "No books yet" : "Choose a book", systemImage: "books.vertical")
                } description: {
                    Text(app.books.isEmpty
                         ? "Add a PDF with the + button, or drop PDFs here."
                         : "Pick a book from the library in the sidebar.")
                } actions: {
                    Button("Add PDF…") { showImporter = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            let added = urls.compactMap { app.importPDF(from: $0) }
            if urls.count == 1, let book = added.first { open(book.id) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
            let added = pdfs.compactMap { app.importPDF(from: $0) }
            if pdfs.count == 1, let book = added.first { open(book.id) }
            return !pdfs.isEmpty
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 3).padding(8)
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: Binding(get: { app.searchRequest }, set: { app.searchRequest = $0 })) { scope in
            SearchView(scope: scope, currentBook: selection.flatMap { id in app.books.first { $0.id == id } })
                .environment(app)
        }
        .onChange(of: selection) { _, id in storedSelection = id?.uuidString }
        .onChange(of: app.pendingJump) { _, jump in
            if let jump { open(jump.book) }
        }
        .onChange(of: app.books) { _, _ in restoreSelectionIfNeeded() }
        .onAppear(perform: restoreSelectionIfNeeded)
        .alert("Something went wrong", isPresented: Binding(
            get: { app.lastError != nil }, set: { if !$0 { app.lastError = nil } }
        )) {
            Button("OK") { app.lastError = nil }
        } message: {
            Text(app.lastError ?? "")
        }
    }

    /// Reopens the last book with the sidebar closed; with no book to show, opens the sidebar.
    private func restoreSelectionIfNeeded() {
        guard !didRestore else { return }
        if let pending = app.pendingJump {
            didRestore = true
            open(pending.book)
            return
        }
        if let stored = storedSelection, let id = UUID(uuidString: stored) {
            guard !app.books.isEmpty else { return } // wait for the library to load
            didRestore = true
            if app.books.contains(where: { $0.id == id }) {
                selection = id
                columnVisibility = .detailOnly
                preferredColumn = .detail
                return
            }
        }
        didRestore = true
        columnVisibility = .all
        preferredColumn = .sidebar
    }

    private func open(_ id: UUID) {
        selection = id
        preferredColumn = .detail
    }
}

// MARK: - Sidebar

private enum SidebarTab: String, CaseIterable, Identifiable {
    case library = "Library"
    case contents = "Contents"
    var id: String { rawValue }
}

private struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Binding var selection: UUID?
    @Binding var showImporter: Bool
    @State private var tab: SidebarTab = .library
    @State private var bookToRemove: Book?
    #if os(iOS)
    @State private var showSettings = false
    #endif

    var body: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            if let reader = app.activeReader, !reader.outline.isEmpty {
                Picker("Sidebar", selection: $tab) {
                    ForEach(SidebarTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            #endif
            if tab == .contents, let reader = app.activeReader, !reader.outline.isEmpty {
                OutlineSidebar(reader: reader)
            } else {
                library
            }
        }
        .navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { app.searchRequest = .allBooks } label: { Label("Search", systemImage: "magnifyingglass") }
                    .help("Search all books and notes (⇧⌘F)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { showImporter = true } label: { Label("Add PDF", systemImage: "plus") }
                    .keyboardShortcut("o", modifiers: .command)
                    .help("Add PDFs to your library (⌘O)")
            }
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                Button { showSettings = true } label: { Image(systemName: "paintpalette") }
                    .accessibilityLabel("Highlight colours")
            }
            #endif
        }
        #if os(iOS)
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView().toolbar { Button("Done") { showSettings = false } }
            }
        }
        #endif
    }

    private var library: some View {
        List(selection: $selection) {
            if app.books.isEmpty {
                Text("Add a PDF with + or drop one here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(app.books) { book in
                BookRow(book: book)
                    .tag(book.id)
                    .contextMenu {
                        Button("Export Notebook") { app.exportNotebook(for: book) }
                        Divider()
                        Button("Remove from Library…", role: .destructive) {
                            bookToRemove = book
                        }
                    }
            }
        }
        .listStyle(.sidebar)
        #if os(macOS)
        .onDeleteCommand {
            if let id = selection { bookToRemove = app.books.first { $0.id == id } }
        }
        #endif
        .confirmationDialog(
            "Remove “\(bookToRemove?.title ?? "")” from your library?",
            isPresented: Binding(get: { bookToRemove != nil }, set: { if !$0 { bookToRemove = nil } }),
            titleVisibility: .visible,
            presenting: bookToRemove
        ) { book in
            Button("Remove Book, Keep Notes") {
                if selection == book.id { selection = nil }
                app.remove(book)
            }
            Button("Delete Book and Notes", role: .destructive) {
                if selection == book.id { selection = nil }
                app.deleteWithNotes(book)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("If you keep the notes, adding the same PDF again brings back all your highlights and notes. Any exported notebook file stays where it is either way.")
        }
    }
}

private struct BookRow: View {
    @Environment(AppModel.self) private var app
    let book: Book
    @State private var cover: PlatformImage?

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 3).fill(.quaternary)
                if let cover {
                    Image(platformImage: cover).resizable().scaledToFit()
                } else {
                    Image(systemName: "doc.richtext").foregroundStyle(.secondary)
                }
            }
            .frame(width: 32, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 3))

            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).lineLimit(2)
                if let author = book.author {
                    Text(author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if book.pageCount > 0 {
                    ProgressView(value: Double(book.lastPageIndex + 1), total: Double(book.pageCount))
                        .progressViewStyle(.linear)
                        .controlSize(.mini)
                        .tint(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
        .task(id: book.id) {
            cover = PDFDocument(url: app.fileURL(for: book))?.page(at: 0)?
                .thumbnailImage(size: CGSize(width: 96, height: 132))
        }
    }
}
