import Foundation
import AppKit

// Flush stdout immediately so logs appear live in Terminal or ~/Library/Logs/mac2bt.log
setbuf(stdout, nil)

private let installedAppPath = "/Applications/Mac2BT.app"
private let fallbackAppPath  = "/Users/jamamacbook/Projects/mac2bt/build/Mac2BT.app"
private let appBundlePath    = FileManager.default.fileExists(atPath: installedAppPath) ? installedAppPath : fallbackAppPath
private let pidFilePath      = "/tmp/mac2bt.pid"
private let logFilePath      = NSHomeDirectory() + "/Library/Logs/mac2bt.log"

// Distributed notification names for Apple Shortcuts / CLI control
private let notifyOnName     = Notification.Name("com.local.mac2bt.on")
private let notifyOffName    = Notification.Name("com.local.mac2bt.off")
private let notifyToggleName = Notification.Name("com.local.mac2bt.toggle")
private let notifyStopName    = Notification.Name("com.local.mac2bt.stop")
private let notifyConnectName = Notification.Name("com.local.mac2bt.connect")

func isDaemonRunning() -> Bool {
    guard let raw = try? String(contentsOfFile: pidFilePath, encoding: .utf8),
          let pid = pid_t(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
          pid > 0 else {
        return false
    }
    return kill(pid, 0) == 0
}

func launchInBackground() -> Bool {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    task.arguments = ["-g", "-a", appBundlePath]
    do {
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus == 0
    } catch {
        print("[ERROR] Failed to launch Mac2BT in background: \(error)")
        return false
    }
}

func waitForDaemon(timeout: TimeInterval = 4.0) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if isDaemonRunning() { return true }
        Thread.sleep(forTimeInterval: 0.1)
    }
    return false
}

// Fast one-shot CLI control mode (used by Apple Shortcuts: --on / --off / --stop / --toggle)
if CommandLine.arguments.count > 1 {
    let arg = CommandLine.arguments[1].lowercased()
    let center = DistributedNotificationCenter.default()
    switch arg {
    case "--on", "on", "--start", "start":
        if !isDaemonRunning() {
            print("[INFO] Starting Mac2BT in background...")
            if !launchInBackground() || !waitForDaemon() {
                print("[ERROR] Mac2BT did not start. Check \(logFilePath)")
                exit(1)
            }
            // Give Bluetooth SDP + Accessibility tap a moment to finish initializing
            Thread.sleep(forTimeInterval: 0.6)
        }
        center.postNotificationName(notifyOnName, object: nil, userInfo: nil, deliverImmediately: true)
        print("[OK] Sent: Mobile Keyboard ON (running in background)")
        exit(0)
    case "--off", "off", "--pause", "pause":
        if isDaemonRunning() {
            center.postNotificationName(notifyOffName, object: nil, userInfo: nil, deliverImmediately: true)
            print("[OK] Sent: Mobile Keyboard OFF (staying ready in background)")
        } else {
            print("[INFO] Mac2BT is not running.")
        }
        exit(0)
    case "--stop", "stop", "--kill", "kill":
        if isDaemonRunning() {
            center.postNotificationName(notifyStopName, object: nil, userInfo: nil, deliverImmediately: true)
            let deadline = Date().addingTimeInterval(3.0)
            while isDaemonRunning() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
            print("[OK] Mac2BT stopped cleanly (0% CPU, 0 MB RAM)")
        } else {
            print("[INFO] Mac2BT is already stopped.")
        }
        exit(0)
    case "--toggle", "toggle":
        if !isDaemonRunning() {
            _ = launchInBackground()
            _ = waitForDaemon()
            Thread.sleep(forTimeInterval: 0.6)
        }
        center.postNotificationName(notifyToggleName, object: nil, userInfo: nil, deliverImmediately: true)
        print("[OK] Sent: Mobile Keyboard TOGGLE")
        exit(0)
    case "--connect", "connect":
        if isDaemonRunning() {
            center.postNotificationName(notifyConnectName, object: nil, userInfo: nil, deliverImmediately: true)
            print("[OK] Sent: Connect to paired S25 FE")
        } else {
            print("[INFO] Mac2BT is not running. Use '--on' first.")
        }
        exit(0)
    case "--status", "status":
        print(isDaemonRunning() ? "[OK] Mac2BT is running in background (log: \(logFilePath))" : "[INFO] Mac2BT is stopped")
        exit(0)
    case "--help", "-h":
        print("Usage: Mac2BT [--on | --off | --stop | --toggle | --status]")
        exit(0)
    default:
        break
    }
}

// Prevent duplicate background instances
if isDaemonRunning() {
    print("[INFO] Mac2BT is already running in background. Use '--stop' to quit it.")
    exit(0)
}

