import SwiftUI
import PDFKit
import LibriKit

/// The reading screen. The book is the focus: every sidebar and panel starts closed.
struct ReaderView: View {
    @Environment(AppModel.self) private var app
    let book: Book
    @State private var reader: ReaderModel?

    var body: some View {
        Group {
            if let reader {
                ReaderContent(reader: reader)
            } else {
                ProgressView()
            }
        }
        .onAppear {
            if reader == nil { reader = ReaderModel(app: app, book: book) }
            app.activeReader = reader
        }
        .onChange(of: app.pendingJump) { _, jump in
            // A libri:// link for the book that's already open.
            if let jump, let reader, jump.book == reader.book.id, reader.pdfView != nil {
                app.pendingJump = nil
                reader.go(to: jump)
            }
        }
        .onDisappear {
            reader?.exportNotebookIfNeeded()
            reader?.stop()
            if app.activeReader === reader { app.activeReader = nil }
        }
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case annotations = "Notes"
    case notebook = "Notebook"
    var id: String { rawValue }
}

private struct ReaderContent: View {
    @Bindable var reader: ReaderModel

    // The annotations panel starts closed (not remembered between books).
    #if os(macOS)
    #else
    @State private var sheet: ReaderSheet?
    #endif

    var body: some View {
        #if os(macOS)
        page
            .inspector(isPresented: $reader.showInspector) {
                InspectorPanel(reader: reader, tab: $reader.inspectorTab)
                    .inspectorColumnWidth(min: 280, ideal: 340, max: 480)
            }
            .toolbar { macToolbar }
            .pageToneToolbar(reader.app.readingTheme, bars: .windowToolbar)
        .navigationTitle(reader.book.title)
        .navigationSubtitle(pageSubtitle)
        .focusedSceneValue(\.reader, reader)
        .onChange(of: reader.selectedAnnotationID) { _, id in
            if id != nil, reader.showInspector { reader.inspectorTab = .annotations }
        }
        #else
        page
            .navigationTitle(reader.book.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { phoneToolbar }
            .pageToneToolbar(reader.app.readingTheme, bars: .navigationBar, .bottomBar)
            .onReceive(NotificationCenter.default.publisher(for: .libriTogglePanel)) { note in
                guard (note.object as AnyObject?) === reader, let tab = note.userInfo?["tab"] as? String else { return }
                let target: ReaderSheet = tab == "b" ? .notebook : .annotations
                sheet = sheet == target ? nil : target
            }
            .sheet(item: $sheet) { sheet in
                NavigationStack {
                    Group {
                        switch sheet {
                        case .outline: OutlineSidebar(reader: reader, onSelect: { self.sheet = nil })
                        case .annotations: AnnotationsPanel(reader: reader, onJump: { self.sheet = nil })
                        case .notebook: NotebookView(reader: reader)
                        case .note: AnnotationsPanel(reader: reader, onJump: { self.sheet = nil }, editingOnly: true)
                        }
                    }
                    .toolbar { Button("Done") { self.sheet = nil } }
                }
                .presentationDetents([.medium, .large])
            }
        #endif
    }

    private var page: some View {
        PDFKitView(reader: reader)
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .bottom) {
                HighlightPalette(reader: reader, onEditNote: openNote)
                    .padding(.bottom, 20)
            }
    }

    private var pageSubtitle: String {
        guard let doc = reader.document, doc.pageCount > 0 else { return "" }
        let label = doc.page(at: reader.currentPageIndex)?.label
        let number = reader.currentPageIndex + 1
        if let label, label != String(number) { return "Page \(label) (\(number) of \(doc.pageCount))" }
        return "Page \(number) of \(doc.pageCount)"
    }

    private func openNote() {
        #if os(macOS)
        reader.inspectorTab = .annotations
        reader.showInspector = true
        #else
        sheet = .note
        #endif
    }

