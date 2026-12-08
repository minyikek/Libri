import SwiftUI
import PDFKit
import LibriKit

/// PDFView subclass that routes highlight shortcuts and taps on highlights to the reader.
final class LibriPDFView: PDFView {
    weak var reader: ReaderModel?
    #if os(macOS)
    let notePopover = NotePopoverController()
    #endif

    #if os(macOS)
    override func keyDown(with event: NSEvent) {
        // 1–9 with no modifiers apply a category to the selected text (1 = Concept, 2 = Idea, 3 = Question…).
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        if mods.isEmpty, let chars = event.charactersIgnoringModifiers, let n = Int(chars), n >= 1, n <= 9,
           reader?.applyCategory(number: n) == true {
            return
        }
        if event.keyCode == 53, reader?.selectedAnnotationID != nil { // Esc
            reader?.selectedAnnotationID = nil
            return
        }
        // Single keys while reading (no modifiers, page has focus): N = notes, B = notebook.
        if mods.isEmpty, let key = event.charactersIgnoringModifiers?.lowercased(), let reader {
            switch key {
            case "n": reader.togglePanel(.annotations); return
            case "b": reader.togglePanel(.notebook); return
            case "t": reader.app.cycleReadingTheme(); return
            default: break
            }
        }
        // Return on a selected highlight reopens its note box.
        if mods.isEmpty, event.keyCode == 36, let id = reader?.selectedAnnotationID {
            showNoteEditor(for: id)
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 1, currentSelection == nil || currentSelection?.string?.isEmpty != false,
           let id = reader?.annotationID(at: point, in: self) {
            reader?.selectedAnnotationID = id
            showNoteEditor(for: id)
            return
        }
        reader?.selectedAnnotationID = nil
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        guard let reader, reader.hasTextSelection else { return menu }
        menu.insertItem(.separator(), at: 0)
        for (i, category) in reader.app.pickerCategories.enumerated().reversed() {
            let item = NSMenuItem(title: "Highlight as \(category.name)", action: #selector(highlightFromMenu(_:)),
                                  keyEquivalent: i < 9 ? String(i + 1) : "")
            item.keyEquivalentModifierMask = []
            item.target = self
            item.representedObject = category.id
            item.image = Self.swatch(hex: category.colorHex)
            menu.insertItem(item, at: 0)
        }
        return menu
    }

    @objc private func highlightFromMenu(_ sender: NSMenuItem) {
        guard let reader, let id = sender.representedObject as? String else { return }
        reader.highlightSelection(as: reader.app.category(id: id))
    }

    private static func swatch(hex: String) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            NSColor(hex: hex).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }
    #else
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard let reader, reader.hasTextSelection else { return }
        let actions = reader.app.pickerCategories.map { category in
            UIAction(title: category.name, image: UIImage(systemName: "circle.fill")?
                .withTintColor(UIColor(hex: category.colorHex), renderingMode: .alwaysOriginal)) { [weak reader] _ in
                reader?.highlightSelection(as: category)
            }
        }
        builder.insertChild(UIMenu(title: "Highlight", image: UIImage(systemName: "highlighter"), children: actions),
                            atStartOfMenu: .standardEdit)
    }

    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let reader else { return }
        let point = gesture.location(in: self)
        reader.selectedAnnotationID = reader.annotationID(at: point, in: self)
        if let id = reader.selectedAnnotationID { showNoteEditor(for: id) }
    }

    override var canBecomeFirstResponder: Bool { true }

    // Hardware keyboard on iPad/iPhone: 1–9 highlight or recolour, like on Mac.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses {
            if let key = press.key, key.modifierFlags.intersection([.command, .control, .alternate, .shift]).isEmpty,
               key.charactersIgnoringModifiers.lowercased() == "t" {
                reader?.app.cycleReadingTheme()
                return
            }
            if let key = press.key, key.modifierFlags.intersection([.command, .control, .alternate, .shift]).isEmpty,
               ["n", "b"].contains(key.charactersIgnoringModifiers.lowercased()) {
                NotificationCenter.default.post(name: .libriTogglePanel, object: reader,
                                                userInfo: ["tab": key.charactersIgnoringModifiers.lowercased()])
                return
            }
            guard let key = press.key, key.modifierFlags.intersection([.command, .control, .alternate]).isEmpty,
                  let n = Int(key.charactersIgnoringModifiers), n >= 1, n <= 9,
                  reader?.applyCategory(number: n) == true else { continue }
            return
        }
        super.pressesBegan(presses, with: event)
    }
    #endif
}

#if os(macOS)
typealias PlatformViewRepresentable = NSViewRepresentable
#else
typealias PlatformViewRepresentable = UIViewRepresentable
#endif

struct PDFKitView: PlatformViewRepresentable {
    let reader: ReaderModel

    final class Coordinator: NSObject {
        let reader: ReaderModel
        init(reader: ReaderModel) { self.reader = reader }

        @objc func selectionChanged(_ note: Notification) {
            guard let view = note.object as? PDFView else { return }
            let hasText = !(view.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            if reader.hasTextSelection != hasText { reader.hasTextSelection = hasText }
            if hasText { reader.selectedAnnotationID = nil }
        }

        @objc func pageChanged(_ note: Notification) {
            reader.pageChanged()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(reader: reader) }

    private func makeView(context: Context) -> LibriPDFView {
        let view = LibriPDFView()
        view.pageShadowsEnabled = true
        #if os(macOS)
        view.backgroundColor = .underPageBackgroundColor
        #else
        view.backgroundColor = .secondarySystemBackground
        let tap = UITapGestureRecognizer(target: view, action: #selector(LibriPDFView.handleTap(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        #endif
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.selectionChanged(_:)),
                                               name: .PDFViewSelectionChanged, object: view)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)),
                                               name: .PDFViewPageChanged, object: view)
        reader.attach(view)
        return view
    }

    #if os(macOS)
    func makeNSView(context: Context) -> LibriPDFView { makeView(context: context) }
    func updateNSView(_ view: LibriPDFView, context: Context) {}
    static func dismantleNSView(_ view: LibriPDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }
    #else
    func makeUIView(context: Context) -> LibriPDFView { makeView(context: context) }
    func updateUIView(_ view: LibriPDFView, context: Context) {}
    static func dismantleUIView(_ view: LibriPDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }
    #endif
}

extension Notification.Name {
    /// iPhone/iPad keyboard: N or B pressed on the page; the reader screen opens the matching sheet.
    static let libriTogglePanel = Notification.Name("libriTogglePanel")
}
