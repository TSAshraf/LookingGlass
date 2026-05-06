import AppKit
import SwiftUI

final class FloatingMirrorController: NSObject {
    private weak var cameraManager: CameraManager?
    private var window: NSWindow?
    var onClose: (() -> Void)?

    init(cameraManager: CameraManager) {
        self.cameraManager = cameraManager
    }

    var isVisible: Bool { window?.isVisible ?? false }

    /// Show the floating mirror. If `contentFrame` is provided, it is used as the
    /// initial content rect (drag-to-detach passes the popover's size + cursor
    /// position). Otherwise the window is centered.
    func show(at contentFrame: NSRect? = nil) {
        if let window {
            if let contentFrame {
                window.setFrame(window.frameRect(forContentRect: contentFrame), display: true)
            }
            window.makeKeyAndOrderFront(nil)
            cameraManager?.start()
            return
        }
        guard let cameraManager else { return }

        let initial = contentFrame ?? NSRect(x: 0, y: 0, width: 320, height: 280)
        let win = NSWindow(
            contentRect: initial,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "LookingGlass"
        win.level = .floating
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.backgroundColor = .black
        win.minSize = NSSize(width: 240, height: 200)
        win.contentViewController = NSHostingController(
            rootView: MirrorView(cameraManager: cameraManager)
        )
        if contentFrame == nil { win.center() }
        win.delegate = self
        win.makeKeyAndOrderFront(nil)
        window = win

        cameraManager.start()
    }

    func close() {
        window?.close()
    }
}

extension FloatingMirrorController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        window = nil
        onClose?()
    }
}
