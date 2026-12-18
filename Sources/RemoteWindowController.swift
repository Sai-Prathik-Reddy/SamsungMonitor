import AppKit
import SwiftUI

enum RemotePlacementMode: String {
    case desktopWidget
    case floating
}

final class RemoteStateModel: ObservableObject {
    @Published var connectionLabel: String = "Samsung Monitor"
    @Published var isConnected: Bool = false
    @Published var isConnecting: Bool = false
    @Published var placementMode: RemotePlacementMode = .desktopWidget
    @Published var canWake: Bool = false
    @Published var lastActionText: String = ""

    private var clearTimer: Timer?

    func update(state: SamsungConnectionState, hasMac: Bool) {
        self.canWake = hasMac
        switch state {
        case .connected(let name):
            self.isConnected = true
            self.isConnecting = false
            self.connectionLabel = SamsungDisplayClient.shortRemoteName(from: name)
        case .connecting:
            self.isConnected = false
            self.isConnecting = true
            self.connectionLabel = "Connecting..."
        case .waitingForAllow:
            self.isConnected = false
            self.isConnecting = true
            self.connectionLabel = "Click Allow on TV..."
        case .unconfigured:
            self.isConnected = false
            self.isConnecting = false
            self.connectionLabel = "Not Configured"
        case .disconnected:
            self.isConnected = false
            self.isConnecting = false
            self.connectionLabel = "Offline"
        }
    }

    func flashAction(_ label: String) {
        lastActionText = label
        clearTimer?.invalidate()
        clearTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                self?.lastActionText = ""
            }
        }
    }
}

struct RemoteButtonStyle: ButtonStyle {
    var fill: Color = Color.white.opacity(0.10)
    var activeFill: Color = Color.white.opacity(0.22)
    var cornerRadius: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(configuration.isPressed ? activeFill : fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 0.7)
            )
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

