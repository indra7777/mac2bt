import Foundation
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
    private var anyChannelNotification: IOBluetoothUserNotification?

    // Strongly retain peer devices so IOBluetooth's CBClassicPeer doesn't dealloc mid-handshake
    private var retainedDevices: [IOBluetoothDevice] = []
    private var activeDevice: IOBluetoothDevice?
    private var controlChannel: IOBluetoothL2CAPChannel?
    private var interruptChannel: IOBluetoothL2CAPChannel?
    private var classRefreshTimer: Timer?

    var isConnected: Bool {
        interruptChannel != nil
    }

    func start() -> Bool {
        guard let controller = hostController else {
            print("[ERROR] No Bluetooth host controller found.")
            return false
        }

        let address = controller.addressAsString() ?? "unknown"
        let powerState = controller.powerState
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
        classRefreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            guard let self = self, self.didChangeClass else { return }
            _ = self.hostController?.setClassOfDevice(HIDDescriptor.classOfDevice, forTimeInterval: 600)
        }

        // 2. Listen for incoming L2CAP Control (0x11) and Interrupt (0x13) channels
        //    Register both PSM-specific and general listeners for full macOS 27 compatibility.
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

        anyChannelNotification = IOBluetoothL2CAPChannel.register(
            forChannelOpenNotifications: self,
            selector: #selector(anyChannelOpened(_:channel:))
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
        return true
    }

    func stop() {
        classRefreshTimer?.invalidate()
        classRefreshTimer = nil

        controlChannel?.close()
        interruptChannel?.close()
        controlChannel = nil
        interruptChannel = nil
        activeDevice = nil

        controlNotification?.unregister()
        interruptNotification?.unregister()
        anyChannelNotification?.unregister()
        connectNotification?.unregister()
        for note in disconnectNotifications {
            note.unregister()
        }
        disconnectNotifications.removeAll()
        retainedDevices.removeAll()
        controlNotification = nil
        interruptNotification = nil
        anyChannelNotification = nil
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

    /// Optional outgoing HID connect attempt (MacBook -> paired phone)
    func connectToPairedPhone(nameContains hint: String = "S25") {
        let candidates = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? retainedDevices
        guard let target = candidates.first(where: { ($0.name ?? "").localizedCaseInsensitiveContains(hint) }) else {
            print("[WARNING] No paired device matching '\(hint)' found.")
            return
        }
        activeDevice = target
        if !retainedDevices.contains(where: { $0.addressString == target.addressString }) {
            retainedDevices.append(target)
        }
        print("[INFO] Opening outgoing HID channels to \(target.nameOrAddress ?? "device")...")

        var ctrl: IOBluetoothL2CAPChannel?
        let r1 = target.openL2CAPChannelSync(&ctrl, withPSM: BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDControl), delegate: self)
        print(String(format: "[INFO] Outgoing Control (0x11)   result: 0x%08X", r1))
        if r1 == kIOReturnSuccess, let ctrl = ctrl {
            controlChannel = ctrl
            print("[CONNECT] Control channel (0x0011) opened (outgoing)!")
        }

        var intr: IOBluetoothL2CAPChannel?
        let r2 = target.openL2CAPChannelSync(&intr, withPSM: BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDInterrupt), delegate: self)
        print(String(format: "[INFO] Outgoing Interrupt (0x13) result: 0x%08X", r2))
        if r2 == kIOReturnSuccess, let intr = intr {
            interruptChannel = intr
            print("[CONNECT] Interrupt channel (0x0013) opened (outgoing)! Ready.")
        }
    }

    // MARK: - Device Connect / Disconnect Watchers

    @objc private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        activeDevice = device
        if let addr = device.addressString, !retainedDevices.contains(where: { $0.addressString == addr }) {
            retainedDevices.append(device)
        }
        if let note = device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:))) {
            disconnectNotifications.append(note)
        }
        print("[ACL CONNECT] Peer connected: \(device.nameOrAddress ?? "unknown") (\(device.addressString ?? "?"))")
    }

    @objc private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        print("[ACL DISCONNECT] Peer disconnected: \(device.nameOrAddress ?? "unknown")")
        if activeDevice?.addressString == device.addressString {
            activeDevice = nil
        }
    }

    // MARK: - L2CAP Incoming Connection

    @objc private func anyChannelOpened(_ notification: IOBluetoothUserNotification, channel: IOBluetoothL2CAPChannel) {
        let psm = channel.psm
        let name = channel.device?.nameOrAddress ?? "unknown"
        print(String(format: "[L2CAP ANY] PSM 0x%04X opened by %@", psm, name))
        if psm == BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDControl) || psm == BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDInterrupt) {
            handleOpenedHIDChannel(channel)
        }
    }

    @objc private func channelOpened(_ notification: IOBluetoothUserNotification, channel: IOBluetoothL2CAPChannel) {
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

        // Avoid overwriting with the exact same channel if both wildcard & PSM callbacks fire
        if psm == BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDControl) {
            if controlChannel?.objectID == channel.objectID { return }
            controlChannel = channel
            let r = channel.setDelegate(self)
            print(String(format: "[CONNECT] Control channel (0x0011) opened by: %@ (delegate: 0x%08X)", deviceName, r))
        } else if psm == BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDInterrupt) {
            if interruptChannel?.objectID == channel.objectID { return }
            interruptChannel = channel
            let r = channel.setDelegate(self)
            print(String(format: "[CONNECT] Interrupt channel (0x0013) opened by: %@ (delegate: 0x%08X)", deviceName, r))
            print("[OK] Ready! Try Ctrl+Opt+M, right edge-push, 'm' (wiggle), or 't' (type 'hi').")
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

    /// Demo helper: nudges the Android pointer right then left smoothly.
    func sendTestCursorMove() {
        for _ in 0..<15 {
            sendMouseReport(dx: 12, dy: 0)
            Thread.sleep(forTimeInterval: 0.015)
        }
        for _ in 0..<15 {
            sendMouseReport(dx: -12, dy: 0)
            Thread.sleep(forTimeInterval: 0.015)
        }
        print("[OK] Sent test cursor wiggle (right -> left)")
    }
}
