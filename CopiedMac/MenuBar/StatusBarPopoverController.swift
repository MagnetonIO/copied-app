import AppKit
import SwiftUI

/// Own the presentation target instead of discovering SwiftUI's private status windows.
@MainActor
final class StatusBarPopoverController: NSObject, NSPopoverDelegate {
    static let closeNotification = Notification.Name("com.magneton.copied.closeMenuBarPopover")

    let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let content: () -> AnyView
    private let onVisibilityChanged: (Bool) -> Void
    private let onContextMenu: (NSStatusBarButton) -> Void
    var isShown: Bool { popover.isShown }

    init(content: @escaping () -> AnyView,
         onVisibilityChanged: @escaping (Bool) -> Void,
         onContextMenu: @escaping (NSStatusBarButton) -> Void) {
        self.content = content
        self.onVisibilityChanged = onVisibilityChanged
        self.onContextMenu = onContextMenu
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        popover.behavior = .transient
        popover.animates = false
        popover.contentSize = NSSize(width: 400, height: 540)
        popover.delegate = self
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "Copied")
            button.toolTip = "Copied"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            close()
            onContextMenu(sender)
        } else {
            toggle()
        }
    }

    func toggle() {
        if popover.isShown { close(); return }
        guard let button = statusItem.button else { return }
        // Rebuild on each presentation so hidden hosting controllers cannot retain
        // a stale SwiftData query generation. App-lifetime sync remains independent.
        let host = NSHostingController(rootView: content().frame(width: 400, height: 540))
        host.view.frame = NSRect(x: 0, y: 0, width: 400, height: 540)
        popover.contentViewController = host
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func close() {
        if popover.isShown { popover.performClose(nil) }
    }

    func popoverDidShow(_ notification: Notification) {
        statusItem.button?.highlight(true)
        onVisibilityChanged(true)
    }

    func popoverDidClose(_ notification: Notification) {
        statusItem.button?.highlight(false)
        onVisibilityChanged(false)
        popover.contentViewController = nil
    }

    func tearDown() {
        close()
        NSStatusBar.system.removeStatusItem(statusItem)
    }
}
