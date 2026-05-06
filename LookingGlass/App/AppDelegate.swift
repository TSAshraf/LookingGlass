import AppKit
import Photos
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum Defaults {
        static let globalHotKey = "globalHotKeyEnabled"
    }

    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var cameraManager: CameraManager!
    private var floatingController: FloatingMirrorController!
    private var outsideClickMonitor: Any?

    private var hoverPopover: NSPopover?
    private var statusItemHoverTracker: HoverTracker?
    private var hoverDismissWorkItem: DispatchWorkItem?
    private var hoverShownAt: Date?

    /// Minimum time the hover preview stays visible after appearing. The status
    /// bar icon is small, so small mouse movements cause rapid enter/exit
    /// transitions; this floor prevents the preview from flickering open/closed.
    private static let minHoverShowDuration: TimeInterval = 1.5

    /// Lightweight retainer for `NSTrackingArea`. AppKit holds the tracking area's
    /// owner weakly, so we keep a strong reference here. Selector names matter:
    /// `NSTrackingArea` invokes `mouseEntered:` / `mouseExited:`, so the Swift
    /// signatures must drop the `with` label to produce those exact selectors.
    private final class HoverTracker: NSObject {
        let onEnter: () -> Void
        let onExit: () -> Void
        init(onEnter: @escaping () -> Void, onExit: @escaping () -> Void) {
            self.onEnter = onEnter
            self.onExit = onExit
        }
        @objc func mouseEntered(_ event: NSEvent) { onEnter() }
        @objc func mouseExited(_ event: NSEvent) { onExit() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            Defaults.globalHotKey: true
        ])

        cameraManager = CameraManager()
        floatingController = FloatingMirrorController(cameraManager: cameraManager)
        floatingController.onClose = { [weak self] in
            guard let self else { return }
            if !self.popover.isShown { self.cameraManager.stop() }
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = AppDelegate.makeMirrorIcon()
            button.target = self
            button.action = #selector(statusBarClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])

            let tracker = HoverTracker(
                onEnter: { [weak self] in self?.statusBarHoverEntered() },
                onExit: { [weak self] in self?.statusBarHoverExited() }
            )
            statusItemHoverTracker = tracker
            button.addTrackingArea(NSTrackingArea(
                rect: button.bounds,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: tracker,
                userInfo: nil
            ))
        }

        popover = NSPopover()
        popover.contentSize = NSSize(width: 360, height: 320)
        // `.applicationDefined` puts dismissal entirely under our control. The
        // outside-click monitor closes the popover on real outside clicks; this
        // avoids `.transient` randomly closing on focus quirks that LSUIElement
        // apps trigger.
        popover.behavior = .applicationDefined
        popover.contentViewController = NSHostingController(
            rootView: MirrorView(cameraManager: cameraManager)
        )
        popover.delegate = self

        if UserDefaults.standard.bool(forKey: Defaults.globalHotKey) {
            registerHotKey()
        }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { _ in }
        UpdateChecker.shared.checkOnLaunchIfDue()
    }

    // MARK: - Status item click handling

    @objc private func statusBarClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePopover(from: sender)
        }
    }

    private func togglePopover(from anchor: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover(from: anchor)
        }
    }

    @objc private func toggleFromHotkey() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            showPopover(from: button)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func showPopover(from anchor: NSStatusBarButton) {
        dismissHoverPopover()
        popover.contentViewController = NSHostingController(
            rootView: MirrorView(cameraManager: cameraManager) { [weak self] in
                self?.detachToFloatingWindow()
            }
        )
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        cameraManager.start()
        startOutsideClickMonitor()
    }

    /// Tear off the popover into a floating window. Show the floating window
    /// first so `floatingController.isVisible` is true by the time
    /// `popoverDidClose` runs — that prevents the camera from being stopped.
    private func detachToFloatingWindow() {
        let mouseLoc = NSEvent.mouseLocation
        let size = popover.contentSize
        let origin = NSPoint(
            x: mouseLoc.x - size.width / 2,
            y: mouseLoc.y - size.height + 40
        )
        floatingController.show(at: NSRect(origin: origin, size: size))
        popover.close()
    }

    // MARK: - Hover preview

    private func statusBarHoverEntered() {
        cancelHoverDismiss()
        if popover.isShown { return }
        if hoverPopover?.isShown == true { return }
        showHoverPopover()
    }

    private func statusBarHoverExited() {
        scheduleHoverDismiss()
    }

    private func showHoverPopover() {
        let pop = NSPopover()
        pop.contentSize = NSSize(width: 220, height: 160)
        pop.behavior = .applicationDefined
        pop.animates = true
        pop.contentViewController = NSHostingController(
            rootView: HoverPreviewView(cameraManager: cameraManager) { [weak self] hovering in
                if hovering {
                    self?.cancelHoverDismiss()
                } else {
                    self?.scheduleHoverDismiss()
                }
            }
        )
        if let button = statusItem.button {
            pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        cameraManager.start()
        hoverPopover = pop
        hoverShownAt = Date()
    }

    private func dismissHoverPopover() {
        cancelHoverDismiss()
        hoverPopover?.performClose(nil)
        hoverPopover = nil
        hoverShownAt = nil
        if !popover.isShown && !floatingController.isVisible {
            cameraManager.stop()
        }
    }

    private func scheduleHoverDismiss() {
        hoverDismissWorkItem?.cancel()
        let baseDelay: TimeInterval = 0.25
        var delay = baseDelay
        if let shownAt = hoverShownAt {
            let remaining = AppDelegate.minHoverShowDuration - Date().timeIntervalSince(shownAt)
            if remaining > baseDelay { delay = remaining }
        }
        let work = DispatchWorkItem { [weak self] in
            self?.dismissHoverPopover()
        }
        hoverDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelHoverDismiss() {
        hoverDismissWorkItem?.cancel()
        hoverDismissWorkItem = nil
    }

    private func startOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            self?.popover.performClose(nil)
        }
    }

    private func stopOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    private func registerHotKey() {
        HotKeyManager.shared.register { [weak self] in
            self?.toggleFromHotkey()
        }
    }

    // MARK: - Right-click context menu

    private func showContextMenu() {
        dismissHoverPopover()
        let menu = NSMenu()

        let mirrorItem = NSMenuItem(title: "Mirror Image",
                                    action: #selector(toggleMirrorImage),
                                    keyEquivalent: "")
        mirrorItem.target = self
        mirrorItem.state = cameraManager.isMirrored ? .on : .off
        menu.addItem(mirrorItem)

        menu.addItem(.separator())

        for (label, seconds) in [("No Timer", 0), ("3-Second Timer", 3), ("10-Second Timer", 10)] {
            let item = NSMenuItem(title: label,
                                  action: #selector(setTimer(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.tag = seconds
            item.state = (cameraManager.selfTimerSeconds == seconds) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let cameras = cameraManager.availableCameras
        if cameras.isEmpty {
            let none = NSMenuItem(title: "No cameras detected",
                                  action: nil,
                                  keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        } else {
            let activeID = cameraManager.activeCamera?.uniqueID
            for camera in cameras {
                let item = NSMenuItem(title: camera.localizedName,
                                      action: #selector(selectCamera(_:)),
                                      keyEquivalent: "")
                item.target = self
                item.representedObject = camera.uniqueID
                item.state = (camera.uniqueID == activeID) ? .on : .off
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let floatingItem = NSMenuItem(title: "Floating Mirror",
                                      action: #selector(toggleFloatingMirror),
                                      keyEquivalent: "")
        floatingItem.target = self
        floatingItem.state = floatingController.isVisible ? .on : .off
        menu.addItem(floatingItem)

        menu.addItem(.separator())

        let hotKeyItem = NSMenuItem(title: "Global Hotkey (⌥⌘M)",
                                    action: #selector(toggleHotKey),
                                    keyEquivalent: "")
        hotKeyItem.target = self
        hotKeyItem.state = HotKeyManager.shared.isRegistered ? .on : .off
        menu.addItem(hotKeyItem)

        if #available(macOS 13.0, *) {
            let loginItem = NSMenuItem(title: "Launch at Login",
                                       action: #selector(toggleLaunchAtLogin),
                                       keyEquivalent: "")
            loginItem.target = self
            loginItem.state = LaunchAtLogin.isEnabled ? .on : .off
            menu.addItem(loginItem)
        }

        menu.addItem(.separator())

        let updates = NSMenuItem(title: "Check for Updates…",
                                 action: #selector(checkForUpdates),
                                 keyEquivalent: "")
        updates.target = self
        menu.addItem(updates)

        let about = NSMenuItem(title: "About LookingGlass",
                               action: #selector(showAbout),
                               keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        menu.addItem(NSMenuItem(title: "Quit LookingGlass",
                                action: #selector(NSApplication.terminate(_:)),
                                keyEquivalent: "q"))

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: - Menu actions

    @objc private func toggleMirrorImage() {
        cameraManager.isMirrored.toggle()
    }

    @objc private func setTimer(_ sender: NSMenuItem) {
        cameraManager.selfTimerSeconds = sender.tag
    }

    @objc private func selectCamera(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let camera = cameraManager.availableCameras.first(where: { $0.uniqueID == id })
        else { return }
        cameraManager.selectCamera(camera)
    }

    @objc private func toggleFloatingMirror() {
        if floatingController.isVisible {
            floatingController.close()
        } else {
            floatingController.show()
        }
    }

    @objc private func toggleHotKey() {
        let d = UserDefaults.standard
        let nowEnabled = !d.bool(forKey: Defaults.globalHotKey)
        d.set(nowEnabled, forKey: Defaults.globalHotKey)
        if nowEnabled {
            registerHotKey()
        } else {
            HotKeyManager.shared.unregister()
        }
    }

    @objc private func toggleLaunchAtLogin() {
        if #available(macOS 13.0, *) {
            LaunchAtLogin.toggle()
        }
    }

    @objc private func checkForUpdates() {
        UpdateChecker.shared.checkAndPresentResult()
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    // MARK: - Custom hand-mirror icon

    private static func makeMirrorIcon() -> NSImage {
        let dim: CGFloat = 18
        let image = NSImage(size: NSSize(width: dim, height: dim), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Reflective surface (oval) — top portion of the icon
            ctx.strokeEllipse(in: CGRect(x: 3, y: 6, width: 12, height: 10))

            // Handle — short stub below the oval
            ctx.move(to: CGPoint(x: 9, y: 6))
            ctx.addLine(to: CGPoint(x: 9, y: 1.5))
            ctx.strokePath()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "LookingGlass"
        return image
    }
}

extension AppDelegate: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        stopOutsideClickMonitor()
        if !floatingController.isVisible {
            cameraManager.stop()
        }
    }
}
