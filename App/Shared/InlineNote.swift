import SwiftUI
import PDFKit
import LibriKit

/// The small box that pops up right next to a highlight so you can type a note without looking away.
/// - Return saves and closes (⌥Return / Shift-Return for a new line). Esc or clicking away also saves.
/// - While the box is empty, 1–9 change the colour; once you've typed, use ⌥1–9.
struct InlineNoteView: View {
    let reader: ReaderModel
    let annotationID: UUID
    var close: () -> Void

    @State private var text = ""
    @State private var loaded = false
    @FocusState private var focused: Bool

    private var annotation: Annotation? {
        reader.annotations.first { $0.id == annotationID }
    }

    var body: some View {
        if let annotation {
            let category = reader.app.category(id: annotation.categoryId)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    ForEach(Array(reader.app.pickerCategories.enumerated()), id: \.element.id) { index, c in
                        Button {
                            reader.recolor(annotation, to: c)
                        } label: {
                            Circle()
                                .fill(Color(hex: c.colorHex))
                                .frame(width: 16, height: 16)
                                .overlay(Circle().strokeBorder(.primary.opacity(c.id == annotation.categoryId ? 0.9 : 0.15),
                                                               lineWidth: c.id == annotation.categoryId ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .help("\(c.name) (\(index + 1))")
                        .accessibilityLabel(c.name)
                    }
                    Spacer(minLength: 8)
                    Button(role: .destructive) {
                        text = ""
                        reader.delete(annotation)
                        close()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Delete highlight")
                    .accessibilityLabel("Delete highlight")
                }

                TextField(placeholder(for: category), text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(1...8)
                    .focused($focused)
                    .onSubmit(commitAndClose)
                    .onKeyPress(characters: .decimalDigits, phases: .down) { press in
                        // Empty box: digits pick a colour. Otherwise ⌥digit does.
                        guard text.isEmpty || press.modifiers.contains(.option),
                              let n = Int(String(press.characters.last ?? " ")),
                              n >= 1, n <= reader.app.pickerCategories.count else { return .ignored }
                        reader.recolor(annotation, to: reader.app.pickerCategories[n - 1])
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        commitAndClose()
                        return .handled
                    }

                Text(text.isEmpty ? "\(category.name) · 1–9 change colour · Return to finish"
                                  : "\(category.name) · ⌥1–9 change colour · Return to save")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(width: 300)
            .onAppear {
                if !loaded {
                    text = reader.inlineNoteText(for: annotation)
                    loaded = true
                }
                // Let the popover finish appearing before taking focus.
                DispatchQueue.main.async { focused = true }
            }
            .onDisappear(perform: commit)
        }
    }

    private func placeholder(for category: LibriKit.Category) -> String {
        switch category.id {
        case Category.conceptID: "What does this concept mean?"
        case Category.ideaID: "Your idea…"
        case Category.questionID: "What needs clarifying?"
        case Category.lookBackID: "Why come back here?"
        case Category.actionID: "What will you do?"
        default: "Add a note…"
        }
    }

    private func commit() {
        guard loaded else { return }
        reader.saveInlineNote(annotationID: annotationID, text: text)
    }

    private func commitAndClose() {
        commit()
        close()
    }
}

// MARK: - Showing it next to the highlight

extension LibriPDFView {
    /// The highlight's bounds in this view's coordinates.
    func viewRect(for annotationID: UUID) -> CGRect? {
        guard let reader, let annotation = reader.annotations.first(where: { $0.id == annotationID }),
              let page = document?.page(at: annotation.pageIndex), !annotation.rects.isEmpty else { return nil }
        let union = annotation.rects
            .map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            .reduce(CGRect.null) { $0.union($1) }
        let rect = convert(union, from: page)
        return rect.intersection(bounds).isNull ? nil : rect
    }
}

#if os(macOS)
final class NotePopoverController: NSObject, NSPopoverDelegate {
    private var popover: NSPopover?
    private weak var anchor: NSView?

    func show(reader: ReaderModel, annotationID: UUID, in view: LibriPDFView) {
        popover?.close()
        guard view.window != nil, let rect = view.viewRect(for: annotationID) else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let content = InlineNoteView(reader: reader, annotationID: annotationID) { [weak popover] in
            popover?.performClose(nil)
        }
        popover.contentViewController = NSHostingController(rootView: content)
        // Below the text, where your eyes already are; PDFKit flips to above if there's no room.
        popover.show(relativeTo: rect.insetBy(dx: 0, dy: -2), of: view, preferredEdge: .minY)
        self.popover = popover
        self.anchor = view
    }

    func close() { popover?.performClose(nil) }

    func popoverDidClose(_ notification: Notification) {
        // Hand the keyboard back to the page so 1–9 keep working on this highlight.
        if let view = anchor { view.window?.makeFirstResponder(view) }
        popover = nil
    }
}

extension LibriPDFView {
    func showNoteEditor(for annotationID: UUID) {
        guard let reader else { return }
        notePopover.show(reader: reader, annotationID: annotationID, in: self)
    }
}
#else
extension LibriPDFView: UIPopoverPresentationControllerDelegate {
    func showNoteEditor(for annotationID: UUID) {
        guard let reader, let rect = viewRect(for: annotationID),
              var presenter = window?.rootViewController else { return }
        while let next = presenter.presentedViewController { presenter = next }
        if presenter is NoteHostingController { return }

        var host: NoteHostingController!
        host = NoteHostingController(rootView: AnyView(
            InlineNoteView(reader: reader, annotationID: annotationID) { [weak host] in
                host?.dismiss(animated: true)
            }
        ))
        host.modalPresentationStyle = .popover
        host.preferredContentSize = CGSize(width: 320, height: 130)
        if let pop = host.popoverPresentationController {
            pop.sourceView = self
            pop.sourceRect = rect
            pop.permittedArrowDirections = [.up, .down]
            pop.delegate = self
        }
        presenter.present(host, animated: true)
    }

    // Keep it a small bubble by the text on iPhone too, instead of a full-screen sheet.
    public func adaptivePresentationStyle(for controller: UIPresentationController,
                                          traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        .none
    }
}

final class NoteHostingController: UIHostingController<AnyView> {}
#endif
