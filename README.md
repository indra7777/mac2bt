# Mac2BT

Use your **MacBook's built-in keyboard and trackpad** to control your **Samsung Galaxy S25 FE** (or Samsung DeX on a TV/monitor) over **Classic Bluetooth HID** — with **Developer Options OFF** and **zero apps installed on your phone**.

## Folder Structure

- `Sources/`
  - `main.swift` — Entry point, interactive commands, and Apple Shortcuts IPC (`--on` / `--off` / `--toggle`)
  - `BTServer.swift` — `IOBluetooth` Classic HID server (Class `0x0025C0`, SDP `0x1124`, L2CAP `0x11` / `0x13`)
  - `HIDDescriptor.swift` — Combo Keyboard (Report ID `1`) + Mouse/Trackpad (Report ID `2`) HID descriptor
  - `InputBridge.swift` — `CGEventTap` input bridge with hotkeys and screen-edge push
  - `KeyMap.swift` — macOS virtual key → USB HID usage ID translator (`Cmd + C/V/X/Z/A/...` → `Ctrl`)
- `shortcuts/`
  - `Mobile Keyboard ON.shortcut` — Apple-signed Shortcut running `Mac2BT --on`
  - `Mobile Keyboard OFF.shortcut` — Apple-signed Shortcut running `Mac2BT --off`
- `build.sh` — Compiles and ad-hoc signs `build/Mac2BT.app`

## Build

```zsh
zsh ~/Projects/mac2bt/build.sh
```

## Run

```zsh
~/Projects/mac2bt/build/Mac2BT.app/Contents/MacOS/Mac2BT
```

1. Allow **Bluetooth** (and **Accessibility** for live hotkeys) when macOS prompts.
2. Open **System Settings → Bluetooth** so your MacBook is discoverable.
3. On your **S25 FE**, open **Settings → Connections → Bluetooth** and tap your MacBook name to pair.

## Controls & Shortcuts

| Action | Trigger |
| :--- | :--- |
| **Start in background & ON** | Apple Shortcut `Mobile Keyboard ON` (or `Mac2BT --on`) |
| **Stop & kill cleanly** | Apple Shortcut `Mobile Keyboard OFF` (or `Mac2BT --stop`) |
| **Pause (stay in background)** | `Control + Option + Esc` (or `Mac2BT --off`) |
| **Resume (when running)** | `Control + Option + M` |
| **Toggle Focus** | Tap `Control + Option` together |
| **Edge-Push** | Push cursor past the configured screen edge (default: `RIGHT`) |
| **Status / Logs** | `Mac2BT --status` or `~/Library/Logs/mac2bt.log` |
| **Interactive CLI Commands** | `l` live, `e` cycle edge (`RIGHT`/`LEFT`/`OFF`), `s` status, `m` wiggle cursor, `t` type `hi`, `q` quit |

### Android & Media Shortcuts (while focused on S25 FE)

| Shortcut | Action |
| :--- | :--- |
| `⌘H` | Home |
| `⌘[` or `Esc` | Back |
| `⌘Tab` | Recents / App Switcher |
| `⌘S` | Screenshot (Samsung One UI) |
| `⌘N` | Notifications |
| `⌘L` | Lock Screen |
| `⌘/` | Show All Android Keyboard Shortcuts |
| `⌘⌃F` (or `F` in video apps) | Fullscreen |
| `⌘Space` | Play / Pause |
| `⌘↑` / `⌘↓` / `⌘0` | Volume Up / Down / Mute |
| `⌘←` / `⌘→` | Previous / Next Track |
| `⌥↑` / `⌥↓` | Brightness Up / Down |
| `⌘C/V/X/Z/Y/A/T/W/R` | Android `Ctrl + ...` (Copy, Paste, Tabs, Reload) |

## Install Apple Shortcuts

```zsh
open "~/Projects/mac2bt/shortcuts/Mobile Keyboard ON.shortcut" "~/Projects/mac2bt/shortcuts/Mobile Keyboard OFF.shortcut"
```

Note: In **Shortcuts → Settings → Advanced**, enable **Allow Running Scripts** if prompted.

## Safety & Security

- **Developer Options** and **USB/Wireless Debugging** remain **OFF** on your phone.
- On disconnect or quit, `Mac2BT` automatically releases any held keys/buttons, restores your MacBook cursor, removes the SDP record, and restores your original Bluetooth Class of Device.
