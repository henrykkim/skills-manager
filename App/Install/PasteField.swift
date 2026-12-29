import AppKit
import SwiftUI

/// The Install panel's paste box. A plain text view rather than `TextEditor`,
/// which accepts dropped links itself and inserts them into the middle of
/// whatever is already there. Here drops fall through to the panel, which
/// replaces the text. Tab leaves the field instead of typing a tab.
struct PasteField: NSViewRepresentable {
    @Binding var text: String
    var isLocked: Bool
    var label: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = PasteTextView(frame: .zero)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .medium)
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        // Commands must stay exactly as typed: no curly quotes, no "--" to "—".
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let textView = scroll.documentView as? PasteTextView else { return }
        context.coordinator.text = $text
        if textView.string != text { textView.string = text }
        textView.setAccessibilityLabel(label)
        textView.textColor = isLocked ? .tertiaryLabelColor : .labelColor
        guard textView.isEditable == isLocked else { return }
        textView.isEditable = !isLocked
        textView.isSelectable = !isLocked
        guard let window = textView.window else { return }
        // Let go of the keyboard while locked, so Return reaches Done.
        if isLocked, window.firstResponder === textView { window.makeFirstResponder(nil) }
        if !isLocked { window.makeFirstResponder(textView) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertTab(_:)): textView.window?.selectNextKeyView(nil); return true
            case #selector(NSResponder.insertBacktab(_:)): textView.window?.selectPreviousKeyView(nil); return true
            default: return false
            }
        }
    }
}

final class PasteTextView: NSTextView {
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [] }
    override func updateDragTypeRegistration() { unregisterDraggedTypes() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if isEditable { window?.makeFirstResponder(self) }
    }
}
