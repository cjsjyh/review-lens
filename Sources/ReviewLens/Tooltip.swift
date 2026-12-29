import SwiftUI
import AppKit

extension View {
    /// Hover tooltip. SwiftUI `.help()` tooltips did not show up in this window (hidden title bar,
    /// custom tab strip), so the text is also set as `NSView.toolTip` on a transparent AppKit view
    /// laid over the control. `.help()` stays for VoiceOver.
    func tooltip(_ text: String) -> some View {
        help(text)
            .overlay(TooltipArea(text: text))
    }
}

private struct TooltipArea: NSViewRepresentable {
    let text: String

    /// Never takes clicks or hover: only carries the tooltip.
    final class View: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> View {
        let v = View()
        v.toolTip = text
        return v
    }

    func updateNSView(_ v: View, context: Context) {
        if v.toolTip != text { v.toolTip = text }
    }
}
