import AppKit
import SwiftUI
import SkillsManagerCore

extension View {
    /// Hangs the Install panel from the toolbar's + button.
    func installPopover(isPresented: Binding<Bool>, focusRequest: Int, model: InstallSheetModel) -> some View {
        background(InstallPopoverPresenter(isPresented: isPresented, focusRequest: focusRequest, model: model)
            .accessibilityHidden(true))
    }
}

/// How tall the panel may get right now; the presenter updates it.
@MainActor
@Observable
final class InstallPanelRoom {
    var maximumHeight: CGFloat = 600
}

/// Presents the panel in an `NSPopover` directly. SwiftUI's `.popover` can't
/// do two things this needs: stay open when the user switches to a browser to
/// copy a link (it closes even with `interactiveDismissDisabled`), and grow
/// without the heading dipping (it snaps to the new size and re-centres).
private struct InstallPopoverPresenter: NSViewRepresentable {
    @Binding var isPresented: Bool
    var focusRequest: Int
    let model: InstallSheetModel

    func makeCoordinator() -> InstallPopoverController {
        InstallPopoverController(model: model)
    }

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let controller = context.coordinator
        controller.onClosed = { isPresented = false }
        let presented = isPresented, request = focusRequest
        // After this update, so opening can't change state mid-render.
        DispatchQueue.main.async {
            controller.update(presented: presented, focusRequest: request, in: view.window)
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: InstallPopoverController) {
        coordinator.close()
    }
}

@MainActor
final class InstallPopoverController: NSObject, NSPopoverDelegate {
    static let width: CGFloat = 480
    private static let resizeDuration = 0.28

    var onClosed: () -> Void = {}
    private let model: InstallSheetModel
    private let room = InstallPanelRoom()
    private var popover: NSPopover?
    private weak var parent: NSWindow?
    private var escapeMonitor: Any?
    private var lastFocusRequest = 0
    /// Moved sideways from under the + button to stay on screen.
    private var isShifted = false

    private var displayLink: CADisplayLink?
    private var startHeight: CGFloat = 0
    private var targetHeight: CGFloat = 0
    private var startTime: CFTimeInterval = 0

    init(model: InstallSheetModel) { self.model = model }

    func update(presented: Bool, focusRequest: Int, in window: NSWindow?) {
        if !presented { close() }
        else if popover == nil { if let window { open(in: window) } }
        else if focusRequest != lastFocusRequest { popover?.contentViewController?.view.window?.makeKey() }
        lastFocusRequest = focusRequest
    }

    func close() { popover?.close() }

    private func requestClose() {
        guard !model.isInstalling else { return }
        model.reset()
        close()
    }

    // MARK: opening

