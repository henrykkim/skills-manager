import CoreGraphics
import Foundation

/// Sizing rules for the Install drop-down. It is as tall as its contents, but
/// never taller than the room under the toolbar: a popover that outgrows the
/// screen flips above its button, which would throw the heading across it.
public enum InstallPanelSizing {
    public static let defaultListHeight: CGFloat = 220
    /// About two rows: enough to see that the list scrolls.
    public static let minimumListHeight: CGFloat = 96
    /// Below this the panel can't show its field and buttons together.
    public static let minimumPanelHeight: CGFloat = 260

    /// `toolbarBottom` and `screenBottom` are in screen coordinates (y up).
    public static func maximumHeight(toolbarBottom: CGFloat, screenBottom: CGFloat, margin: CGFloat = 24) -> CGFloat {
        max(minimumPanelHeight, toolbarBottom - screenBottom - margin)
    }

    /// The list gives up height first, so the heading and buttons stay in view,
    /// and takes it back when there is room again.
    /// - Parameters:
    ///   - limit: the list's current height limit.
    ///   - listHeight: how tall the list is drawn now (0 when there is none).
    ///   - contentHeight: everything above the buttons, list included.
    ///   - room: the most height the content may take.
    public static func listLimit(limit: CGFloat, listHeight: CGFloat, contentHeight: CGFloat, room: CGFloat) -> CGFloat {
        let slack = room - contentHeight
        let base = slack < 0 && listHeight > 0 ? min(limit, listHeight) : limit
        return min(defaultListHeight, max(minimumListHeight, base + slack))
    }

    /// Height part-way through a resize: quick start, gentle stop, no overshoot.
    public static func height(from: CGFloat, to: CGFloat, progress: Double) -> CGFloat {
        let p = min(1, max(0, progress))
        return p >= 1 ? to : (from + (to - from) * CGFloat(1 - pow(1 - p, 3))).rounded()
    }
}