// When launched via `open -g -a Mac2BT.app` (no TTY), redirect logs to ~/Library/Logs/mac2bt.log
let isBackground = isatty(STDOUT_FILENO) == 0
if isBackground {
    let logDir = (logFilePath as NSString).deletingLastPathComponent
    try? FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true)
    freopen(logFilePath, "a", stdout)
    freopen(logFilePath, "a", stderr)
    setbuf(stdout, nil)
    print("\n--- Mac2BT background launch at \(Date()) ---")
}

// Write PID file so Apple Shortcuts know if Mac2BT is running
try? "\(getpid())\n".write(toFile: pidFilePath, atomically: true, encoding: .utf8)

print("=== Mac2BT: Classic Bluetooth HID (Hotkey + Edge-Push + Apple Shortcuts) ===")
print("[INFO] Developer Options on S25 FE: NOT required (stays OFF)")
if isBackground {
    print("[INFO] Running in background (PID \(getpid()), log: \(logFilePath))")
}

let server = BTServer()
let inputBridge = InputBridge(server: server)
var shouldExit = false

func shutdown() {
    guard !shouldExit else { return }
    shouldExit = true
    print("\n[INFO] Shutting down Mac2BT...")
    inputBridge.stop()
    server.stop()
    try? FileManager.default.removeItem(atPath: pidFilePath)
    exit(0)
}

signal(SIGINT) { _ in shutdown() }
signal(SIGTERM) { _ in shutdown() }

if !server.start() {
    try? FileManager.default.removeItem(atPath: pidFilePath)
    exit(1)
}

// Auto-start live hotkey & edge-push bridge so Ctrl+Opt+M / Esc work immediately
_ = inputBridge.start()

// Initialize Dock + Menu Bar + Control Window UI
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let menuBar = MenuBarController(server: server, inputBridge: inputBridge, onQuit: {
    shutdown()
})
app.delegate = menuBar
// Show window when opened normally from Dock/Finder/Applications; stay silent on `--on` background launch
if CommandLine.arguments.count == 1 && !isBackground {
    menuBar.showWindow()
} else if isBackground && ProcessInfo.processInfo.environment["MAC2BT_SILENT"] != "1" {
    menuBar.showWindow()
}
_ = menuBar

// Listen for Apple Shortcuts / CLI control notifications
let dnc = DistributedNotificationCenter.default()
dnc.addObserver(forName: notifyOnName, object: nil, queue: .main) { _ in
    if !inputBridge.isRunning {
        _ = inputBridge.start()
    }
    inputBridge.switchToPhone(reason: "Apple Shortcut: ON")
}
dnc.addObserver(forName: notifyOffName, object: nil, queue: .main) { _ in
    inputBridge.switchToMac(reason: "Apple Shortcut: OFF")
}
dnc.addObserver(forName: notifyConnectName, object: nil, queue: .main) { _ in
    server.connectToPairedPhone()
}
dnc.addObserver(forName: notifyStopName, object: nil, queue: .main) { _ in
    shutdown()
}
dnc.addObserver(forName: notifyToggleName, object: nil, queue: .main) { _ in
    if inputBridge.isControllingPhone {
        inputBridge.switchToMac(reason: "Apple Shortcut: TOGGLE")
    } else {
        if !inputBridge.isRunning {
            _ = inputBridge.start()
        }
        inputBridge.switchToPhone(reason: "Apple Shortcut: TOGGLE")
    }
}

print("")
print("[ACTION] On your Samsung S25 FE:")
print("  1. Open Settings -> Connections -> Bluetooth")
print("  2. Keep this MacBook discoverable (open System Settings -> Bluetooth)")
print("  3. Tap your MacBook name to pair / connect")
print("")
print("[INFO] Background IPC ready (--on / --off / --stop / --toggle / --status)")

if !isBackground {
    print("[COMMANDS] Type a letter + Enter:")
    print("  l = start LIVE control (ON: Ctrl+Opt+M | OFF: Ctrl+Opt+Esc | Edge-push)")
    print("  e = cycle edge-push side (RIGHT -> LEFT -> OFF)")
    print("  s = status   |   m = wiggle cursor   |   t = type 'hi'   |   q = quit")
    print("")

    DispatchQueue.global(qos: .userInitiated).async {
        while let line = readLine() {
            let cmd = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            DispatchQueue.main.async {
                switch cmd {
                case "l", "live":
                    _ = inputBridge.start()
                case "e", "edge":
                    inputBridge.cycleEdgeSide()
                case "c", "connect":
                    server.connectToPairedPhone()
                case "s":
                    server.printStatus()
                    print("[STATUS] Live Bridge      : \(inputBridge.isRunning ? "ON (\(inputBridge.isControllingPhone ? "S25 FE" : "MacBook"))" : "OFF")")
                    print("[STATUS] Edge-Push Side   : \(inputBridge.edgeSide.rawValue.uppercased())")
                case "m":
                    server.sendTestCursorMove()
                case "t":
                    server.sendTestText()
                case "q", "quit", "exit":
                    shutdown()
                case "":
                    break
                default:
                    print("[INFO] Unknown command '\(cmd)'. Use: l, e, s, m, t, q")
                }
            }
        }
    }
}

app.run()
