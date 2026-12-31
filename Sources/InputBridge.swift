import Foundation
import CoreGraphics
import ApplicationServices
import AppKit

enum EdgeSide: String {
    case right
    case left
    case off

    func next() -> EdgeSide {
        switch self {
        case .right: return .left
        case .left:  return .off
        case .off:   return .right
        }
    }
}

final class InputBridge {
    private let server: BTServer
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private(set) var isRunning = false
    private(set) var isControllingPhone = false
    private(set) var edgeSide: EdgeSide = .right
    private var pendingSwitchAfterConnect = false

    var cursorSpeed: Double {
        get {
            let v = UserDefaults.standard.double(forKey: "mac2bt.cursorSpeed")
            return v > 0 ? v : 1.0
        }
        set { UserDefaults.standard.set(newValue, forKey: "mac2bt.cursorSpeed") }
    }

    var naturalScroll: Bool {
        get {
            if UserDefaults.standard.object(forKey: "mac2bt.naturalScroll") == nil { return true }
            return UserDefaults.standard.bool(forKey: "mac2bt.naturalScroll")
        }
        set { UserDefaults.standard.set(newValue, forKey: "mac2bt.naturalScroll") }
    }

    var onFocusChanged: ((Bool) -> Void)?

    // Hotkey chord detection: press & release Control + Option alone to toggle
    private var toggleChordArmed = false
    private var toggleChordInterrupted = false

    // Edge-push tracking
    private var edgePushStreak = 0
    private var virtualX: Double = 0
    private var returnEdgeOvershoot: Double = 0
    private var frozenMacPoint: CGPoint = .zero

    // Active HID state so we can cleanly release everything on switch/exit
    private var pressedHIDKeys = Set<UInt8>()
    private var activeButtons: UInt8 = 0

    // Sensitivity / virtual phone width (dead-reckoning return threshold)
    private let enterStreakThreshold = 4
    private let assumedPhoneWidth: Double = 900
    private let returnOvershootThreshold: Double = 140

