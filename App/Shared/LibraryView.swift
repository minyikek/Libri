import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import LibriKit

struct LibraryView: View {
    @Environment(AppModel.self) private var app
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @State private var path: [UUID] = []
    @State private var showSettings = false
    #endif
    @State private var showImporter = false
    @State private var isDropTargeted = false

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 24)]

    var body: some View {
        #if os(macOS)
        content
            .onChange(of: app.pendingJump) { _, jump in
                if let jump { openWindow(id: "book", value: jump.book) }
            }
        #else
        NavigationStack(path: $path) {
            content
                .navigationDestination(for: UUID.self) { id in
                    if let book = app.books.first(where: { $0.id == id }) {
                        ReaderView(book: book)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showSettings = true } label: { Image(systemName: "paintpalette") }
                            .accessibilityLabel("Highlight colours")
                    }
                }
                .sheet(isPresented: $showSettings) {
                    NavigationStack {
                        SettingsView()
                            .toolbar { Button("Done") { showSettings = false } }
                    }
                }
        }
        .onChange(of: app.pendingJump) { _, jump in
            if let jump { path = [jump.book] }
        }
        #endif
    }

    private var content: some View {
        Group {
            if app.books.isEmpty {
                ContentUnavailableView {
                    Label("No books yet", systemImage: "books.vertical")
                } description: {
                    Text("Add a PDF to start reading. You can also drop PDFs here.")
                } actions: {
                    Button("Add PDF…") { showImporter = true }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 28) {
                        ForEach(app.books) { book in
                            BookCell(book: book)
                                .onTapGesture { open(book) }
                                .contextMenu {
                                    Button("Open") { open(book) }
                                    Button("Export Notebook") { app.exportNotebook(for: book) }
                                    Divider()
                                    Button("Remove from Library", role: .destructive) { app.delete(book) }
                                }
                        }
                    }
                    .padding(24)
                }
            }
        }
        .navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showImporter = true } label: { Label("Add PDF", systemImage: "plus") }
                    .keyboardShortcut("o", modifiers: .command)
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { urls.forEach { app.importPDF(from: $0) } }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
            pdfs.forEach { app.importPDF(from: $0) }
            return !pdfs.isEmpty
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 3).padding(8)
            }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { app.lastError != nil }, set: { if !$0 { app.lastError = nil } }
        )) {
            Button("OK") { app.lastError = nil }
        } message: {
            Text(app.lastError ?? "")
        }
    }

    private func open(_ book: Book) {
        #if os(macOS)
        openWindow(id: "book", value: book.id)
        #else
        path = [book.id]
        #endif
    }
}

private struct BookCell: View {
    @Environment(AppModel.self) private var app
    let book: Book
    @State private var cover: PlatformImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                if let cover {
                    Image(platformImage: cover).resizable().scaledToFit()
                } else {
                    Image(systemName: "doc.richtext").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .aspectRatio(0.72, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)

            Text(book.title).font(.callout.weight(.medium)).lineLimit(2)
            if let author = book.author {
                Text(author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if book.pageCount > 0 {
                ProgressView(value: Double(book.lastPageIndex + 1), total: Double(book.pageCount))
                    .progressViewStyle(.linear)
                    .tint(.secondary)
            }
        }
        .contentShape(Rectangle())
        .task(id: book.id) {
            let url = app.fileURL(for: book)
            cover = PDFDocument(url: url)?.page(at: 0)?.thumbnailImage(size: CGSize(width: 360, height: 500))
        }
    }
}
