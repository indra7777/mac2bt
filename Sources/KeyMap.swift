import Foundation
import CoreGraphics

enum KeyMap {
    /// USB HID modifier bitmask (Report ID 1, byte 2)
    static let modLeftCtrl: UInt8  = 0x01
    static let modLeftShift: UInt8 = 0x02
    static let modLeftAlt: UInt8   = 0x04
    static let modLeftGUI: UInt8   = 0x08

    /// Keys where macOS Cmd should translate to Android Ctrl (editing & browser tabs).
    /// Note: N (Notifications), S (Screenshot), L (Lock), F (Search), / (Shortcuts Help)
    /// intentionally pass through as Android Meta (GUI) shortcuts!
    private static let cmdToCtrlHIDKeys: Set<UInt8> = [
        0x04, // A (Select All)
        0x06, // C (Copy)
        0x15, // R (Reload)
        0x17, // T (New tab)
        0x19, // V (Paste)
        0x1A, // W (Close tab)
        0x1B, // X (Cut)
        0x1C, // Y (Redo)
        0x1D  // Z (Undo)
    ]

    /// USB HID Consumer Control usages (Report ID 3, Usage Page 0x0C)
    enum Consumer {
        static let home: UInt16           = 0x0223 // AC Home
        static let back: UInt16           = 0x0224 // AC Back
        static let search: UInt16         = 0x0221 // AC Search
        static let playPause: UInt16      = 0x00CD // Play / Pause
        static let nextTrack: UInt16      = 0x00B5 // Scan Next Track
        static let prevTrack: UInt16      = 0x00B6 // Scan Previous Track
        static let mute: UInt16           = 0x00E2 // Mute
        static let volumeUp: UInt16       = 0x00E9 // Volume Increment
        static let volumeDown: UInt16     = 0x00EA // Volume Decrement
        static let brightnessUp: UInt16   = 0x006F // Brightness Increment
        static let brightnessDown: UInt16 = 0x0070 // Brightness Decrement
    }

