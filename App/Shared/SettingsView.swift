import SwiftUI
import LibriKit

/// Highlight colours: each category owns one colour. Change, rename or hide them here.
struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section {
                ForEach(Array(app.categories.sorted { $0.sortOrder < $1.sortOrder }.enumerated()), id: \.element.id) { index, category in
                    CategoryRow(category: category, shortcut: index < 9 && category.id != Category.highlightID ? index + 1 : nil)
                }
            } header: {
                Text("Highlight colours")
            } footer: {
                Text("Picking a colour picks the category. On Mac, select text and press 1–9.")
            }
            Section {
                Button("Restore default colours") { app.resetCategories() }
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
