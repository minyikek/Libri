import SwiftUI
import LibriKit

@main
struct LibriApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            RootView()
                .environment(app)
                .frame(minWidth: 640, minHeight: 480)
                .onOpenURL { handle($0) }
        }
        .defaultSize(width: 1200, height: 860)
        .commands {
            SidebarCommands()
            InspectorCommands()
            ReaderCommands(app: app)
            CommandGroup(after: .textEditing) {
                Button("Search This Book…") { app.searchRequest = .thisBook }
                    .keyboardShortcut("f", modifiers: .command)
                Button("Search All Books…") { app.searchRequest = .allBooks }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
                .environment(app)
        }
        #else
        WindowGroup {
            RootView()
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
    let app: AppModel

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
            Divider()
            Button(reader?.showInspector == true && reader?.inspectorTab == .annotations ? "Hide Notes" : "Show Notes") {
                reader?.togglePanel(.annotations)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(reader == nil)
            Button(reader?.showInspector == true && reader?.inspectorTab == .notebook ? "Hide Notebook" : "Show Notebook") {
                reader?.togglePanel(.notebook)
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
            .disabled(reader == nil)
            Divider()
            Picker("Page Tone", selection: Binding(get: { app.readingTheme }, set: { app.readingTheme = $0 })) {
                ForEach(Array(ReadingTheme.allCases.enumerated()), id: \.element) { index, theme in
                    Text(theme.name).tag(theme)
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
                }
            }
            Toggle("Matte Paper Texture", isOn: Binding(get: { app.matteTexture }, set: { app.matteTexture = $0 }))
            Divider()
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
