import Foundation
import AppKit
import IOBluetooth

final class BTServer: NSObject, IOBluetoothL2CAPChannelDelegate {
    private let hostController = IOBluetoothHostController.default()
    private var originalClassOfDevice: BluetoothClassOfDevice = 0
    private var didChangeClass = false

    private var sdpRecord: IOBluetoothSDPServiceRecord?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [IOBluetoothUserNotification] = []
    private var controlNotification: IOBluetoothUserNotification?
    private var interruptNotification: IOBluetoothUserNotification?

    // Strongly retain peer devices so IOBluetooth's CBClassicPeer doesn't dealloc mid-handshake
    private var retainedDevices: [IOBluetoothDevice] = []
    private var activeDevice: IOBluetoothDevice?
    private var controlChannel: IOBluetoothL2CAPChannel?
    private var interruptChannel: IOBluetoothL2CAPChannel?
    private var pendingControlChannel: IOBluetoothL2CAPChannel?
    private var pendingInterruptChannel: IOBluetoothL2CAPChannel?
    private var classRefreshTimer: Timer?
    private var autoReconnectTimer: Timer?
    private var lastPowerState: BluetoothHCIPowerState = kBluetoothHCIPowerStateOFF

    var isConnected: Bool {
        interruptChannel != nil
    }

    var onHIDConnected: (() -> Void)?
    var onHIDDisconnected: (() -> Void)?

    var connectedDeviceName: String {
        interruptChannel?.device?.name ?? activeDevice?.name ?? selectedDeviceName
    }

    var selectedDeviceAddress: String? {
        get { UserDefaults.standard.string(forKey: "mac2bt.selectedDeviceAddress") }
        set { UserDefaults.standard.set(newValue, forKey: "mac2bt.selectedDeviceAddress") }
    }

    var selectedDeviceName: String {
        if let addr = selectedDeviceAddress,
           let match = uniquePairedDevices().first(where: { $0.addressString == addr }) {
            return match.name ?? addr
        }
        return "S25 FE"
    }

    func uniquePairedDevices() -> [IOBluetoothDevice] {
        let all = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? retainedDevices
        var seen = Set<String>()
        var result: [IOBluetoothDevice] = []
        for dev in all {
            let key = dev.addressString ?? dev.nameOrAddress ?? UUID().uuidString
            if seen.insert(key).inserted {
                result.append(dev)
            }
        }
        return result
    }

