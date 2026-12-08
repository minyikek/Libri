import SwiftUI
import LibriKit

/// Shows the book's Markdown notebook (the same text that gets exported) and exports it.
struct NotebookView: View {
    let reader: ReaderModel
    @State private var exportedURL: URL?
    @State private var showSource = false

    var body: some View {
        let markdown = reader.app.notebookMarkdown(for: reader.book)
        // Re-render when annotations change.
        let _ = reader.annotations.count

        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if showSource {
                    Text(markdown)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                } else {
                    MarkdownBlocks(markdown: markdown)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    exportedURL = reader.exportNotebook()
                } label: {
                    Label("Export", systemImage: "square.and.arrow.down")
                }
                if let url = exportedURL ?? existingFile {
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    #if os(macOS)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        Label("Show in Finder", systemImage: "folder")
                    }
                    #endif
                }
                Spacer()
                Toggle("Markdown", isOn: $showSource)
                    .toggleStyle(.button)
                    .help("Show the raw Markdown")
            }
            .labelStyle(.iconOnly)
            .padding(10)
            .background(.bar)
        }
        .navigationTitle("Notebook")
    }

    private var existingFile: URL? {
        let url = reader.app.notebookURL(for: reader.book)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

/// Minimal block-level Markdown display: headings, quotes, bullets and checkboxes,
/// with inline formatting and links handled by `AttributedString`.
private struct MarkdownBlocks: View {
    let markdown: String

    var body: some View {
        let lines = bodyLines(markdown)
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            row(line)
        }
    }

    /// Drops YAML front matter and the footer rule.
    private func bodyLines(_ md: String) -> [String] {
        var lines = md.components(separatedBy: "\n")
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            lines.removeSubrange(0...end)
        }
        return lines
    }

    @ViewBuilder
    private func row(_ line: String) -> some View {
        if line.hasPrefix("#### ") {
            inline(String(line.dropFirst(5))).font(.subheadline.weight(.semibold)).padding(.top, 6)
        } else if line.hasPrefix("### ") {
            inline(String(line.dropFirst(4))).font(.headline).padding(.top, 8)
        } else if line.hasPrefix("## ") {
            inline(String(line.dropFirst(3))).font(.title3.weight(.semibold)).padding(.top, 14)
        } else if line.hasPrefix("# ") {
            inline(String(line.dropFirst(2))).font(.title2.weight(.bold))
        } else if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: line.hasPrefix("- [x]") ? "checkmark.square" : "square")
                inline(String(line.dropFirst(6)))
            }
        } else if line.hasPrefix("- ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•")
                inline(String(line.dropFirst(2)))
            }
        } else if line.trimmingCharacters(in: .whitespaces).hasPrefix(">") {
            let text = line.trimmingCharacters(in: .whitespaces).dropFirst().trimmingCharacters(in: .whitespaces)
            HStack(spacing: 8) {
                Rectangle().fill(.tertiary).frame(width: 3)
                inline(text).italic().foregroundStyle(.secondary)
            }
            .padding(.leading, line.hasPrefix(" ") ? 18 : 0)
        } else if line == "---" {
            Divider().padding(.vertical, 6)
        } else if line.isEmpty {
            Spacer().frame(height: 4)
        } else {
            inline(line.trimmingCharacters(in: .whitespaces))
                .padding(.leading, line.hasPrefix("  ") ? 18 : 0)
        }
    }

    private func inline(_ s: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attributed = try? AttributedString(markdown: s, options: options) {
            return Text(attributed)
        }
        return Text(s)
    }
}
