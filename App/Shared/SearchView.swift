import SwiftUI
import LibriKit

enum SearchScope: String, CaseIterable, Identifiable {
    case thisBook = "This Book"
    case allBooks = "All Books"
    var id: String { rawValue }
}

/// One search over your highlights, notes and the books' own text, with colour/tag/chapter filters.
/// ⌘F opens it for the current book, ⇧⌘F for every book.
struct SearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var scope: SearchScope
    /// The open book, if any (needed for "This Book").
    let currentBook: Book?

    @State private var query = ""
    @State private var categories: Set<String> = []
    @State private var tags: Set<String> = []
    @State private var chapter: String?
    @State private var includeBookText = true
    @State private var results = SearchResults()
    @FocusState private var searchFocused: Bool

    private var filter: SearchFilter {
        SearchFilter(bookId: scope == .thisBook ? currentBook?.id : nil,
                     categoryIds: categories, tagNames: tags,
                     chapter: scope == .thisBook ? chapter : nil,
                     includeBookText: includeBookText)
    }

    private var chapters: [String] {
        guard scope == .thisBook, let reader = app.activeReader else { return [] }
        var seen = Set<String>()
        return reader.annotations.compactMap(\.chapter).filter { seen.insert($0).inserted }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            resultsList
        }
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 640, minHeight: 460, idealHeight: 620)
        #endif
        .onAppear {
            if currentBook == nil { scope = .allBooks }
            searchFocused = true
            run()
        }
        .onChange(of: query) { _, _ in run() }
        .onChange(of: filter) { _, _ in run() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(scope == .thisBook ? "Search this book and your notes" : "Search all books and notes", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit { openFirst() }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel("Clear search")
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 10) {
                if currentBook != nil {
                    Picker("Scope", selection: $scope) {
                        ForEach(SearchScope.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }

                // Colour / category filter
                HStack(spacing: 5) {
                    ForEach(app.pickerCategories) { c in
                        let on = categories.contains(c.id)
                        Button {
                            if on { categories.remove(c.id) } else { categories.insert(c.id) }
                        } label: {
                            Circle().fill(Color(hex: c.colorHex))
                                .frame(width: 15, height: 15)
                                .overlay(Circle().strokeBorder(.primary.opacity(on ? 0.9 : 0.12), lineWidth: on ? 2 : 1))
                                .opacity(categories.isEmpty || on ? 1 : 0.35)
                        }
                        .buttonStyle(.plain)
                        .help(c.sectionTitle)
                        .accessibilityLabel("Only \(c.sectionTitle)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }

                FilterMenu(title: tags.isEmpty ? "Tags" : tags.sorted().map { "#\($0)" }.joined(separator: " "),
                           systemImage: "number", isActive: !tags.isEmpty) {
                    let all = (try? app.store.allTags().map(\.name)) ?? []
                    if all.isEmpty { Text("No tags yet. Type #tag in a note.") }
                    ForEach(all, id: \.self) { name in
                        Toggle("#\(name)", isOn: Binding(
                            get: { tags.contains(name) },
                            set: { if $0 { tags.insert(name) } else { tags.remove(name) } }
                        ))
                    }
                    if !tags.isEmpty { Divider(); Button("Any tag") { tags = [] } }
                }

                if !chapters.isEmpty {
                    FilterMenu(title: chapter ?? "Chapter", systemImage: "list.bullet", isActive: chapter != nil) {
                        Button("All chapters") { chapter = nil }
                        Divider()
                        ForEach(chapters, id: \.self) { c in Button(c) { chapter = c } }
                    }
                }

                Spacer(minLength: 0)
                Toggle("Book text", isOn: $includeBookText)
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help("Also search the text of the books, not just your highlights and notes")
            }
            .font(.callout)
        }
        .padding(14)
    }

    @ViewBuilder
    private var resultsList: some View {
        if results.isEmpty {
            ContentUnavailableView {
                Label(query.isEmpty ? "Search your library" : "No results", systemImage: "magnifyingglass")
            } description: {
                if app.booksBeingIndexed > 0 {
                    Text("Still reading the text of \(app.booksBeingIndexed) book\(app.booksBeingIndexed == 1 ? "" : "s")…")
                } else if query.isEmpty {
                    Text("Type to search, or pick a colour, tag or chapter to list matching highlights.")
                } else if filter.narrowsNotes {
                    Text("Filters only apply to your highlights and notes.")
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            List {
                if !results.notes.isEmpty {
                    Section("Highlights and notes (\(results.notes.count))") {
                        ForEach(results.notes) { hit in
                            NoteHitRow(hit: hit, showBook: scope == .allBooks)
                                .contentShape(Rectangle())
                                .onTapGesture { open(hit) }
                        }
                    }
                }
                if !results.pages.isEmpty {
                    Section("In the book\(scope == .allBooks ? "s" : "") (\(results.pages.count))") {
                        ForEach(results.pages) { hit in
                            PageHitRow(hit: hit, showBook: scope == .allBooks)
                                .contentShape(Rectangle())
                                .onTapGesture { open(hit) }
                        }
                    }
                }
            }
            #if os(macOS)
            .listStyle(.inset)
            #endif
        }
    }

    private func run() {
        guard !(query.isEmpty && !filter.narrowsNotes && scope == .allBooks) else {
            results = SearchResults()
            return
        }
        results = (try? app.store.search(query, filter: filter)) ?? SearchResults()
    }

    private func openFirst() {
        if let hit = results.notes.first { open(hit) } else if let hit = results.pages.first { open(hit) }
    }

    private func open(_ hit: NoteHit) {
        app.pendingJump = LibriLink.Target(book: hit.book.id, pageIndex: hit.annotation.pageIndex, annotation: hit.annotation.id)
        dismiss()
    }

    private func open(_ hit: PageHit) {
        app.pendingFindText = query
        app.pendingJump = LibriLink.Target(book: hit.book.id, pageIndex: hit.pageIndex)
        dismiss()
    }
}

private struct FilterMenu<Content: View>: View {
    let title: String
    let systemImage: String
    let isActive: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu {
            content()
        } label: {
            Label(title, systemImage: systemImage).lineLimit(1)
        }
        .fixedSize()
        .foregroundStyle(isActive ? Color.accentColor : Color.primary)
    }
}

private struct NoteHitRow: View {
    @Environment(AppModel.self) private var app
    let hit: NoteHit
    let showBook: Bool

    var body: some View {
        let category = app.category(id: hit.annotation.categoryId)
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: category.colorHex)).frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                if let title = hit.annotation.title, !title.isEmpty {
                    Text(title).font(.callout.weight(.semibold))
                }
                Text(markdown(hit.snippet)).font(.callout).lineLimit(3)
                HStack(spacing: 4) {
                    Image(systemName: category.symbol)
                    if showBook { Text(hit.book.title).lineLimit(1); Text("·") }
                    Text("p. \(hit.annotation.displayPage)")
                    if let chapter = hit.annotation.chapter { Text("· \(chapter)").lineLimit(1) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct PageHitRow: View {
    let hit: PageHit
    let showBook: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "doc.text").foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(markdown(hit.snippet)).font(.callout).lineLimit(3)
                HStack(spacing: 4) {
                    if showBook { Text(hit.book.title).lineLimit(1); Text("·") }
                    Text("page \(hit.pageIndex + 1)")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Snippets mark matches with **…**; show them in bold.
private func markdown(_ s: String) -> AttributedString {
    let flat = s.components(separatedBy: .newlines).joined(separator: " ")
    return (try? AttributedString(markdown: flat, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
        ?? AttributedString(flat)
}
