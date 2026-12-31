import AppKit
import SwiftUI
import Foundation
import ApplicationServices

final class AppState: ObservableObject {
    @Published var btConnected = false
    @Published var phoneActive = false
    @Published var permissionOK = false
    @Published var edgeSide: EdgeSide = .right
    @Published var lastAction = "Ready"
}

struct ControlWindowView: View {
    @ObservedObject var state: AppState
    let logoImage: NSImage?
    let onTurnOn: () -> Void
    let onTurnOff: () -> Void
    let onCycleEdge: () -> Void
    let onConnect: () -> Void
    let onTestCursor: () -> Void
    let onTestText: () -> Void
    let onOpenPermissions: () -> Void
    let onOpenLog: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                if let img = logoImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 52, height: 52)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mac2BT")
                        .font(.system(size: 20, weight: .bold))
                    Text("MacBook → Samsung S25 FE")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                statusRow(
                    icon: "dot.radiowaves.left.and.right",
                    label: "Bluetooth",
                    value: state.btConnected ? "Connected" : "Waiting...",
                    color: state.btConnected ? .green : .orange
                )
                statusRow(
                    icon: state.phoneActive ? "keyboard.fill" : "laptopcomputer",
                    label: "Active Focus",
                    value: state.phoneActive ? "S25 FE" : "MacBook",
                    color: state.phoneActive ? .blue : .secondary
                )
                statusRow(
                    icon: state.permissionOK ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                    label: "Input Access",
                    value: state.permissionOK ? "Allowed" : "Needed",
                    color: state.permissionOK ? .green : .red
                )
            }
            .padding(10)
            .background(Color.secondary.opacity(0.08))
            .cornerRadius(10)

            if !state.permissionOK {
                Button(action: onOpenPermissions) {
                    Label("Open System Settings (Allow Mac2BT)", systemImage: "lock.open")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            }

            HStack(spacing: 8) {
                Button(action: onTurnOn) {
                    Label("Mobile ON", systemImage: "keyboard.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button(action: onTurnOff) {
                    Label("Mobile OFF", systemImage: "laptopcomputer")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            Text("Mac2BT:  ⌃⌥M = ON  •  ⌃⌥Esc = OFF  •  ⌃⌥ = Toggle")
                .font(.system(size: 10))
                .foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 3) {
                Text("Android & Media Shortcuts (while on S25 FE)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)
                Text("⌘H Home  •  ⌘[ / Esc Back  •  ⌘Tab Recents  •  ⌘S Screenshot")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Text("⌘N Notifs  •  ⌘L Lock  •  ⌘/ Help  •  ⌘⌃F Fullscreen")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Text("⌘Space Play/Pause  •  ⌘↑/↓ Vol  •  ⌘0 Mute  •  ⌥↑/↓ Bright")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Color.secondary.opacity(0.06))
            .cornerRadius(8)

            HStack(spacing: 8) {
                Button("Edge: \(state.edgeSide.rawValue.uppercased())", action: onCycleEdge)
                Spacer()
                Button("Connect", action: onConnect)
                Button("Test Cursor", action: onTestCursor)
                Button("Type 'hi'", action: onTestText)
            }
            .controlSize(.small)

            Divider()

            HStack {
                Button("Open Log", action: onOpenLog)
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                Spacer()
                Button("Quit Mac2BT", role: .destructive, action: onQuit)
                    .controlSize(.small)
            }
        }
        .padding(18)
        .frame(width: 400)
    }

    private func statusRow(icon: String, label: String, value: String, color: Color) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundColor(color)
                .frame(width: 18)
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(color)
        }
    }
}

final class MenuBarController: NSObject, NSApplicationDelegate {
    private let server: BTServer
    private let inputBridge: InputBridge
    private let onQuit: () -> Void
    private let state = AppState()

    private var statusItem: NSStatusItem?
    private var menuBarLogo: NSImage?
    private var appLogo: NSImage?
    private var controlWindow: NSWindow?
    private let menu = NSMenu()
    private var refreshTimer: Timer?

    private let btStatusItem = NSMenuItem(title: "Bluetooth: Starting...", action: nil, keyEquivalent: "")
    private let focusStatusItem = NSMenuItem(title: "Focus: MacBook", action: nil, keyEquivalent: "")
    private let permStatusItem = NSMenuItem(title: "Permission: Checking...", action: #selector(openPermissionSettings), keyEquivalent: "")

    private let showWindowItem = NSMenuItem(title: "Open Mac2BT Window", action: #selector(showWindow), keyEquivalent: "")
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
        loadLogos()
        setupMenuBar()
    }

    private func loadLogos() {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let full = NSImage(contentsOf: iconURL) {
            appLogo = full
            NSApplication.shared.applicationIconImage = full

            if let mini = full.copy() as? NSImage {
                mini.size = NSSize(width: 18, height: 18)
                mini.isTemplate = false
                menuBarLogo = mini
            }
        }
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        if let button = item.button {
            button.image = menuBarLogo ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Mac2BT")
            button.toolTip = "Mac2BT — MacBook Keyboard & Trackpad for S25 FE"
        }

        btStatusItem.isEnabled = false
        focusStatusItem.isEnabled = false

        [showWindowItem, permStatusItem, onItem, offItem, edgeItem, connectItem, testCursorItem, testTextItem, logItem, quitItem].forEach {
            $0.target = self
        }

        menu.addItem(btStatusItem)
        menu.addItem(focusStatusItem)
        menu.addItem(permStatusItem)
        menu.addItem(.separator())
        menu.addItem(showWindowItem)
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

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        onQuit()
    }

    @objc func showWindow() {
        if controlWindow == nil {
            let view = ControlWindowView(
                state: state,
                logoImage: appLogo,
                onTurnOn: { [weak self] in self?.turnOn() },
                onTurnOff: { [weak self] in self?.turnOff() },
                onCycleEdge: { [weak self] in self?.cycleEdge() },
                onConnect: { [weak self] in self?.connectPhone() },
                onTestCursor: { [weak self] in self?.testCursor() },
                onTestText: { [weak self] in self?.testText() },
                onOpenPermissions: { [weak self] in self?.openPermissionSettings() },
                onOpenLog: { [weak self] in self?.openLog() },
                onQuit: { [weak self] in self?.quitApp() }
            )
            let hosting = NSHostingView(rootView: view)
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 400, height: 420),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = "Mac2BT"
            win.contentView = hosting
            win.isReleasedWhenClosed = false
            win.center()
            controlWindow = win
        }

        controlWindow?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func refresh() {
        let btConnected = server.isConnected
        let phoneActive = inputBridge.isControllingPhone
        let trusted = AXIsProcessTrusted()

        // Automatically activate live hotkeys the instant permission is granted (no restart needed!)
        if trusted && !inputBridge.isRunning {
            _ = inputBridge.start()
        }

        state.btConnected = btConnected
        state.phoneActive = phoneActive
        state.permissionOK = trusted
        state.edgeSide = inputBridge.edgeSide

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
        inputBridge.switchToPhone(reason: "UI: ON")
        refresh()
    }

    @objc private func turnOff() {
        inputBridge.switchToMac(reason: "UI: OFF")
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
