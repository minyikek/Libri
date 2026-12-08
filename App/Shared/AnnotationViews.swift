import SwiftUI
import LibriKit

// MARK: - Floating colour palette

/// Appears over the page when text is selected (tap a colour to highlight) or a highlight is
/// tapped (recolour, add a note, delete). Colour = category.
struct HighlightPalette: View {
    @Bindable var reader: ReaderModel
    var onEditNote: () -> Void

    var body: some View {
        // Only for fresh text selections: an existing highlight is edited in the note box beside it.
        let selected: Annotation? = nil
        if reader.hasTextSelection {
            HStack(spacing: 10) {
                ForEach(Array(reader.app.pickerCategories.enumerated()), id: \.element.id) { index, category in
                    let isCurrent = selected?.categoryId == category.id
                    Button {
                        if let selected { reader.recolor(selected, to: category) }
                        else { reader.highlightSelection(as: category) }
                    } label: {
                        Circle()
                            .fill(Color(hex: category.colorHex))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(.primary.opacity(isCurrent ? 0.9 : 0.15), lineWidth: isCurrent ? 2.5 : 1))
                            .padding(2)
                    }
                    .buttonStyle(.plain)
                    .help(index < 9 ? "\(category.name) (\(index + 1))" : category.name)
                    .accessibilityLabel(category.name)
                }
                if let selected {
                    Divider().frame(height: 22)
                    Button(action: onEditNote) {
                        Image(systemName: "square.and.pencil")
                    }
                    .buttonStyle(.plain)
                    .help("Add a note")
                    .accessibilityLabel("Edit note")
                    Button(role: .destructive) {
                        reader.delete(selected)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .help("Delete highlight")
                    .accessibilityLabel("Delete highlight")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - Annotations list

struct AnnotationsPanel: View {
    @Bindable var reader: ReaderModel
    var onJump: () -> Void = {}
    /// iPhone: show only the editor for the tapped highlight.
    var editingOnly = false

    // Filters: colours, a tag, a chapter, and text. Combine them, e.g. red Questions in Chapter 3.
    @State private var categoryFilter: Set<String> = []
    @State private var tagFilter: String?
    @State private var chapterFilter: String?
    @State private var textFilter = ""

    private var isFiltering: Bool {
        !categoryFilter.isEmpty || tagFilter != nil || chapterFilter != nil || !textFilter.isEmpty
    }

    private func matches(_ a: Annotation) -> Bool {
        if !categoryFilter.isEmpty && !categoryFilter.contains(a.categoryId) { return false }
        if let tagFilter, !reader.tags(for: a.id).contains(tagFilter) { return false }
        if let chapterFilter, a.chapter != chapterFilter { return false }
        let q = textFilter.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            let haystack = [a.quote, a.title ?? "", a.note ?? "", reader.tags(for: a.id).joined(separator: " ")]
                .joined(separator: " ")
            return q.split(separator: " ").allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
        }
        return true
    }

    private var chapters: [String] {
        var seen = Set<String>()
        return reader.annotations.compactMap(\.chapter).filter { seen.insert($0).inserted }
    }

    var body: some View {
        let categories = reader.app.pickerCategories
        let visible = reader.annotations.filter(matches)
        let grouped = Dictionary(grouping: visible, by: \.categoryId)

        VStack(spacing: 0) {
            if !editingOnly && !reader.annotations.isEmpty { filterBar(categories) }
            List {
                if let selected = reader.selectedAnnotation {
                    Section("Selected") {
                        AnnotationEditor(reader: reader, annotation: selected)
                    }
                }
                if !editingOnly {
                    if reader.annotations.isEmpty {
                        ContentUnavailableView("No highlights yet", systemImage: "highlighter",
                                               description: Text("Select text, then pick a colour.\nBlue = concept, yellow = idea, red = question."))
                    } else if visible.isEmpty {
                        ContentUnavailableView {
                            Label("Nothing matches", systemImage: "line.3.horizontal.decrease.circle")
                        } actions: {
                            Button("Clear filters", action: clearFilters)
                        }
                    }
                    ForEach(categories) { category in
                        if let items = grouped[category.id], !items.isEmpty {
                            Section {
                                ForEach(items) { annotation in
                                    AnnotationRow(annotation: annotation, category: category,
                                                  tags: reader.tags(for: annotation.id),
                                                  isSelected: annotation.id == reader.selectedAnnotationID)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            reader.go(to: annotation)
                                            onJump()
                                        }
                                        .contextMenu {
                                            Button("Delete", role: .destructive) { reader.delete(annotation) }
                                        }
                                }
                            } header: {
                                Label {
                                    Text("\(category.sectionTitle) (\(items.count))")
                                } icon: {
                                    Circle().fill(Color(hex: category.colorHex)).frame(width: 10, height: 10)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(editingOnly ? "Note" : "Notes")
    }

    private func clearFilters() {
        categoryFilter = []
        tagFilter = nil
        chapterFilter = nil
        textFilter = ""
    }

    private func filterBar(_ categories: [LibriKit.Category]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary)
                TextField("Filter notes", text: $textFilter)
                    .textFieldStyle(.plain)
                if isFiltering {
                    Button("Clear", action: clearFilters).buttonStyle(.borderless).font(.caption)
                }
            }
            HStack(spacing: 5) {
                ForEach(categories) { c in
                    let on = categoryFilter.contains(c.id)
                    Button {
                        if on { categoryFilter.remove(c.id) } else { categoryFilter.insert(c.id) }
                    } label: {
                        Circle().fill(Color(hex: c.colorHex))
                            .frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(.primary.opacity(on ? 0.9 : 0.12), lineWidth: on ? 2 : 1))
                            .opacity(categoryFilter.isEmpty || on ? 1 : 0.35)
                    }
                    .buttonStyle(.plain)
                    .help("Only \(c.sectionTitle)")
                    .accessibilityLabel("Only \(c.sectionTitle)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer(minLength: 4)
                let tags = reader.tagsInBook
                if !tags.isEmpty {
                    Menu {
                        Button("Any tag") { tagFilter = nil }
                        Divider()
                        ForEach(tags, id: \.self) { t in Button("#\(t)") { tagFilter = t } }
                    } label: {
                        Text(tagFilter.map { "#\($0)" } ?? "Tag").lineLimit(1)
                    }
                    .fixedSize()
                    .foregroundStyle(tagFilter == nil ? Color.primary : Color.accentColor)
                }
                if chapters.count > 1 {
                    Menu {
                        Button("All chapters") { chapterFilter = nil }
                        Divider()
                        ForEach(chapters, id: \.self) { c in Button(c) { chapterFilter = c } }
                    } label: {
                        Text(chapterFilter ?? "Chapter").lineLimit(1)
                    }
                    .fixedSize()
                    .foregroundStyle(chapterFilter == nil ? Color.primary : Color.accentColor)
                }
            }
            .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct AnnotationRow: View {
    let annotation: Annotation
    let category: LibriKit.Category
    var tags: [String] = []
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(hex: category.colorHex))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                if let title = annotation.title, !title.isEmpty {
                    Text(title).font(.callout.weight(.semibold))
                }
                Text(annotation.quote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                if let note = annotation.note, !note.isEmpty {
                    Text(note).font(.callout).lineLimit(3)
                }
                if !tags.isEmpty {
                    Text(tags.map { "#\($0)" }.joined(separator: " "))
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
                HStack(spacing: 4) {
                    Image(systemName: category.symbol)
                    Text("p. \(annotation.displayPage)")
                    if let chapter = annotation.chapter { Text("· \(chapter)").lineLimit(1) }
                    if annotation.isResolved { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.12) : nil)
    }
}

/// Edit the category, title (concept name / question), note and done state of one highlight.
private struct AnnotationEditor: View {
    let reader: ReaderModel
    let annotation: Annotation
    @State private var title = ""
    @State private var note = ""
    @State private var tags = ""

    var body: some View {
        let category = reader.app.category(id: annotation.categoryId)
        VStack(alignment: .leading, spacing: 10) {
            Picker("Category", selection: Binding(
                get: { annotation.categoryId },
                set: { id in reader.recolor(annotation, to: reader.app.category(id: id)) }
            )) {
                ForEach(reader.app.pickerCategories) { c in
                    Label(c.name, systemImage: "circle.fill").tint(Color(hex: c.colorHex)).tag(c.id)
                }
            }

            Text("“\(annotation.quote)”")
                .font(.callout).italic()
                .foregroundStyle(.secondary)
                .lineLimit(6)

            if let label = titleLabel(for: category.id) {
                TextField(label, text: $title, axis: .vertical)
                    .onSubmit(save)
            }
            TextField(noteLabel(for: category.id), text: $note, axis: .vertical)
                .lineLimit(2...8)
            TextField("Tags, e.g. exam, chapter-3", text: $tags)
                .onSubmit(save)

            if category.id == Category.questionID || category.id == Category.actionID {
                Toggle(category.id == Category.questionID ? "Answered" : "Done", isOn: Binding(
                    get: { annotation.isResolved },
                    set: { var a = annotation; a.isResolved = $0; a.title = clean(title); a.note = clean(note); reader.update(a) }
                ))
            }

            HStack {
                Button("Save", action: save).keyboardShortcut(.return, modifiers: .command)
                Spacer()
                Button("Delete", role: .destructive) { reader.delete(annotation) }
            }
        }
        .textFieldStyle(.roundedBorder)
        .onAppear(perform: load)
        .onChange(of: annotation.id) { _, _ in load() }
        .onDisappear(perform: saveIfChanged)
    }

    private func load() {
        title = annotation.title ?? ""
        note = annotation.note ?? ""
        tags = reader.tags(for: annotation.id).joined(separator: ", ")
    }

    private var tagList: [String] {
        tags.split(whereSeparator: { $0 == "," || $0.isWhitespace }).compactMap { Tag.normalize(String($0)) }
    }

    private func saveIfChanged() {
        if clean(title) != annotation.title || clean(note) != annotation.note
            || tagList != reader.tags(for: annotation.id) { save() }
    }

    private func save() {
        var a = annotation
        a.title = clean(title)
        a.note = clean(note)
        reader.update(a)
        let wanted = tagList + Tag.hashtags(in: note)
        if wanted != reader.tags(for: annotation.id) { reader.setTags(wanted, for: annotation.id) }
    }

    private func clean(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private func titleLabel(for id: String) -> String? {
        switch id {
        case Category.conceptID: "Concept name"
        case Category.questionID: "Your question (leave empty if it just needs clarifying)"
        case Category.actionID: "What to do"
        default: nil
        }
    }

    private func noteLabel(for id: String) -> String {
        switch id {
        case Category.conceptID: "Definition in your own words"
        case Category.questionID: annotation.isResolved ? "Answer" : "Thoughts so far / answer"
        case Category.ideaID: "Your idea"
        case Category.lookBackID: "Why look back here?"
        default: "Note"
        }
    }
}
