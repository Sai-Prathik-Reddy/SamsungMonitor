import AppKit
import SwiftUI

final class RemoteStateModel: ObservableObject {
    @Published var connectionLabel: String = "Disconnected"
    @Published var isConnected: Bool = false
    @Published var isConnecting: Bool = false
    @Published var isPinnedOnTop: Bool = true
    @Published var canWake: Bool = false
    @Published var lastActionText: String = ""

    private var clearTimer: Timer?

    func update(state: SamsungConnectionState, hasMac: Bool) {
        self.canWake = hasMac
        switch state {
        case .connected(let name):
            self.isConnected = true
            self.isConnecting = false
            self.connectionLabel = SamsungM7Client.shortRemoteName(from: name)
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
    let onWake: () -> Void
    let onReconnect: () -> Void
    let onTogglePin: (Bool) -> Void

    var body: some View {
        VStack(spacing: 14) {
            // Header: Status + Pin + Wake + Power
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
                .help("Click to reconnect")

                Spacer()

                // Pin on top toggle
                Button(action: {
                    model.isPinnedOnTop.toggle()
                    onTogglePin(model.isPinnedOnTop)
                }) {
                    Image(systemName: model.isPinnedOnTop ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(model.isPinnedOnTop ? .accentColor : .secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(RemoteButtonStyle(cornerRadius: 8))
                .help(model.isPinnedOnTop ? "Pinned on top (click to unpin)" : "Pin window on top")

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

            // Direct Input Row: HDMI 1 | HDMI 2 | Source
            HStack(spacing: 8) {
                inputButton(title: "HDMI 1", key: "KEY_HDMI1")
                inputButton(title: "HDMI 2", key: "KEY_HDMI2")
                inputButton(title: "Source", key: "KEY_SOURCE")
            }

            // Circular D-Pad Navigation
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        Circle().stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .frame(width: 158, height: 158)

                // Up
                dpadArrow("chevron.up", key: "KEY_UP", label: "Up")
                    .offset(y: -54)
                // Down
                dpadArrow("chevron.down", key: "KEY_DOWN", label: "Down")
                    .offset(y: 54)
                // Left
                dpadArrow("chevron.left", key: "KEY_LEFT", label: "Left")
                    .offset(x: -54)
                // Right
                dpadArrow("chevron.right", key: "KEY_RIGHT", label: "Right")
                    .offset(x: 54)

                // Center OK button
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
                // Volume Pill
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

                // Media Playback + Channel Pill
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

                    // Action feedback footer
                    Text(model.lastActionText.isEmpty ? "Arrow keys, Enter & Esc work here" : model.lastActionText)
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
                .ignoresSafeArea()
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

/// Floating remote panel that also supports keyboard navigation (Arrows, Enter, Esc, Space) when focused.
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

    var onSendKey: ((String) -> Void)?
    var onSendVolume: ((String) -> Void)?
    var onWake: (() -> Void)?
    var onReconnect: (() -> Void)?
    var onVisibilityChanged: ((Bool) -> Void)?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle() {
        if isVisible {
            panel?.orderOut(nil)
            onVisibilityChanged?(false)
        } else {
            show()
        }
    }

    func show() {
        if panel == nil {
            createPanel()
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
        onVisibilityChanged?(true)
    }

    func windowWillClose(_ notification: Notification) {
        onVisibilityChanged?(false)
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
            onWake: { [weak self] in
                self?.onWake?()
            },
            onReconnect: { [weak self] in
                self?.onReconnect?()
            },
            onTogglePin: { [weak self] pinned in
                self?.panel?.level = pinned ? .floating : .normal
            }
        )

        let hosting = NSHostingController(rootView: contentView)
        let panel = RemotePanel(
            contentRect: NSRect(x: 0, y: 0, width: 248, height: 430),
            styleMask: [.titled, .closable, .fullSizeContentView, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Samsung M7 Remote"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.level = stateModel.isPinnedOnTop ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentViewController = hosting
        panel.delegate = self

        // Keyboard shortcuts when the Remote window is focused
        panel.onKeyDown = { [weak self] event in
            guard let self = self else { return false }
            switch event.keyCode {
            case 126: // Up arrow
                self.stateModel.flashAction("Up")
                self.onSendKey?("KEY_UP")
                return true
            case 125: // Down arrow
                self.stateModel.flashAction("Down")
                self.onSendKey?("KEY_DOWN")
                return true
            case 123: // Left arrow
                self.stateModel.flashAction("Left")
                self.onSendKey?("KEY_LEFT")
                return true
            case 124: // Right arrow
                self.stateModel.flashAction("Right")
                self.onSendKey?("KEY_RIGHT")
                return true
            case 36, 76: // Return / Enter
                self.stateModel.flashAction("OK")
                self.onSendKey?("KEY_ENTER")
                return true
            case 53, 51: // Esc / Delete -> Back
                self.stateModel.flashAction("Back")
                self.onSendKey?("KEY_RETURN")
                return true
            case 49: // Space -> Play/Pause
                self.stateModel.flashAction("Play/Pause")
                self.onSendKey?("KEY_PLAY_PAUSE")
                return true
            default:
                return false
            }
        }

        // Position near top-right of main screen (under the menu bar)
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let x = visible.maxX - 270
            let y = visible.maxY - 460
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.center()
        }

        self.panel = panel
    }
}
