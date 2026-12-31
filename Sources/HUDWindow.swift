import AppKit
import SwiftUI

/// Non-activating translucent floating HUD pill for focus switches, connections, and setting changes.
final class FocusHUD {
    static let shared = FocusHUD()

    private var window: NSWindow?
    private var hideWorkItem: DispatchWorkItem?
    private var presentationID: UInt64 = 0

    func show(toPhone: Bool, deviceName: String = "S25 FE") {
        let title = toPhone ? "→ \(deviceName)" : "← MacBook"
        let subtitle = toPhone ? "⌃⌥Esc to return" : nil
        let icon  = toPhone ? "iphone.gen3" : "laptopcomputer"
        let tint: Color = toPhone ? .blue : .secondary
        if toPhone {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        } else {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        showCustom(title: title, subtitle: subtitle, icon: icon, tint: tint)
    }

    func showStatus(_ title: String, subtitle: String? = nil, icon: String = "dot.radiowaves.left.and.right", tint: Color = .orange) {
        showCustom(title: title, subtitle: subtitle, icon: icon, tint: tint)
    }

    private func showCustom(title: String, subtitle: String?, icon: String, tint: Color) {
        DispatchQueue.main.async { [weak self] in
            self?.present(title: title, subtitle: subtitle, icon: icon, tint: tint)
        }
    }

    private func present(title: String, subtitle: String?, icon: String, tint: Color) {
        hideWorkItem?.cancel()
        presentationID &+= 1
        let currentID = presentationID

        let view = HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.primary)
                if let sub = subtitle {
                    Text(sub)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .cornerRadius(22)
        .overlay(
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.white.opacity(0.22), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.22), radius: 12, x: 0, y: 4)

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 260, height: 56)

        if window == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 260, height: 56),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.level = .statusBar
            win.ignoresMouseEvents = true
            win.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
            window = win
        }

        guard let win = window else { return }
        win.contentView = hosting
        win.setContentSize(hosting.fittingSize)

        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            let x = f.midX - win.frame.width / 2
            let y = f.maxY - win.frame.height - 28
            win.setFrameOrigin(NSPoint(x: x, y: y))
        }

        win.animator().alphaValue = 1.0
        win.alphaValue = 1.0
        win.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.presentationID == currentID else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                self.window?.animator().alphaValue = 0.0
            }, completionHandler: {
                if self.presentationID == currentID {
                    self.window?.orderOut(nil)
                }
            })
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.35, execute: work)
    }
}
