import Foundation
import IOBluetooth

enum HIDDescriptor {
    /// Combined USB/Bluetooth HID Report Descriptor:
    ///   Report ID 1: Standard Keyboard (1 modifier byte + 1 reserved + 6 keycodes)
    ///   Report ID 2: Standard Mouse/Trackpad (3 buttons + 5-bit pad + dX + dY + Wheel)
    static let reportDescriptor: [UInt8] = [
        // --- Keyboard (Report ID 1) ---
        0x05, 0x01,       // Usage Page (Generic Desktop)
        0x09, 0x06,       // Usage (Keyboard)
        0xA1, 0x01,       // Collection (Application)
        0x85, 0x01,       //   Report ID (1)
        0x05, 0x07,       //   Usage Page (Keyboard/Keypad)
        0x19, 0xE0,       //   Usage Minimum (Left Control)
        0x29, 0xE7,       //   Usage Maximum (Right GUI)
        0x15, 0x00,       //   Logical Minimum (0)
        0x25, 0x01,       //   Logical Maximum (1)
        0x75, 0x01,       //   Report Size (1)
        0x95, 0x08,       //   Report Count (8)
        0x81, 0x02,       //   Input (Data, Variable, Absolute) - Modifier byte
        0x95, 0x01,       //   Report Count (1)
        0x75, 0x08,       //   Report Size (8)
        0x81, 0x01,       //   Input (Constant) - Reserved byte
        0x95, 0x05,       //   Report Count (5)
        0x75, 0x01,       //   Report Size (1)
        0x05, 0x08,       //   Usage Page (LEDs)
        0x19, 0x01,       //   Usage Minimum (Num Lock)
        0x29, 0x05,       //   Usage Maximum (Kana)
        0x91, 0x02,       //   Output (Data, Variable, Absolute) - LED state
        0x95, 0x01,       //   Report Count (1)
        0x75, 0x03,       //   Report Size (3)
        0x91, 0x01,       //   Output (Constant) - LED padding
        0x95, 0x06,       //   Report Count (6)
        0x75, 0x08,       //   Report Size (8)
        0x15, 0x00,       //   Logical Minimum (0)
        0x25, 0x65,       //   Logical Maximum (101)
        0x05, 0x07,       //   Usage Page (Keyboard/Keypad)
        0x19, 0x00,       //   Usage Minimum (0)
        0x29, 0x65,       //   Usage Maximum (101)
        0x81, 0x00,       //   Input (Data, Array) - 6 simultaneous keys
        0xC0,             // End Collection

        // --- Mouse / Trackpad (Report ID 2) ---
        0x05, 0x01,       // Usage Page (Generic Desktop)
        0x09, 0x02,       // Usage (Mouse)
        0xA1, 0x01,       // Collection (Application)
        0x85, 0x02,       //   Report ID (2)
        0x09, 0x01,       //   Usage (Pointer)
        0xA1, 0x00,       //   Collection (Physical)
        0x05, 0x09,       //     Usage Page (Button)
        0x19, 0x01,       //     Usage Minimum (Button 1)
        0x29, 0x03,       //     Usage Maximum (Button 3)
        0x15, 0x00,       //     Logical Minimum (0)
        0x25, 0x01,       //     Logical Maximum (1)
        0x95, 0x03,       //     Report Count (3)
        0x75, 0x01,       //     Report Size (1)
        0x81, 0x02,       //     Input (Data, Variable, Absolute) - Left/Right/Middle
        0x95, 0x01,       //     Report Count (1)
        0x75, 0x05,       //     Report Size (5)
        0x81, 0x01,       //     Input (Constant) - Padding
        0x05, 0x01,       //     Usage Page (Generic Desktop)
        0x09, 0x30,       //     Usage (X)
        0x09, 0x31,       //     Usage (Y)
        0x09, 0x38,       //     Usage (Wheel)
        0x15, 0x81,       //     Logical Minimum (-127)
        0x25, 0x7F,       //     Logical Maximum (127)
        0x75, 0x08,       //     Report Size (8)
        0x95, 0x03,       //     Report Count (3)
        0x81, 0x06,       //     Input (Data, Variable, Relative) - dX, dY, Wheel
        0xC0,             //   End Collection (Physical)
        0xC0,             // End Collection (Application)

        // --- Consumer Control / Media & Android Navigation (Report ID 3: 16-bit bitmap) ---
        0x05, 0x0C,       // Usage Page (Consumer)
        0x09, 0x01,       // Usage (Consumer Control)
        0xA1, 0x01,       // Collection (Application)
        0x85, 0x03,       //   Report ID (3)
        0x15, 0x00,       //   Logical Minimum (0)
        0x25, 0x01,       //   Logical Maximum (1)
        0x75, 0x01,       //   Report Size (1)
        0x95, 0x0B,       //   Report Count (11)
        0x09, 0xE9,       //   Bit 0: Volume Up
        0x09, 0xEA,       //   Bit 1: Volume Down
        0x09, 0xE2,       //   Bit 2: Mute
        0x09, 0xCD,       //   Bit 3: Play / Pause
        0x09, 0xB5,       //   Bit 4: Scan Next Track
        0x09, 0xB6,       //   Bit 5: Scan Previous Track
        0x0A, 0x23, 0x02, //   Bit 6: AC Home
        0x0A, 0x24, 0x02, //   Bit 7: AC Back
        0x09, 0x6F,       //   Bit 8: Brightness Up
        0x09, 0x70,       //   Bit 9: Brightness Down
        0x0A, 0x21, 0x02, //   Bit 10: AC Search
        0x81, 0x02,       //   Input (Data, Variable, Absolute)
        0x75, 0x05,       //   Report Size (5)
        0x95, 0x01,       //   Report Count (1)
        0x81, 0x01,       //   Input (Constant) - 5-bit padding -> 2 bytes total
        0xC0              // End Collection
    ]

