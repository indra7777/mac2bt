import Foundation

// Flush stdout immediately so logs appear live in Terminal
setbuf(stdout, nil)

// Distributed notification names for Apple Shortcuts / CLI control
private let notifyOnName     = Notification.Name("com.local.mac2bt.on")
private let notifyOffName    = Notification.Name("com.local.mac2bt.off")
private let notifyToggleName = Notification.Name("com.local.mac2bt.toggle")

// Fast one-shot CLI control mode (used by Apple Shortcuts: --on / --off / --toggle)
if CommandLine.arguments.count > 1 {
    let arg = CommandLine.arguments[1].lowercased()
    let center = DistributedNotificationCenter.default()
    switch arg {
    case "--on", "on":
        center.postNotificationName(notifyOnName, object: nil, userInfo: nil, deliverImmediately: true)
        print("[OK] Sent: Mobile Keyboard ON")
        exit(0)
    case "--off", "off":
        center.postNotificationName(notifyOffName, object: nil, userInfo: nil, deliverImmediately: true)
        print("[OK] Sent: Mobile Keyboard OFF")
        exit(0)
    case "--toggle", "toggle":
        center.postNotificationName(notifyToggleName, object: nil, userInfo: nil, deliverImmediately: true)
        print("[OK] Sent: Mobile Keyboard TOGGLE")
        exit(0)
    case "--help", "-h":
        print("Usage: Mac2BT [--on | --off | --toggle]")
        exit(0)
    default:
        break
    }
}

print("=== Mac2BT: Classic Bluetooth HID (Hotkey + Edge-Push + Apple Shortcuts) ===")
print("[INFO] Developer Options on S25 FE: NOT required (stays OFF)")

let server = BTServer()
let inputBridge = InputBridge(server: server)
var shouldExit = false

func shutdown() {
    guard !shouldExit else { return }
    shouldExit = true
    print("\n[INFO] Shutting down Mac2BT...")
    inputBridge.stop()
    server.stop()
    exit(0)
}

signal(SIGINT) { _ in
    shutdown()
}
signal(SIGTERM) { _ in
    shutdown()
}

if !server.start() {
    exit(1)
}

// Auto-start live hotkey & edge-push bridge so Ctrl+Opt+M / Esc work immediately
_ = inputBridge.start()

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
print("[INFO] Apple Shortcuts IPC ready (--on / --off / --toggle)")
print("[COMMANDS] Type a letter + Enter:")
print("  l = start LIVE control (ON: Ctrl+Opt+M | OFF: Ctrl+Opt+Esc | Edge-push)")
print("  e = cycle edge-push side (RIGHT -> LEFT -> OFF)")
print("  s = status   |   m = wiggle cursor   |   t = type 'hi'   |   q = quit")
print("")

// Read interactive commands on a background thread so RunLoop keeps servicing BT & input events
DispatchQueue.global(qos: .userInitiated).async {
    while let line = readLine() {
        let cmd = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        DispatchQueue.main.async {
            switch cmd {
            case "l", "live":
                _ = inputBridge.start()
            case "e", "edge":
                inputBridge.cycleEdgeSide()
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

RunLoop.main.run()