struct SamsungRemoteView: View {
    @ObservedObject var model: RemoteStateModel
    let sendKey: (String, String) -> Void
    let sendVolume: (String, String) -> Void
    let launchApp: (SamsungStreamingApp) -> Void
    let onWake: () -> Void
    let onReconnect: () -> Void
    let onToggleMode: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            // Header: Status + Desktop/Float Mode + Wake + Power
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.isConnected ? Color.green : (model.isConnecting ? Color.orange : Color.gray))
                        .frame(width: 8, height: 8)
                    Text(model.connectionLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .onTapGesture {
                    onReconnect()
                }
                .help("Click to reconnect (drag anywhere on widget to move)")

                Spacer()

                // Toggle between Desktop Widget & Floating on Top
                Button(action: {
                    onToggleMode()
                }) {
                    Image(systemName: model.placementMode == .desktopWidget ? "menubar.dock.rectangle" : "pin.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(model.placementMode == .floating ? .accentColor : .secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(RemoteButtonStyle(cornerRadius: 8))
                .help(model.placementMode == .desktopWidget
                      ? "Desktop Widget mode (click to float above windows)"
                      : "Floating above windows (click to pin to Desktop)")

                // Wake (WoL)
                Button(action: {
                    onWake()
                    model.flashAction("Wake Sent")
                }) {
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(model.canWake ? .yellow : .gray)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(RemoteButtonStyle(cornerRadius: 8))
                .disabled(!model.canWake)
                .help("Wake Monitor (Wake-on-LAN)")

                // Power
                Button(action: { sendKey("KEY_POWER", "Power") }) {
                    Image(systemName: "power")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 28, height: 26)
                }
                .buttonStyle(RemoteButtonStyle(fill: Color.red.opacity(0.75), activeFill: Color.red, cornerRadius: 8))
                .help("Power / Standby")
            }

            // Direct Input Row: HDMI 1 | HDMI 2
            HStack(spacing: 8) {
                inputButton(title: "HDMI 1", key: "KEY_HDMI1")
                inputButton(title: "HDMI 2", key: "KEY_HDMI2")
            }

            // Streaming Apps Row: Netflix | YouTube | Prime | Hotstar
            HStack(spacing: 6) {
                appButton(.netflix, tint: Color.red.opacity(0.32))
                appButton(.youtube, tint: Color.red.opacity(0.22))
                appButton(.prime, tint: Color.cyan.opacity(0.25))
                appButton(.hotstar, tint: Color.blue.opacity(0.30))
            }

            // Circular D-Pad Navigation
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        Circle().stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .frame(width: 158, height: 158)

                dpadArrow("chevron.up", key: "KEY_UP", label: "Up")
                    .offset(y: -54)
                dpadArrow("chevron.down", key: "KEY_DOWN", label: "Down")
                    .offset(y: 54)
                dpadArrow("chevron.left", key: "KEY_LEFT", label: "Left")
                    .offset(x: -54)
                dpadArrow("chevron.right", key: "KEY_RIGHT", label: "Right")
                    .offset(x: 54)

                Button(action: { sendKey("KEY_ENTER", "OK") }) {
                    Text("OK")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 58, height: 58)
                        .background(
                            Circle()
                                .fill(Color.white.opacity(0.14))
                                .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
                        )
                }
                .buttonStyle(.plain)
                .help("Select / Enter")
            }
            .padding(.vertical, 2)

            // Navigation Row: Back | Home | Settings | Exit
            HStack(spacing: 8) {
                iconButton("arrow.uturn.backward", key: "KEY_RETURN", label: "Back")
                iconButton("house.fill", key: "KEY_HOME", label: "Smart Hub")
                iconButton("gearshape.fill", key: "KEY_MENU", label: "Settings")
                iconButton("xmark.circle", key: "KEY_EXIT", label: "Exit")
            }

            // Volume Rocker + Media Controls
            HStack(spacing: 12) {
                VStack(spacing: 0) {
                    Button(action: { sendVolume("KEY_VOLUP", "Vol +") }) {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.plain)

                    Divider().background(Color.white.opacity(0.15))

                    Button(action: { sendKey("KEY_MUTE", "Mute") }) {
                        Image(systemName: "speaker.slash.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.plain)

                    Divider().background(Color.white.opacity(0.15))

                    Button(action: { sendVolume("KEY_VOLDOWN", "Vol −") }) {
                        Image(systemName: "minus")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.plain)
                }
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
                        )
                )

                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Button(action: { sendKey("KEY_REWIND", "Rewind") }) {
                            Image(systemName: "backward.fill")
                                .font(.system(size: 11))
                                .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(RemoteButtonStyle(cornerRadius: 9))

                        Button(action: { sendKey("KEY_PLAY_PAUSE", "Play/Pause") }) {
                            Image(systemName: "playpause.fill")
                                .font(.system(size: 12))
                                .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(RemoteButtonStyle(cornerRadius: 9))

                        Button(action: { sendKey("KEY_FF", "Forward") }) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 11))
                                .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(RemoteButtonStyle(cornerRadius: 9))
                    }

                    HStack(spacing: 6) {
                        Button(action: { sendKey("KEY_CHUP", "Ch +") }) {
                            HStack(spacing: 3) {
                                Text("CH")
                                    .font(.system(size: 10, weight: .semibold))
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(RemoteButtonStyle(cornerRadius: 9))

                        Button(action: { sendKey("KEY_CHDOWN", "Ch −") }) {
                            HStack(spacing: 3) {
                                Text("CH")
                                    .font(.system(size: 10, weight: .semibold))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(RemoteButtonStyle(cornerRadius: 9))
                    }

                    Text(model.lastActionText.isEmpty
                         ? (model.placementMode == .desktopWidget ? "Desktop Widget • Drag to move" : "Arrows, Enter & Esc work here")
                         : model.lastActionText)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(model.lastActionText.isEmpty ? .secondary : .accentColor)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 16)
                }
            }
        }
        .padding(16)
        .frame(width: 248)
        .background(
            VisualEffectBlur()
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .preferredColorScheme(.dark)
    }

    private func inputButton(title: String, key: String) -> some View {
        Button(action: { sendKey(key, title) }) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(RemoteButtonStyle(cornerRadius: 8))
    }

    private func appButton(_ app: SamsungStreamingApp, tint: Color) -> some View {
        Button(action: { launchApp(app) }) {
            Text(app.displayName)
                .font(.system(size: 10, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(RemoteButtonStyle(fill: tint, activeFill: tint.opacity(1.6), cornerRadius: 8))
        .help("Launch \(app.displayName)")
    }

    private func iconButton(_ systemName: String, key: String, label: String) -> some View {
        Button(action: { sendKey(key, label) }) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(RemoteButtonStyle(cornerRadius: 10))
        .help(label)
    }

    private func dpadArrow(_ systemName: String, key: String, label: String) -> some View {
        Button(action: { sendKey(key, label) }) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
    }
}

struct VisualEffectBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Borderless frosted-glass panel supporting both Desktop Widget mode and Floating mode, plus keyboard navigation.
final class RemotePanel: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) == true {
            return
        }
        super.keyDown(with: event)
    }
}

final class RemoteWindowController: NSObject, NSWindowDelegate {
    private var panel: RemotePanel?
    let stateModel = RemoteStateModel()

    private let modeKey = "SamsungMonitor.RemoteMode"
    private let visibleKey = "SamsungMonitor.DesktopWidgetEnabled"
    private let originXKey = "SamsungMonitor.WidgetX"
    private let originYKey = "SamsungMonitor.WidgetY"

    var onSendKey: ((String) -> Void)?
    var onSendVolume: ((String) -> Void)?
    var onLaunchApp: ((SamsungStreamingApp) -> Void)?
    var onWake: (() -> Void)?
    var onReconnect: (() -> Void)?
    var onVisibilityChanged: ((Bool) -> Void)?

