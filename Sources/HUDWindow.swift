import AppKit
import SwiftUI

/// Non-activating translucent floating pill shown briefly when focus switches MacBook <-> Phone.
final class FocusHUD {
    static let shared = FocusHUD()

    private var window: NSWindow?
    private var hideWorkItem: DispatchWorkItem?

    func show(toPhone: Bool, deviceName: String = "S25 FE") {
        let title = toPhone ? "→ \(deviceName)" : "← MacBook"
        let icon  = toPhone ? "iphone.gen3" : "laptopcomputer"
        let tint: Color = toPhone ? .blue : .secondary
        showCustom(title: title, icon: icon, tint: tint)
    }

    func showStatus(_ title: String, icon: String = "dot.radiowaves.left.and.right") {
        showCustom(title: title, icon: icon, tint: .orange)
    }

    private func showCustom(title: String, icon: String, tint: Color) {
        DispatchQueue.main.async { [weak self] in
            self?.present(title: title, icon: icon, tint: tint)
        }
    }

    private func present(title: String, icon: String, tint: Color) {
        hideWorkItem?.cancel()

        let view = HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(tint)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.primary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.white.opacity(0.2), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.22), radius: 10, x: 0, y: 4)

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 220, height: 48)

        if window == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 220, height: 48),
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

        win.alphaValue = 1.0
        win.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                self?.window?.animator().alphaValue = 0.0
            }, completionHandler: {
                self?.window?.orderOut(nil)
            })
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: work)
    }
}
