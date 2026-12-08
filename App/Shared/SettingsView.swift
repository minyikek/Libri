import SwiftUI
import LibriKit

/// Highlight colours: each category owns one colour. Change, rename or hide them here.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("opensNoteAfterHighlighting") private var opensNote = true

    var body: some View {
        Form {
            Section {
                Picker("Page", selection: Binding(get: { app.readingTheme }, set: { app.readingTheme = $0 })) {
                    ForEach(ReadingTheme.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Matte paper texture", isOn: Binding(get: { app.matteTexture }, set: { app.matteTexture = $0 }))
            } header: {
                Text("Reading")
            } footer: {
                Text(app.readingTheme.detail + " Press T while reading to switch. Highlight colours stay true on every page tone.")
            }
            Section {
                ForEach(Array(app.categories.sorted { $0.sortOrder < $1.sortOrder }.enumerated()), id: \.element.id) { index, category in
                    CategoryRow(category: category, shortcut: index < 9 && category.id != Category.highlightID ? index + 1 : nil)
                }
            } header: {
                Text("Highlight colours")
            } footer: {
                Text("Picking a colour picks the category. Select text and press 1–9 to highlight; press 1–9 again to switch the colour.")
            }
            Section {
                Button("Restore default colours") { app.resetCategories() }
            }
            Section {
                Toggle("Write a note after highlighting", isOn: $opensNote)
            } footer: {
                Text("A note box opens right next to each new highlight. Leave it empty for a plain highlight.")
            }
            Section("Notebooks") {
                LabeledContent("Saved to", value: app.notebooksDirectory.path)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        #if os(macOS)
        .frame(width: 480, height: 620)
        #endif
    }
}

private struct CategoryRow: View {
    @Environment(AppModel.self) private var app
    let category: LibriKit.Category
    let shortcut: Int?

    var body: some View {
        HStack {
            ColorPicker("", selection: Binding(
                get: { Color(hex: category.colorHex) },
                set: { var c = category; c.colorHex = $0.hexString; app.save(c) }
            ), supportsOpacity: false)
            .labelsHidden()
            Image(systemName: category.symbol).frame(width: 20).foregroundStyle(.secondary)
            TextField("Name", text: Binding(
                get: { category.name },
                set: { var c = category; c.name = $0; app.save(c) }
            ))
            if let shortcut {
                Text("\(shortcut)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }
            Toggle("Show", isOn: Binding(
                get: { !category.isHidden },
                set: { var c = category; c.isHidden = !$0; app.save(c) }
            ))
            .labelsHidden()
            .disabled(category.id == Category.highlightID)
        }
    }
}
