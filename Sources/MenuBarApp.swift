import AppKit
import Foundation
import ApplicationServices

final class MenuBarController: NSObject {
    private let server: BTServer
    private let inputBridge: InputBridge
    private let onQuit: () -> Void

    private var statusItem: NSStatusItem?
    private var menuBarLogo: NSImage?
    private let menu = NSMenu()
    private var refreshTimer: Timer?

    private let btStatusItem = NSMenuItem(title: "Bluetooth: Starting...", action: nil, keyEquivalent: "")
    private let focusStatusItem = NSMenuItem(title: "Focus: MacBook", action: nil, keyEquivalent: "")
    private let permStatusItem = NSMenuItem(title: "Permission: Checking...", action: #selector(openPermissionSettings), keyEquivalent: "")

    private let onItem = NSMenuItem(title: "Mobile Keyboard ON  (⌃⌥M)", action: #selector(turnOn), keyEquivalent: "")
    private let offItem = NSMenuItem(title: "Mobile Keyboard OFF (⌃⌥Esc)", action: #selector(turnOff), keyEquivalent: "")
    private let edgeItem = NSMenuItem(title: "Edge-Push: RIGHT", action: #selector(cycleEdge), keyEquivalent: "")

    private let connectItem = NSMenuItem(title: "Connect to S25 FE", action: #selector(connectPhone), keyEquivalent: "")
    private let testCursorItem = NSMenuItem(title: "Test: Wiggle Phone Cursor", action: #selector(testCursor), keyEquivalent: "")
    private let testTextItem = NSMenuItem(title: "Test: Type 'hi'", action: #selector(testText), keyEquivalent: "")
    private let logItem = NSMenuItem(title: "Open Log File", action: #selector(openLog), keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "Quit Mac2BT", action: #selector(quitApp), keyEquivalent: "q")

    init(server: BTServer, inputBridge: InputBridge, onQuit: @escaping () -> Void) {
        self.server = server
        self.inputBridge = inputBridge
        self.onQuit = onQuit
        super.init()
        setupMenuBar()
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let img = NSImage(contentsOf: iconURL) {
            img.size = NSSize(width: 18, height: 18)
            img.isTemplate = false
            menuBarLogo = img
        }

        if let button = item.button {
            button.image = menuBarLogo ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Mac2BT")
            button.toolTip = "Mac2BT — MacBook Keyboard & Trackpad for S25 FE"
        }

        btStatusItem.isEnabled = false
        focusStatusItem.isEnabled = false

        [permStatusItem, onItem, offItem, edgeItem, connectItem, testCursorItem, testTextItem, logItem, quitItem].forEach {
            $0.target = self
        }

        menu.addItem(btStatusItem)
        menu.addItem(focusStatusItem)
        menu.addItem(permStatusItem)
        menu.addItem(.separator())
        menu.addItem(onItem)
        menu.addItem(offItem)
        menu.addItem(edgeItem)
        menu.addItem(.separator())
        menu.addItem(connectItem)
        menu.addItem(testCursorItem)
        menu.addItem(testTextItem)
        menu.addItem(.separator())
        menu.addItem(logItem)
        menu.addItem(quitItem)

        item.menu = menu

        refresh()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func refresh() {
        let btConnected = server.isConnected
        let phoneActive = inputBridge.isControllingPhone
        let trusted = AXIsProcessTrusted()

        if let button = statusItem?.button {
            if let logo = menuBarLogo {
                button.image = logo
            } else {
                let symbol = phoneActive ? "keyboard.fill" : (btConnected ? "keyboard.badge.ellipsis" : "keyboard")
                button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Mac2BT")
            }
            button.alphaValue = phoneActive ? 1.0 : (btConnected ? 0.92 : 0.72)
        }

        btStatusItem.title = btConnected
            ? "Bluetooth: Connected (HID ready)"
            : "Bluetooth: Waiting for S25 FE..."
        focusStatusItem.title = phoneActive
            ? "Focus: S25 FE (ACTIVE)"
            : "Focus: MacBook"

        if trusted {
            permStatusItem.title = "Permission: OK"
            permStatusItem.isEnabled = false
        } else {
            permStatusItem.title = "Grant Input Permission (Open Settings)..."
            permStatusItem.isEnabled = true
        }

        edgeItem.title = "Edge-Push: \(inputBridge.edgeSide.rawValue.uppercased()) (click to cycle)"
        onItem.state = phoneActive ? .on : .off
        offItem.state = phoneActive ? .off : .on
    }

    @objc private func turnOn() {
        if !inputBridge.isRunning {
            _ = inputBridge.start()
        }
        inputBridge.switchToPhone(reason: "Menu Bar: ON")
        refresh()
    }

    @objc private func turnOff() {
        inputBridge.switchToMac(reason: "Menu Bar: OFF")
        refresh()
    }

    @objc private func cycleEdge() {
        inputBridge.cycleEdgeSide()
        refresh()
    }

    @objc private func connectPhone() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.server.connectToPairedPhone()
            DispatchQueue.main.async {
                self?.refresh()
            }
        }
    }

    @objc private func testCursor() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.server.sendTestCursorMove()
        }
    }

    @objc private func testText() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.server.sendTestText()
        }
    }

    @objc private func openPermissionSettings() {
        // Open macOS Privacy & Security pane directly (user toggles System & App Protection Override)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openLog() {
        let logPath = NSHomeDirectory() + "/Library/Logs/mac2bt.log"
        NSWorkspace.shared.open(URL(fileURLWithPath: logPath))
    }

    @objc private func quitApp() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        onQuit()
    }
}