    #if os(macOS)
    @ToolbarContentBuilder
    private var macToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Page layout", selection: Binding(
                get: { reader.pagesPerView },
                set: { reader.setPagesPerView($0) }
            )) {
                Label("Single Page", systemImage: "rectangle.portrait").tag(1)
                Label("Two Pages", systemImage: "book.pages").tag(2)
            }
            .pickerStyle(.segmented)
            .help("Single page (⌘1) or two pages side by side (⌘2)")
        }
        ToolbarItem(placement: .primaryAction) {
            ReadingThemeMenu(app: reader.app)
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                reader.app.searchRequest = .thisBook
            } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            .help("Search this book and your notes (⌘F). All books: ⇧⌘F")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                reader.togglePanel(.notebook)
            } label: {
                Label("Notebook", systemImage: "text.book.closed")
            }
            .help("Show or hide this book’s notebook (B or ⇧⌘B)")
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                reader.togglePanel(.annotations)
            } label: {
                Label("Notes", systemImage: "sidebar.right")
            }
            .help("Show or hide your notes so far (N or ⇧⌘N)")
        }
    }
    #else
    @ToolbarContentBuilder
    private var phoneToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            Button { sheet = .outline } label: { Label("Contents", systemImage: "list.bullet") }
            Button { reader.app.searchRequest = .thisBook } label: { Label("Search", systemImage: "magnifyingglass") }
                .keyboardShortcut("f", modifiers: .command)
            ReadingThemeMenu(app: reader.app)
            Spacer()
            Text("\(reader.currentPageIndex + 1) / \(reader.document?.pageCount ?? 0)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button { sheet = sheet == .annotations ? nil : .annotations } label: { Label("Notes", systemImage: "highlighter") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button { sheet = sheet == .notebook ? nil : .notebook } label: { Label("Notebook", systemImage: "text.book.closed") }
                .keyboardShortcut("b", modifiers: [.command, .shift])
        }
    }
    #endif
}

#if os(iOS)
enum ReaderSheet: String, Identifiable {
    case outline, annotations, notebook, note
    var id: String { rawValue }
}
#endif

// MARK: - Inspector (Mac right panel)

struct InspectorPanel: View {
    @Bindable var reader: ReaderModel
    @Binding var tab: InspectorTab

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $tab) {
                ForEach(InspectorTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            Divider()
            switch tab {
            case .annotations: AnnotationsPanel(reader: reader)
            case .notebook: NotebookView(reader: reader)
            }
        }
    }
}

// MARK: - Outline sidebar

struct OutlineSidebar: View {
    let reader: ReaderModel
    var onSelect: () -> Void = {}

    var body: some View {
        Group {
            if reader.outline.isEmpty {
                ContentUnavailableView("No contents", systemImage: "list.bullet.indent",
                                       description: Text("This PDF has no table of contents."))
            } else {
                List {
                    OutlineGroup(reader.outline, children: \.children) { item in
                        Button {
                            if let page = item.pageIndex { reader.go(toPageIndex: page) }
                            onSelect()
                        } label: {
                            HStack {
                                Text(item.title).lineLimit(2)
                                Spacer()
                                if let page = item.pageIndex {
                                    Text(reader.document?.page(at: page)?.label ?? "\(page + 1)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .navigationTitle("Contents")
    }
}

/// Quick switch for the page tone (also T while reading, and Settings).
struct ReadingThemeMenu: View {
    @Bindable var app: AppModel

    var body: some View {
        Menu {
            Picker("Page", selection: $app.readingTheme) {
                ForEach(ReadingTheme.allCases) { Label($0.name, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
            Toggle("Matte Texture", isOn: $app.matteTexture)
        } label: {
            Label("Page: \(app.readingTheme.name)", systemImage: app.readingTheme.symbol)
        }
        .help("Page tone: Original, E-ink, Soft White, Sage or Night (T)")
    }
}

extension View {
    /// Tints the bars around the book to the page tone (white, paper or night), with text and
    /// icons that stay readable on it.
    func pageToneToolbar(_ theme: ReadingTheme, bars: ToolbarPlacement...) -> some View {
        var view = AnyView(self)
        for bar in bars {
            view = AnyView(view
                .toolbarBackground(theme.pageColor, for: bar)
                .toolbarBackgroundVisibility(.visible, for: bar)
                .toolbarColorScheme(theme.isDark ? .dark : .light, for: bar))
        }
        return view
    }
}
