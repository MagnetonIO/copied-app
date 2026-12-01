import AppKit
import Carbon
import SwiftUI
import XCTest
@testable import Copied

@MainActor
final class StatusBarPopoverTests: XCTestCase {
    func testOwnedButtonOpensAndClosesPopoverAndRefreshesEachPresentation() async throws {
        var builds = 0
        var visibility: [Bool] = []
        let controller = StatusBarPopoverController(
            content: { builds += 1; return AnyView(Text("Popup test").frame(width: 400, height: 540)) },
            onVisibilityChanged: { visibility.append($0) },
            onContextMenu: { _ in }
        )
        defer { controller.tearDown() }
        try await waitForStatusItem(controller)
        let button = try XCTUnwrap(controller.statusItem.button)
        XCTAssertTrue(button.target === controller)
        XCTAssertNotNil(button.action)

        controller.toggle()
        try await waitForPresentation(controller)
        XCTAssertTrue(controller.isShown)
        XCTAssertEqual(builds, 1)
        button.performClick(nil)
        XCTAssertFalse(controller.isShown)
        controller.close()
        XCTAssertFalse(controller.isShown, "Dismiss must not reopen an already closed popup")
        controller.toggle()
        try await waitForPresentation(controller)
        XCTAssertTrue(controller.isShown)
        XCTAssertEqual(builds, 2, "A reopened popup must not retain a stale data snapshot")
        controller.close()
        XCTAssertEqual(visibility, [true, false, true, false])
    }

    func testCarbonCallbackActuallyOpensThePopover() async throws {
        let manager = GlobalHotkeyManager.shared
        let oldCode = UserDefaults.standard.object(forKey: "hotkeyKeyCode")
        let oldModifiers = UserDefaults.standard.object(forKey: "hotkeyModifiers2")
        let controller = StatusBarPopoverController(
            content: { AnyView(Text("Shortcut popup").frame(width: 400, height: 540)) },
            onVisibilityChanged: { _ in }, onContextMenu: { _ in }
        )
        defer {
            manager.unregister()
            UserDefaults.standard.set(oldCode, forKey: "hotkeyKeyCode")
            UserDefaults.standard.set(oldModifiers, forKey: "hotkeyModifiers2")
            controller.tearDown()
        }
        manager.keyCode = 80
        try await waitForStatusItem(controller)
        manager.modifierMask = [.maskControl, .maskShift, .maskAlternate, .maskCommand]
        let opened = expectation(description: "Shortcut opens a visible popover")
        manager.register {
            controller.toggle()
            opened.fulfill()
        }
        XCTAssertTrue(manager.isRegistered)
        var event: EventRef?
        XCTAssertEqual(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event), noErr)
        let hotkeyEvent = try XCTUnwrap(event)
        defer { ReleaseEvent(hotkeyEvent) }
        var id = EventHotKeyID(signature: 0x434F5059, id: 1)
        XCTAssertEqual(SetEventParameter(hotkeyEvent, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id), noErr)
        XCTAssertEqual(SendEventToEventTarget(hotkeyEvent, GetApplicationEventTarget()), noErr)
        await fulfillment(of: [opened], timeout: 2)
        try await waitForPresentation(controller)
        XCTAssertTrue(controller.isShown)
    }

    private func waitForPresentation(_ controller: StatusBarPopoverController) async throws {
        for _ in 0..<100 {
            if controller.isShown { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        let button = controller.statusItem.button
        XCTFail("The popup did not become visible; active=\(NSApp.isActive), itemVisible=\(controller.statusItem.isVisible), button=\(String(describing: button?.frame)), window=\(String(describing: button?.window?.frame)), windowVisible=\(String(describing: button?.window?.isVisible))")
    }

    private func waitForStatusItem(_ controller: StatusBarPopoverController) async throws {
        for _ in 0..<100 {
            if let button = controller.statusItem.button,
               button.window?.isVisible == true, !button.visibleRect.isEmpty { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The status item did not acquire its AppKit window")
    }
}
