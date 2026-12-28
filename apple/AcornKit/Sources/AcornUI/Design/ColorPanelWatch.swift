#if os(macOS)
import AppKit
import SwiftUI

struct ColorPanelWatch: NSViewRepresentable {
    @Binding var isOpen: Bool

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.changed = { isOpen = $0 }
        return view
    }

    func updateNSView(_ view: Probe, context: Context) { view.changed = { isOpen = $0 } }

    static func close() {
        guard NSColorPanel.sharedColorPanelExists else { return }
        NSColorPanel.shared.close()
    }

    final class Probe: NSView {
        var changed: ((Bool) -> Void)?
        private var handedBack = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(panelBecameKey(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(panelCloses(_:)), name: NSWindow.willCloseNotification, object: nil)
        }

        @objc private func panelBecameKey(_ note: Notification) {
            guard let panel = note.object as? NSColorPanel, let window, window.isVisible else { return }
            changed?(true)
            guard !handedBack else { return }
            handedBack = true
            panel.becomesKeyOnlyIfNeeded = true
            Task { window.makeKey() }
        }

        @objc private func panelCloses(_ note: Notification) {
            guard note.object is NSColorPanel, let window else { return }
            changed?(false)
            handedBack = false
            if window.isVisible { window.makeKey() }
        }
    }
}
#endif