    init(server: BTServer) {
        self.server = server
        // Safety: auto-release cursor back to MacBook on sleep or screen lock
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.switchToMac(reason: "Mac sleeping")
        }
        wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.switchToMac(reason: "Screen locked/asleep")
        }

        server.onHIDConnected = { [weak self] in
            guard let self = self else { return }
            if self.pendingSwitchAfterConnect {
                self.pendingSwitchAfterConnect = false
                self.switchToPhone(reason: "auto-reconnected")
            } else {
                FocusHUD.shared.showStatus("Connected to \(self.server.connectedDeviceName)", icon: "checkmark.circle.fill", tint: .green)
            }
        }
        server.onHIDDisconnected = { [weak self] in
            if self?.isControllingPhone == true {
                self?.switchToMac(reason: "Bluetooth disconnected")
            } else if let name = self?.server.connectedDeviceName {
                FocusHUD.shared.showStatus("\(name) Disconnected", icon: "wifi.slash", tint: .secondary)
            }
        }
    }

    func cycleEdgeSide() {
        edgeSide = edgeSide.next()
        FocusHUD.shared.showStatus("Edge-Push: \(edgeSide.rawValue.uppercased())", icon: "arrow.left.and.right.circle", tint: .blue)
        print("[INFO] Edge-push side set to: \(edgeSide.rawValue.uppercased())")
    }

    func start() -> Bool {
        if isRunning {
            print("[INFO] Live input bridge is already running.")
            return true
        }

        // Request modern CoreGraphics event access + check trust status
        let hasListen = CGPreflightListenEventAccess()
        let hasPost   = CGPreflightPostEventAccess()
        let options   = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let hasAX     = AXIsProcessTrustedWithOptions(options)

        if !hasAX {
            _ = CGRequestListenEventAccess()
            _ = CGRequestPostEventAccess()
            print("[WARNING] Input permission required for live keyboard & trackpad capture (listen=\(hasListen), post=\(hasPost), ax=\(hasAX)).")
            print("[ACTION] System Settings -> Privacy & Security -> System & App Protection Override -> enable Mac2BT.")
            return false
        }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << 14) | // NX_SYSDEFINED (MacBook top-row Media & Brightness keys)
            (1 << CGEventType.mouseMoved.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.rightMouseUp.rawValue) |
            (1 << CGEventType.rightMouseDragged.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.otherMouseUp.rawValue) |
            (1 << CGEventType.otherMouseDragged.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, refcon -> Unmanaged<CGEvent>? in
            guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
            let bridge = Unmanaged<InputBridge>.fromOpaque(refcon).takeUnretainedValue()
            return bridge.handleEvent(type: type, event: event)
        }
        // Try .cghidEventTap first so MacBook top-row Media/Volume keys are captured before macOS handles them;
        // fall back to .cgSessionEventTap if needed.
        let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        ) ?? CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        )
        guard let tap = tap else {
            print("[ERROR] Failed to create CGEventTap. Verify System & App Protection Override.")
            return false
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true

        print("[OK] Live input bridge ACTIVE.")
        print("[INFO] Mobile ON : Control + Option + M")
        print("[INFO] Mobile OFF: Control + Option + Esc")
        print("[INFO] Toggle    : Tap Control + Option together")
        print("[INFO] Edge-push : \(edgeSide.rawValue.uppercased()) edge (type 'e' to cycle right/left/off)")
        return true
    }

    func stop() {
        switchToMac(reason: "bridge stopped")
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        isRunning = false
    }

    // MARK: - Mode Switching

    private var lastAutoReconnectAttempt: Date = .distantPast

    func switchToPhone(reason: String) {
        guard !isControllingPhone else { return }
        guard server.isConnected else {
            let now = Date()
            if now.timeIntervalSince(lastAutoReconnectAttempt) < 8.0 {
                return
            }
            lastAutoReconnectAttempt = now
            pendingSwitchAfterConnect = true
            FocusHUD.shared.showStatus("↻ Connecting \(server.selectedDeviceName)...")
            print("[INFO] Not connected — auto-reconnecting to \(server.selectedDeviceName)...")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.server.connectToPairedPhone()
            }
            return
        }
        pendingSwitchAfterConnect = false

        frozenMacPoint = NSEvent.mouseLocation
        if let screen = NSScreen.main {
            // Convert AppKit bottom-left Y to CoreGraphics top-left Y
            frozenMacPoint.y = screen.frame.maxY - frozenMacPoint.y
        }

        isControllingPhone = true
        edgePushStreak = 0
        returnEdgeOvershoot = 0
        virtualX = (edgeSide == .left) ? assumedPhoneWidth : 0
        CGDisplayHideCursor(CGMainDisplayID())
        onFocusChanged?(true)
        FocusHUD.shared.show(toPhone: true, deviceName: server.connectedDeviceName)
        print("[FOCUS] -> S25 FE (\(reason)) | Press Control+Option to return to Mac")
    }

    func switchToMac(reason: String) {
        guard isControllingPhone else { return }
        isControllingPhone = false
        edgePushStreak = 0
        returnEdgeOvershoot = 0

        // Always release any held keys & mouse buttons on the phone
        if !pressedHIDKeys.isEmpty {
            pressedHIDKeys.removeAll()
            server.sendKeyboardReport(modifier: 0, keys: [])
        }
        if activeButtons != 0 {
            activeButtons = 0
            server.sendMouseReport(buttons: 0, dx: 0, dy: 0, wheel: 0)
        }

        CGWarpMouseCursorPosition(frozenMacPoint)
        CGDisplayShowCursor(CGMainDisplayID())
        onFocusChanged?(false)
        FocusHUD.shared.show(toPhone: false, deviceName: server.connectedDeviceName)
        print("[FOCUS] <- MacBook (\(reason))")
    }

    // MARK: - Event Tap Handler

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if isControllingPhone {
                switchToMac(reason: "event tap reset")
            }
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        // Auto-release if phone disconnects while we are focused on it
        if isControllingPhone && !server.isConnected {
            switchToMac(reason: "Bluetooth disconnected")
            return Unmanaged.passUnretained(event)
        }

        // 1. Hotkey check: tap Control + Option alone to toggle focus
        if type == .flagsChanged {
            let flags = event.flags
            let bothDown = flags.contains(.maskControl) && flags.contains(.maskAlternate)
            let otherMods = flags.contains(.maskShift) || flags.contains(.maskCommand)

            if bothDown && !otherMods {
                toggleChordArmed = true
                toggleChordInterrupted = false
            } else if toggleChordArmed && (!flags.contains(.maskControl) && !flags.contains(.maskAlternate)) {
                let shouldToggle = !toggleChordInterrupted
                toggleChordArmed = false
                toggleChordInterrupted = false
                if shouldToggle {
                    if isControllingPhone {
                        switchToMac(reason: "hotkey")
                    } else {
                        switchToPhone(reason: "hotkey")
                    }
                    return nil
                }
            }
        } else if toggleChordArmed {
            // Another key/mouse event occurred while Ctrl+Option held — don't treat as toggle
            toggleChordInterrupted = true
        }

        // 1b. Dedicated ON / OFF shortcuts (work globally from either MacBook or S25 FE):
        //     Control + Option + M   -> Turn Mobile Keyboard/Control ON
        //     Control + Option + Esc -> Turn Mobile Keyboard/Control OFF (return to Mac)
        if type == .keyDown || type == .keyUp {
            let flags = event.flags
            let hasCtrlOpt = flags.contains(.maskControl) && flags.contains(.maskAlternate)
            let noCmdShift = !flags.contains(.maskCommand) && !flags.contains(.maskShift)
            if hasCtrlOpt && noCmdShift {
                let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
                if keyCode == 0x2E { // M = Mobile ON
                    if type == .keyDown {
                        if !isControllingPhone {
                            switchToPhone(reason: "shortcut Ctrl+Opt+M")
                        } else {
                            print("[INFO] Mobile control is already ON.")
                        }
                    }
                    return nil
                } else if keyCode == 0x35 { // Esc = Mobile OFF
                    if type == .keyDown {
                        if isControllingPhone {
                            switchToMac(reason: "shortcut Ctrl+Opt+Esc")
                        } else {
                            print("[INFO] Mobile control is already OFF.")
                        }
                    }
                    return nil
                }
            }
        }

        // 2. If currently on Mac, check for screen-edge push into S25 FE (only when already connected!)
        if !isControllingPhone {
            if edgeSide != .off && server.isConnected &&
                (type == .mouseMoved || type == .leftMouseDragged) {
                if shouldEnterPhoneFromEdge(event: event) {
                    switchToPhone(reason: "\(edgeSide.rawValue) edge-push")
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }

        // 3. Currently controlling S25 FE: forward keyboard / trackpad over Bluetooth HID
        switch type {
        case .keyDown:
            handleKey(event: event, isDown: true)
        case .keyUp:
            handleKey(event: event, isDown: false)
        case .flagsChanged:
            let mod = KeyMap.hidModifiers(from: event.flags, activeHIDKeys: pressedHIDKeys)
            server.sendKeyboardReport(modifier: mod, keys: Array(pressedHIDKeys))
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            handleMouseMove(event: event)
        case .leftMouseDown:
            activeButtons |= 0x01
            server.sendMouseReport(buttons: activeButtons)
        case .leftMouseUp:
            activeButtons &= ~0x01
            server.sendMouseReport(buttons: activeButtons)
        case .rightMouseDown:
            activeButtons |= 0x02
            server.sendMouseReport(buttons: activeButtons)
        case .rightMouseUp:
            activeButtons &= ~0x02
            server.sendMouseReport(buttons: activeButtons)
        case .otherMouseDown:
            activeButtons |= 0x04
            server.sendMouseReport(buttons: activeButtons)
        case .otherMouseUp:
            activeButtons &= ~0x04
            server.sendMouseReport(buttons: activeButtons)
        case .scrollWheel:
            let rawV = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
            let vSign: Int64 = naturalScroll ? 1 : -1
            let clampedV = clampInt8(rawV * vSign)
            if clampedV != 0 {
                server.sendMouseReport(buttons: activeButtons, dx: 0, dy: 0, wheel: clampedV)
            }
        default:
            // Forward MacBook top-row Media & Brightness keys (NX_SYSDEFINED subtype 8)
            if type.rawValue == 14, let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 {
                let data1 = nsEvent.data1
                let keyCode = (data1 & 0xFFFF0000) >> 16
                let keyFlags = data1 & 0x0000FFFF
                let isKeyDown = ((keyFlags & 0xFF00) >> 8) == 0x0A
                if isKeyDown, let usage = KeyMap.consumerUsage(forNXKeyType: keyCode) {
                    DispatchQueue.global(qos: .userInteractive).async { [weak self] in
                        self?.server.sendConsumerTap(usage: usage)
                    }
                }
            }
            break
        }

        // Swallow event so macOS doesn't react while typing/clicking on S25 FE
        return nil
    }

    private func shouldEnterPhoneFromEdge(event: CGEvent) -> Bool {
        guard let screen = NSScreen.main else { return false }
        let dx = event.getDoubleValueField(.mouseEventDeltaX)
        let loc = event.location
        let maxX = screen.frame.width

        switch edgeSide {
        case .right:
            if loc.x >= maxX - 2 && dx > 0 {
                edgePushStreak += 1
            } else {
                edgePushStreak = 0
            }
        case .left:
            if loc.x <= 1 && dx < 0 {
                edgePushStreak += 1
            } else {
                edgePushStreak = 0
            }
        case .off:
            edgePushStreak = 0
        }

        return edgePushStreak >= enterStreakThreshold
    }

    private func handleKey(event: CGEvent, isDown: Bool) {
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let cmdOnly = flags.contains(.maskCommand) && !flags.contains(.maskControl) && !flags.contains(.maskAlternate) && !flags.contains(.maskShift)
        let optOnly = flags.contains(.maskAlternate) && !flags.contains(.maskCommand) && !flags.contains(.maskControl) && !flags.contains(.maskShift)
        let cmdCtrl = flags.contains(.maskCommand) && flags.contains(.maskControl) && !flags.contains(.maskAlternate) && !flags.contains(.maskShift)

        // Android / Samsung One UI system & media shortcuts (active ONLY while controlling S25 FE)
        if cmdOnly {
            switch keyCode {
            case 0x04: // Cmd + H -> Home
                if isDown { server.sendConsumerTap(usage: KeyMap.Consumer.home) }
                return
            case 0x21: // Cmd + [ -> Back
                if isDown { server.sendConsumerTap(usage: KeyMap.Consumer.back) }
                return
            case 0x30: // Cmd + Tab -> Recents / App Switcher (Alt + Tab on Android)
                if isDown {
                    server.sendKeyboardReport(modifier: KeyMap.modLeftAlt, keys: [0x2B])
                } else {
                    server.sendKeyboardReport(modifier: KeyMap.modLeftAlt, keys: [])
                }
                return
            case 0x31: // Cmd + Space -> Play / Pause
                if isDown { server.sendConsumerTap(usage: KeyMap.Consumer.playPause) }
                return
            case 0x7E: // Cmd + Up -> Volume Up
                if isDown { server.sendConsumerTap(usage: KeyMap.Consumer.volumeUp) }
                return
            case 0x7D: // Cmd + Down -> Volume Down
                if isDown { server.sendConsumerTap(usage: KeyMap.Consumer.volumeDown) }
                return
            case 0x1D: // Cmd + 0 -> Mute
                if isDown { server.sendConsumerTap(usage: KeyMap.Consumer.mute) }
                return
            case 0x7B: // Cmd + Left -> Previous Track
                if isDown { server.sendConsumerTap(usage: KeyMap.Consumer.prevTrack) }
                return
            case 0x7C: // Cmd + Right -> Next Track
                if isDown { server.sendConsumerTap(usage: KeyMap.Consumer.nextTrack) }
                return
            default:
                break
            }
        }

        if optOnly {
            switch keyCode {
            case 0x7E: // Opt + Up -> Brightness Up
                if isDown { server.sendConsumerTap(usage: KeyMap.Consumer.brightnessUp) }
                return
            case 0x7D: // Opt + Down -> Brightness Down
                if isDown { server.sendConsumerTap(usage: KeyMap.Consumer.brightnessDown) }
                return
            default:
                break
            }
        }

        if cmdCtrl && keyCode == 0x03 { // Cmd + Ctrl + F -> Fullscreen ('f' in video players)
            if isDown {
                server.sendKeyboardReport(modifier: 0, keys: [0x09])
            } else {
                server.sendKeyboardReport(modifier: 0, keys: [])
            }
            return
        }

        guard let hidCode = KeyMap.macToHID[keyCode] else { return }

        if isDown {
            pressedHIDKeys.insert(hidCode)
        } else {
            pressedHIDKeys.remove(hidCode)
        }

        let mod = KeyMap.hidModifiers(from: flags, activeHIDKeys: pressedHIDKeys)
        server.sendKeyboardReport(modifier: mod, keys: Array(pressedHIDKeys))
    }

    private func handleMouseMove(event: CGEvent) {
        let rawDX = event.getDoubleValueField(.mouseEventDeltaX) * cursorSpeed
        let rawDY = event.getDoubleValueField(.mouseEventDeltaY) * cursorSpeed
        let dx = Int(rawDX.rounded())
        let dy = Int(rawDY.rounded())
        if dx == 0 && dy == 0 { return }

        // Edge-push return detection (dead-reckoning back toward Mac edge)
        if edgeSide != .off {
            virtualX += rawDX
            if edgeSide == .right {
                if virtualX > assumedPhoneWidth { virtualX = assumedPhoneWidth }
                if virtualX < 0 {
                    returnEdgeOvershoot += abs(virtualX)
                    virtualX = 0
                    if returnEdgeOvershoot >= returnOvershootThreshold {
                        switchToMac(reason: "left edge-push")
                        return
                    }
                } else {
                    returnEdgeOvershoot = 0
                }
            } else if edgeSide == .left {
                if virtualX < 0 { virtualX = 0 }
                if virtualX > assumedPhoneWidth {
                    returnEdgeOvershoot += (virtualX - assumedPhoneWidth)
                    virtualX = assumedPhoneWidth
                    if returnEdgeOvershoot >= returnOvershootThreshold {
                        switchToMac(reason: "right edge-push")
                        return
                    }
                } else {
                    returnEdgeOvershoot = 0
                }
            }
        }

        // Send relative motion in Int8 chunks (-127...127)
        var remX = dx
        var remY = dy
        while remX != 0 || remY != 0 {
            let stepX = clampInt8(remX)
            let stepY = clampInt8(remY)
            server.sendMouseReport(buttons: activeButtons, dx: stepX, dy: stepY, wheel: 0)
            remX -= Int(stepX)
            remY -= Int(stepY)
        }
    }

    private func clampInt8<T: BinaryInteger>(_ value: T) -> Int8 {
        if value > 127 { return 127 }
        if value < -127 { return -127 }
        return Int8(value)
    }
}