    /// macOS CGKeyCode (ANSI) -> USB HID Keyboard/Keypad Usage ID
    static let macToHID: [CGKeyCode: UInt8] = [
        // Letters
        0x00: 0x04, // A
        0x0B: 0x05, // B
        0x08: 0x06, // C
        0x02: 0x07, // D
        0x0E: 0x08, // E
        0x03: 0x09, // F
        0x05: 0x0A, // G
        0x04: 0x0B, // H
        0x22: 0x0C, // I
        0x26: 0x0D, // J
        0x28: 0x0E, // K
        0x25: 0x0F, // L
        0x2E: 0x10, // M
        0x2D: 0x11, // N
        0x1F: 0x12, // O
        0x23: 0x13, // P
        0x0C: 0x14, // Q
        0x0F: 0x15, // R
        0x01: 0x16, // S
        0x11: 0x17, // T
        0x20: 0x18, // U
        0x09: 0x19, // V
        0x0D: 0x1A, // W
        0x07: 0x1B, // X
        0x10: 0x1C, // Y
        0x06: 0x1D, // Z

        // Numbers
        0x12: 0x1E, // 1
        0x13: 0x1F, // 2
        0x14: 0x20, // 3
        0x15: 0x21, // 4
        0x17: 0x22, // 5
        0x16: 0x23, // 6
        0x1A: 0x24, // 7
        0x1C: 0x25, // 8
        0x19: 0x26, // 9
        0x1D: 0x27, // 0

        // Control & editing
        0x24: 0x28, // Return
        0x35: 0x29, // Escape (Back on Android)
        0x33: 0x2A, // Backspace / Delete
        0x30: 0x2B, // Tab
        0x31: 0x2C, // Space
        0x75: 0x4C, // Forward Delete

        // Punctuation
        0x1B: 0x2D, // -
        0x18: 0x2E, // =
        0x21: 0x2F, // [
        0x1E: 0x30, // ]
        0x2A: 0x31, // \
        0x29: 0x33, // ;
        0x27: 0x34, // '
        0x32: 0x35, // `
        0x2B: 0x36, // ,
        0x2F: 0x37, // .
        0x2C: 0x38, // /
        0x39: 0x39, // Caps Lock

        // Function keys
        0x7A: 0x3A, // F1
        0x78: 0x3B, // F2
        0x63: 0x3C, // F3
        0x76: 0x3D, // F4
        0x60: 0x3E, // F5
        0x61: 0x3F, // F6
        0x62: 0x40, // F7
        0x64: 0x41, // F8
        0x65: 0x42, // F9
        0x6D: 0x43, // F10
        0x67: 0x44, // F11
        0x6F: 0x45, // F12

        // Navigation & Arrows
        0x73: 0x4A, // Home
        0x74: 0x4B, // Page Up
        0x77: 0x4D, // End
        0x79: 0x4E, // Page Down
        0x7C: 0x4F, // Right Arrow
        0x7B: 0x50, // Left Arrow
        0x7D: 0x51, // Down Arrow
        0x7E: 0x52, // Up Arrow

        // Numpad
        0x47: 0x53, // Num Lock / Clear
        0x4B: 0x54, // Keypad /
        0x43: 0x55, // Keypad *
        0x4E: 0x56, // Keypad -
        0x45: 0x57, // Keypad +
        0x4C: 0x58, // Keypad Enter
        0x53: 0x59, // Keypad 1
        0x54: 0x5A, // Keypad 2
        0x55: 0x5B, // Keypad 3
        0x56: 0x5C, // Keypad 4
        0x57: 0x5D, // Keypad 5
        0x58: 0x5E, // Keypad 6
        0x59: 0x5F, // Keypad 7
        0x5B: 0x60, // Keypad 8
        0x5C: 0x61, // Keypad 9
        0x52: 0x62, // Keypad 0
        0x41: 0x63, // Keypad .
        0x51: 0x67  // Keypad =
    ]

    /// Map macOS NX_KEYTYPE media key codes (from NSEvent subtype 8) to HID Consumer usages.
    static func consumerUsage(forNXKeyType keyType: Int) -> UInt16? {
        switch keyType {
        case 0:  return Consumer.volumeUp       // NX_KEYTYPE_SOUND_UP
        case 1:  return Consumer.volumeDown     // NX_KEYTYPE_SOUND_DOWN
        case 2:  return Consumer.brightnessUp   // NX_KEYTYPE_BRIGHTNESS_UP
        case 3:  return Consumer.brightnessDown // NX_KEYTYPE_BRIGHTNESS_DOWN
        case 7:  return Consumer.mute           // NX_KEYTYPE_MUTE
        case 16: return Consumer.playPause      // NX_KEYTYPE_PLAY
        case 17: return Consumer.nextTrack      // NX_KEYTYPE_NEXT
        case 18: return Consumer.prevTrack      // NX_KEYTYPE_PREVIOUS
        case 19: return Consumer.nextTrack      // NX_KEYTYPE_FAST
        case 20: return Consumer.prevTrack      // NX_KEYTYPE_REWIND
        default: return nil
        }
    }

    /// Convert macOS modifier flags to USB HID modifier byte, mapping Cmd+editing keys -> Ctrl.
    static func hidModifiers(from flags: CGEventFlags, activeHIDKeys: Set<UInt8>) -> UInt8 {
        var mod: UInt8 = 0
        if flags.contains(.maskControl)   { mod |= modLeftCtrl }
        if flags.contains(.maskShift)     { mod |= modLeftShift }
        if flags.contains(.maskAlternate) { mod |= modLeftAlt }

        if flags.contains(.maskCommand) {
            if !activeHIDKeys.isDisjoint(with: cmdToCtrlHIDKeys) {
                mod |= modLeftCtrl
            } else {
                mod |= modLeftGUI
            }
        }
        return mod
    }
}
