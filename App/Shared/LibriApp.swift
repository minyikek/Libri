import SwiftUI
import LibriKit

@main
struct LibriApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        #if os(macOS)
        Window("Library", id: "library") {
            LibraryView()
                .environment(app)
                .frame(minWidth: 520, minHeight: 400)
                .onOpenURL { handle($0) }
        }
        .commands {
            SidebarCommands()
            InspectorCommands()
            ReaderCommands()
        }

        // One window per book, so the book fills its own window.
        WindowGroup("Book", id: "book", for: UUID.self) { $bookID in
            if let bookID, let book = app.books.first(where: { $0.id == bookID }) {
                ReaderView(book: book)
                    .environment(app)
                    .frame(minWidth: 480, minHeight: 400)
            } else {
                ContentUnavailableView("Book not found", systemImage: "book.closed")
            }
        }
        .defaultSize(width: 1100, height: 820)
        .handlesExternalEvents(matching: [])

        Settings {
            SettingsView()
                .environment(app)
        }
        #else
        WindowGroup {
            LibraryView()
                .environment(app)
                .onOpenURL { handle($0) }
        }
        #endif
    }

    private func handle(_ url: URL) {
        if let target = LibriLink.parse(url) {
            app.pendingJump = target
        } else if url.isFileURL, url.pathExtension.lowercased() == "pdf", let book = app.importPDF(from: url) {
            app.pendingJump = LibriLink.Target(book: book.id, pageIndex: book.lastPageIndex, annotation: nil)
        }
    }
}

// MARK: - Menu commands (Mac)

struct ReaderModelKey: FocusedValueKey {
    typealias Value = ReaderModel
}

extension FocusedValues {
    var reader: ReaderModel? {
        get { self[ReaderModelKey.self] }
        set { self[ReaderModelKey.self] = newValue }
    }
}

struct ReaderCommands: Commands {
    @FocusedValue(\.reader) private var reader

    var body: some Commands {
        CommandGroup(before: .sidebar) {
            Button("Single Page") { reader?.setPagesPerView(1) }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(reader == nil)
            Button("Two Pages") { reader?.setPagesPerView(2) }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(reader == nil)
            Toggle("Show Cover Separately", isOn: Binding(
                get: { reader?.displaysAsBook ?? true },
                set: { reader?.setDisplaysAsBook($0) }
            ))
            .disabled(reader == nil || reader?.pagesPerView != 2)
            Toggle("Continuous Scrolling", isOn: Binding(
                get: { reader?.isContinuous ?? true },
                set: { reader?.setContinuous($0) }
            ))
            .disabled(reader == nil)
            Divider()
        }
        CommandMenu("Notebook") {
            Button("Export Notebook") { reader?.exportNotebook() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(reader == nil)
        }
    }
}