    func start() -> Bool {
        guard let controller = hostController else {
            print("[ERROR] No Bluetooth host controller found.")
            return false
        }

        let address = controller.addressAsString() ?? "unknown"
        let powerState = controller.powerState
        lastPowerState = powerState
        originalClassOfDevice = controller.classOfDevice()

        print("[INFO] Bluetooth Adapter : \(address)")
        print("[INFO] Power State       : \(powerState == kBluetoothHCIPowerStateON ? "ON" : "OFF (\(powerState.rawValue))")")
        print(String(format: "[INFO] Original Class    : 0x%06X", originalClassOfDevice))

        if powerState != kBluetoothHCIPowerStateON {
            print("[WARNING] Turn Bluetooth ON in System Settings and retry.")
            return false
        }

        // 0. Strongly retain paired devices & watch connect/disconnect events
        //    (Prevents macOS 27's CBClassicPeer from deallocating immediately on incoming L2CAP!)
        if let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] {
            retainedDevices = paired
            for dev in paired {
                print("[INFO] Paired device     : \(dev.nameOrAddress ?? "unknown") (\(dev.addressString ?? "?"))")
                if let note = dev.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:))) {
                    disconnectNotifications.append(note)
                }
            }
        }
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(deviceConnected(_:device:))
        )

        // 1. Set Class of Device to Combo Keyboard + Pointing Device (0x0025C0)
        let codResult = controller.setClassOfDevice(HIDDescriptor.classOfDevice, forTimeInterval: 600)
        if codResult == kIOReturnSuccess {
            didChangeClass = true
            print(String(format: "[OK] Set Class of Device : 0x%06X (Combo Keyboard + Mouse)", HIDDescriptor.classOfDevice))
        } else {
            print(String(format: "[WARNING] setClassOfDevice returned 0x%08X (macOS may restrict CoD changes)", codResult))
        }

        // Keep refreshing the temporary CoD override every 5 minutes while running
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.classRefreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                guard let self = self, self.didChangeClass else { return }
                _ = self.hostController?.setClassOfDevice(HIDDescriptor.classOfDevice, forTimeInterval: 600)
            }
        }

        // 2. Listen for incoming L2CAP Control (0x11) and Interrupt (0x13) channels
        controlNotification = IOBluetoothL2CAPChannel.register(
            forChannelOpenNotifications: self,
            selector: #selector(channelOpened(_:channel:)),
            withPSM: BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDControl),
            direction: kIOBluetoothUserNotificationChannelDirectionIncoming
        )

        interruptNotification = IOBluetoothL2CAPChannel.register(
            forChannelOpenNotifications: self,
            selector: #selector(channelOpened(_:channel:)),
            withPSM: BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDInterrupt),
            direction: kIOBluetoothUserNotificationChannelDirectionIncoming
        )

        if controlNotification == nil || interruptNotification == nil {
            print("[ERROR] Failed to register L2CAP channel notifications for PSM 0x11 / 0x13.")
            stop()
            return false
        }
        print("[OK] Listening on L2CAP  : PSM 0x0011 (Control) & PSM 0x0013 (Interrupt)")

        // 3. Publish HID SDP service record (UUID 0x1124)
        let dict = HIDDescriptor.sdpServiceDictionary()
        guard let record = IOBluetoothSDPServiceRecord.publishedServiceRecord(with: dict as? [AnyHashable: Any]) else {
            print("[ERROR] publishedServiceRecord failed — macOS denied publishing the HID SDP record.")
            print("[INFO] Check: System Settings -> Privacy & Security -> Bluetooth.")
            stop()
            return false
        }
        sdpRecord = record

        var handle: BluetoothSDPServiceRecordHandle = 0
        record.getHandle(&handle)
        print(String(format: "[OK] Published HID SDP   : handle 0x%08X (UUID 0x1124)", handle))
        // Any ACL link that existed before SDP was published is stale for HID
        lastACLConnectTime = .distantPast

        // 4. Prime IOBluetooth's internal connectL2CAPCallback on paired phone (non-destructive)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.connectToPairedPhone(quiet: true)
        }

        // 5. Re-prime automatically when Mac wakes from sleep
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            print("[WAKE] Mac woke from sleep — refreshing Bluetooth HID...")
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1.5) {
                self.connectToPairedPhone()
            }
        }

        // 6. Monitor MacBook Bluetooth power transitions & gently auto-connect every 8s while disconnected
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.autoReconnectTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
                guard let self = self, let ctrl = self.hostController else { return }
                let state = ctrl.powerState
                if self.lastPowerState != kBluetoothHCIPowerStateON && state == kBluetoothHCIPowerStateON {
                    print("[INFO] MacBook Bluetooth turned ON — re-publishing HID SDP & Class...")
                    _ = ctrl.setClassOfDevice(HIDDescriptor.classOfDevice, forTimeInterval: 600)
                    if self.sdpRecord == nil,
                       let dict = HIDDescriptor.sdpServiceDictionary() as? [AnyHashable: Any],
                       let rec = IOBluetoothSDPServiceRecord.publishedServiceRecord(with: dict) {
                        self.sdpRecord = rec
                    }
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8) {
                        self.connectToPairedPhone(quiet: true)
                    }
                } else if self.lastPowerState == kBluetoothHCIPowerStateON && state != kBluetoothHCIPowerStateON {
                    print("[INFO] MacBook Bluetooth turned OFF")
                    self.sdpRecord = nil
                    self.controlChannel = nil
                    self.interruptChannel = nil
                    DispatchQueue.main.async {
                        self.onHIDDisconnected?()
                    }
                }
                self.lastPowerState = state

                // Every 8s (every 2nd tick) quietly try auto-connecting if disconnected & Bluetooth ON
                self.reconnectTickCount &+= 1
                if self.reconnectTickCount % 2 == 0,
                   state == kBluetoothHCIPowerStateON,
                   !self.isConnected,
                   !self.isConnectingOutgoing {
                    DispatchQueue.global(qos: .utility).async {
                        self.connectToPairedPhone(quiet: true)
                    }
                }
            }
        }
        return true
    }

    func stop() {
        classRefreshTimer?.invalidate()
        classRefreshTimer = nil
        autoReconnectTimer?.invalidate()
        autoReconnectTimer = nil

        controlChannel?.close()
        interruptChannel?.close()
        pendingControlChannel = nil
        pendingInterruptChannel = nil
        controlChannel = nil
        interruptChannel = nil
        activeDevice = nil

        controlNotification?.unregister()
        interruptNotification?.unregister()
        connectNotification?.unregister()
        for note in disconnectNotifications {
            note.unregister()
        }
        disconnectNotifications.removeAll()
        retainedDevices.removeAll()
        controlNotification = nil
        interruptNotification = nil
        connectNotification = nil

        if let record = sdpRecord {
            let result = record.remove()
            print(String(format: "[INFO] Removed SDP record (result: 0x%08X)", result))
            sdpRecord = nil
        }

        if didChangeClass {
            let result = hostController?.setClassOfDevice(originalClassOfDevice, forTimeInterval: 0) ?? kIOReturnError
            print(String(format: "[INFO] Restored Class of Device 0x%06X (result: 0x%08X)", originalClassOfDevice, result))
            didChangeClass = false
        }
    }

    func printStatus() {
        let ctrl = controlChannel?.device?.nameOrAddress ?? "not connected"
        let intr = interruptChannel?.device?.nameOrAddress ?? "not connected"
        print("[STATUS] Control (0x11)   : \(ctrl)")
        print("[STATUS] Interrupt (0x13) : \(intr)")
    }

    private let connectLock = NSLock()
    private var isConnectingOutgoing = false
    private var reconnectTickCount: UInt64 = 0
    private var lastACLConnectTime: Date = .distantPast

    /// Open HID channels using the proven v0.4.0 openL2CAPChannelSync path (never overwrites live channels).
    func connectToPairedPhone(nameContains hint: String = "S25", quiet: Bool = false) {
        if controlChannel != nil && interruptChannel != nil {
            if !quiet { print("[INFO] Already connected on both HID channels (0x11 & 0x13).") }
            return
        }
        connectLock.lock()
        if isConnectingOutgoing {
            connectLock.unlock()
            if !quiet { print("[INFO] Connection attempt already in progress...") }
            return
        }
        isConnectingOutgoing = true
        connectLock.unlock()
        defer {
            connectLock.lock()
            isConnectingOutgoing = false
            connectLock.unlock()
        }

        let candidates = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? retainedDevices
        let targets: [IOBluetoothDevice]
        if let savedAddr = selectedDeviceAddress {
            let exact = candidates.filter { $0.addressString == savedAddr }
            targets = exact.isEmpty ? candidates.filter { ($0.name ?? "").localizedCaseInsensitiveContains(hint) } : exact
        } else {
            targets = candidates.filter { ($0.name ?? "").localizedCaseInsensitiveContains(hint) }
        }
        guard !targets.isEmpty else {
            if !quiet { print("[WARNING] No paired device matching '\(hint)' found.") }
            return
        }

        // Prime callback once on first matching paired device (avoids tying up baseband with #2 duplicate)
        if let target = targets.first {
            activeDevice = target
            if let addr = target.addressString, !retainedDevices.contains(where: { $0.addressString == addr }) {
                retainedDevices.append(target)
            }
            if target.isConnected() && controlChannel == nil && interruptChannel == nil {
                let staleAge = Date().timeIntervalSince(lastACLConnectTime)
                if !quiet || staleAge >= 6.0 {
                    if !quiet { print("[INFO] Resetting stale ACL link on \(target.nameOrAddress ?? "device")...") }
                    _ = target.closeConnection()
                    Thread.sleep(forTimeInterval: 0.5)
                }
            }
            if !target.isConnected() {
                if !quiet { print("[INFO] Priming HID callbacks on \(target.nameOrAddress ?? "device")...") }
                let aclResult = target.openConnection(nil, withPageTimeout: 4000, authenticationRequired: false)
                if aclResult != kIOReturnSuccess && !target.isConnected() {
                    return
                }
            }

            // Brief settle after ACL connect, then prime/open whichever HID channel is not yet open
            Thread.sleep(forTimeInterval: 0.5)
            if controlChannel != nil && interruptChannel != nil {
                return
            }

            if controlChannel == nil {
                var ctrl: IOBluetoothL2CAPChannel?
                let r1 = target.openL2CAPChannelSync(&ctrl, withPSM: BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDControl), delegate: self)
                if !quiet || r1 == kIOReturnSuccess {
                    print(String(format: "[INFO] Outgoing Control (0x11)   result: 0x%08X", r1))
                }
                if r1 == kIOReturnSuccess, let ctrl = ctrl {
                    handleOpenedHIDChannel(ctrl)
                }
            }

            if interruptChannel == nil {
                var intr: IOBluetoothL2CAPChannel?
                let r2 = target.openL2CAPChannelSync(&intr, withPSM: BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDInterrupt), delegate: self)
                if !quiet || r2 == kIOReturnSuccess {
                    print(String(format: "[INFO] Outgoing Interrupt (0x13) result: 0x%08X", r2))
                }
                if r2 == kIOReturnSuccess, let intr = intr {
                    handleOpenedHIDChannel(intr)
                }
            }
        }
    }

    func l2capChannelOpenComplete(_ l2capChannel: IOBluetoothL2CAPChannel!, status error: IOReturn) {
        if error != kIOReturnSuccess {
            print(String(format: "[WARNING] L2CAP PSM 0x%04X open failed: 0x%08X", l2capChannel?.psm ?? 0, error))
            return
        }
        if let ch = l2capChannel {
            handleOpenedHIDChannel(ch)
        }
    }

    // MARK: - Device Connect / Disconnect Watchers

    @objc private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        lastACLConnectTime = Date()
        activeDevice = device
        if let addr = device.addressString, !retainedDevices.contains(where: { $0.addressString == addr }) {
            retainedDevices.append(device)
        }
        if let note = device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:))) {
            disconnectNotifications.append(note)
        }
        let msg = "[ACL CONNECT] Peer connected: \(device.nameOrAddress ?? "unknown") (\(device.addressString ?? "?"))"
        print(msg)
        NSLog("%@", msg)

        // If the target phone just connected ACL on its own, wait 1.2s for its HID channels, then assist if needed
        let matchesTarget: Bool = {
            if let saved = selectedDeviceAddress { return device.addressString == saved }
            return (device.name ?? "").localizedCaseInsensitiveContains("S25")
        }()
        if matchesTarget && !isConnected {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self = self, !self.isConnected else { return }
                self.connectToPairedPhone(quiet: true)
            }
        }
    }

    @objc private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        print("[ACL DISCONNECT] Peer disconnected: \(device.nameOrAddress ?? "unknown")")
        if activeDevice?.addressString == device.addressString {
            activeDevice = nil
        }
    }

    // MARK: - L2CAP Incoming Connection

    @objc private func channelOpened(_ notification: IOBluetoothUserNotification, channel: IOBluetoothL2CAPChannel) {
        NSLog("[Mac2BT] channelOpened callback PSM 0x%04X", channel.psm)
        handleOpenedHIDChannel(channel)
    }

    private func handleOpenedHIDChannel(_ channel: IOBluetoothL2CAPChannel) {
        let psm = channel.psm
        if let dev = channel.device {
            activeDevice = dev
            if let addr = dev.addressString, !retainedDevices.contains(where: { $0.addressString == addr }) {
                retainedDevices.append(dev)
            }
        }
        let deviceName = channel.device?.nameOrAddress ?? "unknown"

        if psm == BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDControl) {
            if controlChannel?.objectID == channel.objectID { return }
            controlChannel = channel
            pendingControlChannel = nil
            let r = channel.setDelegate(self)
            let msg = String(format: "[CONNECT] Control channel (0x0011) opened by: %@ (delegate: 0x%08X)", deviceName, r)
            print(msg)
            NSLog("%@", msg)
        } else if psm == BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDInterrupt) {
            if interruptChannel?.objectID == channel.objectID { return }
            interruptChannel = channel
            pendingInterruptChannel = nil
            isConnectingOutgoing = false
            let r = channel.setDelegate(self)
            let msg = String(format: "[CONNECT] Interrupt channel (0x0013) opened by: %@ (delegate: 0x%08X)", deviceName, r)
            print(msg)
            NSLog("%@", msg)
            print("[OK] Ready! Try Ctrl+Opt+M, right edge-push, 'm' (wiggle), or 't' (type 'hi').")
            DispatchQueue.main.async { [weak self] in
                self?.onHIDConnected?()
            }
        }
    }

    // MARK: - IOBluetoothL2CAPChannelDelegate

    func l2capChannelData(_ l2capChannel: IOBluetoothL2CAPChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        guard dataLength > 0, let ptr = dataPointer else { return }
        let bytes = Array(UnsafeBufferPointer(start: ptr.assumingMemoryBound(to: UInt8.self), count: dataLength))
        let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")

        if l2capChannel == controlChannel {
            let msgType = bytes[0] & 0xF0
            print("[CTRL RX] \(hex)")

            // Respond with HANDSHAKE SUCCESSFUL (0x00) for standard host requests
            switch msgType {
            case 0x00, // HID_CONTROL
                 0x40, // GET_REPORT
                 0x50, // SET_REPORT
                 0x60, // GET_PROTOCOL
                 0x70, // SET_PROTOCOL
                 0x80, // GET_IDLE
                 0x90: // SET_IDLE
                var ack: [UInt8] = [0x00]
                let status = l2capChannel.writeSync(&ack, length: UInt16(ack.count))
                print(String(format: "[CTRL TX] HANDSHAKE 0x00 (status: 0x%08X)", status))
            default:
                break
            }
        } else {
            print("[INTR RX] \(hex)")
        }
    }

    func l2capChannelClosed(_ l2capChannel: IOBluetoothL2CAPChannel!) {
        let psm = l2capChannel.psm
        if l2capChannel == controlChannel {
            controlChannel = nil
            print("[DISCONNECT] Control channel (0x0011) closed")
        } else if l2capChannel == interruptChannel {
            interruptChannel = nil
            print("[DISCONNECT] Interrupt channel (0x0013) closed")
            DispatchQueue.main.async { [weak self] in
                self?.onHIDDisconnected?()
            }
        } else {
            print(String(format: "[DISCONNECT] PSM 0x%04X closed", psm))
        }
    }

    // MARK: - HID Report Senders

    @discardableResult
    func sendKeyboardReport(modifier: UInt8 = 0, keys: [UInt8] = []) -> Bool {
        guard let channel = interruptChannel else {
            print("[WARNING] Not connected — pair your S25 FE first.")
            return false
        }
        var padded = Array(keys.prefix(6))
        while padded.count < 6 { padded.append(0) }

        // Bluetooth HID DATA | INPUT (0xA1), Report ID 1, Modifier, Reserved, 6 keycodes
        var packet: [UInt8] = [0xA1, 0x01, modifier, 0x00] + padded
        let result = channel.writeSync(&packet, length: UInt16(packet.count))
        if result != kIOReturnSuccess {
            print(String(format: "[ERROR] sendKeyboardReport failed: 0x%08X", result))
            return false
        }
        return true
    }

    @discardableResult
    func sendMouseReport(buttons: UInt8 = 0, dx: Int8 = 0, dy: Int8 = 0, wheel: Int8 = 0) -> Bool {
        guard let channel = interruptChannel else {
            print("[WARNING] Not connected — pair your S25 FE first.")
            return false
        }
        // Bluetooth HID DATA | INPUT (0xA1), Report ID 2, Buttons, dX, dY, Wheel
        var packet: [UInt8] = [
            0xA1, 0x02, buttons,
            UInt8(bitPattern: dx),
            UInt8(bitPattern: dy),
            UInt8(bitPattern: wheel)
        ]
        let result = channel.writeSync(&packet, length: UInt16(packet.count))
        if result != kIOReturnSuccess {
            print(String(format: "[ERROR] sendMouseReport failed: 0x%08X", result))
            return false
        }
        return true
    }

    @discardableResult
    func sendConsumerReport(usage: UInt16) -> Bool {
        guard let channel = interruptChannel else {
            print("[WARNING] Not connected — pair your S25 FE first.")
            return false
        }
        // Bluetooth HID DATA | INPUT (0xA1), Report ID 3, 16-bit LE Consumer usage
        var packet: [UInt8] = [
            0xA1, 0x03,
            UInt8(usage & 0xFF),
            UInt8((usage >> 8) & 0xFF)
        ]
        let result = channel.writeSync(&packet, length: UInt16(packet.count))
        if result != kIOReturnSuccess {
            print(String(format: "[ERROR] sendConsumerReport failed: 0x%08X", result))
            return false
        }
        return true
    }

    func sendConsumerTap(usage: UInt16) {
        sendConsumerReport(usage: usage)
        Thread.sleep(forTimeInterval: 0.025)
        sendConsumerReport(usage: 0x0000)
    }

    /// Demo helper: types "hi" using USB HID usages (0x0B='h', 0x0C='i').
    func sendTestText() {
        let sequence: [UInt8] = [0x0B, 0x0C] // "hi"
        for key in sequence {
            sendKeyboardReport(keys: [key])
            Thread.sleep(forTimeInterval: 0.03)
            sendKeyboardReport(keys: [])
            Thread.sleep(forTimeInterval: 0.03)
        }
        print("[OK] Sent test keystrokes: 'hi'")
    }

    /// Demo helper: glides the Android pointer visibly right, pauses, then glides back left.
    func sendTestCursorMove() {
        for _ in 0..<22 {
            sendMouseReport(dx: 14, dy: 0)
            Thread.sleep(forTimeInterval: 0.015)
        }
        Thread.sleep(forTimeInterval: 0.25)
        for _ in 0..<22 {
            sendMouseReport(dx: -14, dy: 0)
            Thread.sleep(forTimeInterval: 0.015)
        }
        print("[OK] Sent test cursor wiggle (right -> pause -> left)")
    }
}