    /// Combo Peripheral: Keyboard (0x40) | Pointing Device (0x80) = 0x0025C0
    static let classOfDevice: BluetoothClassOfDevice = 0x0025C0

    /// Build the NSDictionary SDP service record formatted for IOBluetoothSDPServiceRecord.
    static func sdpServiceDictionary() -> NSDictionary {
        func uint8(_ value: UInt8) -> [String: Any] {
            [
                "DataElementType": NSNumber(value: 1),
                "DataElementSize": NSNumber(value: 1),
                "DataElementValue": NSNumber(value: value)
            ]
        }

        func uint16(_ value: UInt16) -> [String: Any] {
            [
                "DataElementType": NSNumber(value: 1),
                "DataElementSize": NSNumber(value: 2),
                "DataElementValue": NSNumber(value: value)
            ]
        }

        func bool(_ value: Bool) -> [String: Any] {
            [
                "DataElementType": NSNumber(value: 5),
                "DataElementSize": NSNumber(value: 1),
                "DataElementValue": NSNumber(value: value)
            ]
        }

        func uuid16(_ value: UInt16) -> IOBluetoothSDPUUID {
            IOBluetoothSDPUUID(uuid16: value)
        }

        let descriptorElement: [String: Any] = [
            "DataElementType": NSNumber(value: 4),
            "DataElementValue": Data(reportDescriptor)
        ]

        return [
            "0001 - ServiceClassIDList": [uuid16(0x1124)],
            "0004 - ProtocolDescriptorList": [
                [uuid16(0x0100), uint16(UInt16(kBluetoothL2CAPPSMHIDControl))],
                [uuid16(0x0011)]
            ],
            "0005 - BrowseGroupList": [uuid16(0x1002)],
            "0006 - LanguageBaseAttributeIDList": [
                uint16(0x656E), // "en"
                uint16(0x006A), // UTF-8
                uint16(0x0100)  // Base attribute ID
            ],
            "0009 - BluetoothProfileDescriptorList": [
                [uuid16(0x1124), uint16(0x0100)]
            ],
            "000D - AdditionalProtocolDescriptorLists": [
                [
                    [uuid16(0x0100), uint16(UInt16(kBluetoothL2CAPPSMHIDInterrupt))],
                    [uuid16(0x0011)]
                ]
            ],
            "0100 - ServiceName": "Mac2BT Combo Keyboard & Trackpad",
            "0101 - ServiceDescription": "MacBook Keyboard & Trackpad over Classic Bluetooth HID",
            "0102 - ProviderName": "Mac2BT",
            "0200 - HIDDeviceReleaseNumber": uint16(0x0100),
            "0201 - HIDParserVersion": uint16(0x0111),
            "0202 - HIDDeviceSubclass": uint8(0xC0), // Combo Keyboard + Pointing Device
            "0203 - HIDCountryCode": uint8(0x00),
            "0204 - HIDVirtualCable": bool(true),
            "0205 - HIDReconnectInitiate": bool(true),
            "0206 - HIDDescriptorList": [
                [uint8(0x22), descriptorElement]
            ],
            "0207 - HIDLANGIDBaseList": [
                [uint16(0x0409), uint16(0x0100)] // English (US)
            ],
            "0209 - HIDBatteryPower": bool(true),
            "020A - HIDRemoteWake": bool(true),
            "020C - HIDSupervisionTimeout": uint16(0x0C80),
            "020D - HIDNormallyConnectable": bool(true),
            "020E - HIDBootDevice": bool(true)
        ]
    }
}