    private func open(in window: NSWindow) {
        parent = window
        targetHeight = 0
        isShifted = false
        updateRoom()

        let popover = NSPopover()
        // Closes only when we say so: Cancel, Done, Esc or the + button.
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.delegate = self

        let host = NSHostingController(rootView: InstallPanel(
            model: model, room: room,
            onHeight: { [weak self] in self?.resize(to: $0) },
            onClose: { [weak self] in self?.requestClose() }))
        host.sizingOptions = []
        let content = InstallDropView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 200))
        content.onDrop = { [weak self] in self?.model.accept($0) }
        host.view.frame = content.bounds
        host.view.autoresizingMask = [.width, .height]
        content.addSubview(host.view)
        let controller = NSViewController()
        controller.view = content
        controller.addChild(host)

        popover.contentViewController = controller
        popover.contentSize = content.frame.size
        self.popover = popover
        content.layoutSubtreeIfNeeded()

        guard let view = window.contentView else { return }
        popover.show(relativeTo: anchor(in: view), of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
        content.window?.makeKey()

        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isEscape = event.keyCode == 53
            let handled = MainActor.assumeIsolated { isEscape && self?.handleEscape() == true }
            return handled ? nil : event
        }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(parentMoved), name: name, object: window)
        }
    }

    /// Esc works in every state and wherever focus is, unless a half-typed
    /// character (Japanese, Korean…) needs it first.
    private func handleEscape() -> Bool {
        // Not the event's own window: that can be the one behind the panel.
        guard let window = popover?.contentViewController?.view.window, window.isKeyWindow else { return false }
        if let input = window.firstResponder as? NSTextView, input.hasMarkedText() { return false }
        requestClose()
        return true
    }

    /// Where the + button is, in the window's own view. Not the button itself:
    /// SwiftUI replaces toolbar items whenever the library refreshes, and a
    /// popover closes when the view it hangs from goes away.
    private func anchor(in view: NSView) -> NSRect {
        if let button = parent?.toolbar?.items.first(where: { $0.label == "Install" })?.view, button.window === parent {
            return view.convert(button.convert(button.bounds, to: nil), from: nil)
        }
        // No + button to be found: use the corner it normally sits in.
        let area = view.convert(parent?.contentLayoutRect ?? .zero, from: nil)
        return NSRect(x: area.maxX - 32, y: view.isFlipped ? area.minY - 1 : area.maxY, width: 1, height: 1)
    }

    @objc private func parentMoved() {
        updateRoom()
        guard let popover, let view = parent?.contentView else { return }
        let anchor = anchor(in: view)
        if popover.positioningRect != anchor { popover.positioningRect = anchor }
        // The panel rides along with the window, even off the screen's edge.
        // Once the move settles, showing it again brings it back into view,
        // or back under the + button after that.
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(settle), object: nil)
        perform(#selector(settle), with: nil, afterDelay: 0.2, inModes: [.default])
    }

    @objc private func settle() {
        guard let popover, let parent, let view = parent.contentView, let screen = parent.screen,
              let frame = popover.contentViewController?.view.window?.frame else { return }
        let isOffScreen = frame.minX < screen.frame.minX || frame.maxX > screen.frame.maxX
        guard isOffScreen || isShifted else { return }
        isShifted = isOffScreen
        popover.show(relativeTo: anchor(in: view), of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
    }

    private func updateRoom() {
        guard let parent, let screen = parent.screen ?? NSScreen.main else { return }
        let toolbarBottom = parent.convertToScreen(parent.contentLayoutRect).maxY
        let height = InstallPanelSizing.maximumHeight(toolbarBottom: toolbarBottom, screenBottom: screen.visibleFrame.minY)
        if height != room.maximumHeight { room.maximumHeight = height }
    }

    func popoverDidClose(_ notification: Notification) {
        stopResizing()
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        NotificationCenter.default.removeObserver(self)
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        popover = nil
        onClosed()
    }

    // MARK: resizing

    /// The top edge is pinned to the + button, so only the bottom edge moves.
    private func resize(to height: CGFloat) {
        guard let popover, abs(height - targetHeight) > 0.5 else { return }
        let isFirst = targetHeight == 0
        targetHeight = height
        if isFirst || !popover.isShown || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            stopResizing()
            popover.contentSize = NSSize(width: Self.width, height: height)
            return
        }
        startHeight = popover.contentSize.height
        startTime = CACurrentMediaTime()
        guard displayLink == nil else { return }
        displayLink = popover.contentViewController?.view.displayLink(target: self, selector: #selector(step))
        displayLink?.add(to: .main, forMode: .common)
    }

    @objc private func step() {
        let progress = (CACurrentMediaTime() - startTime) / Self.resizeDuration
        let height = InstallPanelSizing.height(from: startHeight, to: targetHeight, progress: progress)
        popover?.contentSize = NSSize(width: Self.width, height: height)
        if progress >= 1 { stopResizing() }
    }

    private func stopResizing() {
        displayLink?.invalidate()
        displayLink = nil
    }
}

/// Accepts a link or command dropped anywhere on the open panel.
private final class InstallDropView: NSView {
    var onDrop: (String) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.URL, .string])
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let board = sender.draggingPasteboard
        let link = (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.absoluteString
        guard let dropped = link ?? board.string(forType: .string) else { return false }
        onDrop(dropped)
        return true
    }
}