    override init() {
        super.init()
        if let raw = UserDefaults.standard.string(forKey: modeKey),
           let saved = RemotePlacementMode(rawValue: raw) {
            stateModel.placementMode = saved
        }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    var desktopWidgetEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: visibleKey) }
        set { UserDefaults.standard.set(newValue, forKey: visibleKey) }
    }

    func restoreIfEnabled() {
        if desktopWidgetEnabled {
            show(mode: .desktopWidget, activate: false)
        }
    }

    func toggleDesktopWidget() {
        if isVisible && stateModel.placementMode == .desktopWidget {
            hide()
            desktopWidgetEnabled = false
        } else {
            desktopWidgetEnabled = true
            show(mode: .desktopWidget, activate: false)
        }
    }

    func toggleFloatingRemote() {
        if isVisible && stateModel.placementMode == .floating {
            if desktopWidgetEnabled {
                // Return cleanly back to Desktop Widget if user keeps the widget enabled
                applyPlacementMode(.desktopWidget)
            } else {
                hide()
            }
        } else {
            show(mode: .floating, activate: true)
        }
    }

    func show(mode: RemotePlacementMode, activate: Bool) {
        if panel == nil {
            createPanel()
        }
        applyPlacementMode(mode)
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            panel?.makeKeyAndOrderFront(nil)
        } else {
            panel?.orderFrontRegardless()
        }
        onVisibilityChanged?(true)
    }

    func hide() {
        panel?.orderOut(nil)
        onVisibilityChanged?(false)
    }

    func windowDidMove(_ notification: Notification) {
        guard let origin = panel?.frame.origin else { return }
        UserDefaults.standard.set(Double(origin.x), forKey: originXKey)
        UserDefaults.standard.set(Double(origin.y), forKey: originYKey)
    }

    func windowWillClose(_ notification: Notification) {
        onVisibilityChanged?(false)
    }

    private func applyPlacementMode(_ mode: RemotePlacementMode) {
        stateModel.placementMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: modeKey)
        guard let panel = panel else { return }

        switch mode {
        case .desktopWidget:
            // Pin just above Desktop icons, beneath all normal app windows — just like macOS Desktop Widgets
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            panel.level = NSWindow.Level(rawValue: desktopLevel)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            panel.hidesOnDeactivate = false
            desktopWidgetEnabled = true
        case .floating:
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hidesOnDeactivate = false
        }
    }

    private func createPanel() {
        let contentView = SamsungRemoteView(
            model: stateModel,
            sendKey: { [weak self] key, label in
                self?.stateModel.flashAction(label)
                self?.onSendKey?(key)
            },
            sendVolume: { [weak self] key, label in
                self?.stateModel.flashAction(label)
                self?.onSendVolume?(key)
            },
            launchApp: { [weak self] app in
                self?.stateModel.flashAction("Opening \(app.displayName)")
                self?.onLaunchApp?(app)
            },
            onWake: { [weak self] in
                self?.onWake?()
            },
            onReconnect: { [weak self] in
                self?.onReconnect?()
            },
            onToggleMode: { [weak self] in
                guard let self = self else { return }
                let next: RemotePlacementMode = (self.stateModel.placementMode == .desktopWidget) ? .floating : .desktopWidget
                self.applyPlacementMode(next)
                if next == .floating {
                    NSApp.activate(ignoringOtherApps: true)
                    self.panel?.makeKeyAndOrderFront(nil)
                }
                self.stateModel.flashAction(next == .desktopWidget ? "Pinned to Desktop" : "Floating on Top")
            }
        )

        let hosting = NSHostingController(rootView: contentView)
        let panel = RemotePanel(
            contentRect: NSRect(x: 0, y: 0, width: 248, height: 462),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.contentViewController = hosting
        panel.delegate = self

        panel.onKeyDown = { [weak self] event in
            guard let self = self else { return false }
            switch event.keyCode {
            case 126:
                self.stateModel.flashAction("Up")
                self.onSendKey?("KEY_UP")
                return true
            case 125:
                self.stateModel.flashAction("Down")
                self.onSendKey?("KEY_DOWN")
                return true
            case 123:
                self.stateModel.flashAction("Left")
                self.onSendKey?("KEY_LEFT")
                return true
            case 124:
                self.stateModel.flashAction("Right")
                self.onSendKey?("KEY_RIGHT")
                return true
            case 36, 76:
                self.stateModel.flashAction("OK")
                self.onSendKey?("KEY_ENTER")
                return true
            case 53, 51:
                self.stateModel.flashAction("Back")
                self.onSendKey?("KEY_RETURN")
                return true
            case 49:
                self.stateModel.flashAction("Play/Pause")
                self.onSendKey?("KEY_PLAY_PAUSE")
                return true
            default:
                return false
            }
        }

        // Restore saved position or place neatly in top-right of Desktop
        if UserDefaults.standard.object(forKey: originXKey) != nil,
           UserDefaults.standard.object(forKey: originYKey) != nil {
            let x = UserDefaults.standard.double(forKey: originXKey)
            let y = UserDefaults.standard.double(forKey: originYKey)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let x = visible.maxX - 272
            let y = visible.maxY - 450
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.center()
        }

        self.panel = panel
    }
}
