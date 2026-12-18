import AppKit
import ServiceManagement

/// Transparent overlay on the status bar button that intercepts scroll wheel (volume up/down)
/// and middle-click / Option-click (mute), while passing normal clicks straight through to the menu.
final class StatusBarInteractionView: NSView {
    var onScrollUp: (() -> Void)?
    var onScrollDown: (() -> Void)?
    var onMuteClick: (() -> Void)?
    weak var statusButton: NSStatusBarButton?

    private var lastScrollTime: TimeInterval = 0
    private var accumulatedDelta: CGFloat = 0

    override func scrollWheel(with event: NSEvent) {
        if event.momentumPhase != [] { return }

        let dy = event.scrollingDeltaY
        guard abs(dy) > 0.1 else { return }

        let direction: CGFloat = event.isDirectionInvertedFromDevice ? -dy : dy
        accumulatedDelta += direction

        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 6.0 : 0.5
        let now = ProcessInfo.processInfo.systemUptime
        guard abs(accumulatedDelta) >= threshold, now - lastScrollTime >= 0.10 else { return }

        lastScrollTime = now
        if accumulatedDelta > 0 {
            onScrollUp?()
        } else {
            onScrollDown?()
        }
        accumulatedDelta = 0
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            onMuteClick?()
        } else {
            statusButton?.performClick(nil)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        onMuteClick?()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let client = SamsungDisplayClient()
    private let audioMonitor = AudioOutputMonitor()
    private let keyInterceptor = MediaKeyInterceptor()
    private let remoteController = RemoteWindowController()

    private var currentAudioOutput = AudioOutputInfo(name: "Unknown", transportType: 0)
    private var accessibilityPollTimer: Timer?

    private let enabledKey = "SamsungMonitor.Enabled"
    private let onlyHDMIKey = "SamsungMonitor.OnlyWhenHDMI"
    private let volumeStepKey = "SamsungMonitor.VolumeStep"
    private let autoSleepWakeKey = "SamsungMonitor.AutoSleepWake"

    private var isInterceptionEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            updateStatusIcon()
        }
    }

    private var onlyWhenHDMIActive: Bool {
        get {
            if UserDefaults.standard.object(forKey: onlyHDMIKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: onlyHDMIKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: onlyHDMIKey)
            updateStatusIcon()
        }
    }

    private var volumeStep: Int {
        get {
            let val = UserDefaults.standard.integer(forKey: volumeStepKey)
            return (1...3).contains(val) ? val : 1
        }
        set {
            UserDefaults.standard.set(max(1, min(newValue, 3)), forKey: volumeStepKey)
        }
    }

    private var autoSleepWakeEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: autoSleepWakeKey) }
        set { UserDefaults.standard.set(newValue, forKey: autoSleepWakeKey) }
    }

    private var isRoutingActive: Bool {
        guard isInterceptionEnabled, !client.monitorIP.isEmpty else { return false }
        return onlyWhenHDMIActive ? currentAudioOutput.isHDMIOrExternalDisplay : true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusIcon()
        setupStatusBarInteraction()

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        // Audio output tracking
        currentAudioOutput = audioMonitor.currentOutput()
        audioMonitor.onOutputChanged = { [weak self] info in
            self?.currentAudioOutput = info
            self?.syncConnectionToHardwareState()
            self?.updateStatusIcon()
        }
        audioMonitor.startObserving()

        // Display plug/unplug detection
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDisplayChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // Samsung display client callbacks
        client.onStateChanged = { [weak self] newState in
            guard let self = self else { return }
            self.updateStatusIcon()
            self.remoteController.stateModel.update(state: newState, hasMac: self.client.savedWifiMac != nil)
        }

        // Desktop Widget / Floating Remote callbacks (works even without HDMI)
        remoteController.onSendKey = { [weak self] key in
            self?.client.sendKey(key)
        }
        remoteController.onSendVolume = { [weak self] key in
            guard let self = self else { return }
            self.client.sendKey(key, repeatCount: self.volumeStep)
        }
        remoteController.onLaunchApp = { [weak self] app in
            self?.client.launchApp(app)
        }
        remoteController.onWake = { [weak self] in
            _ = self?.client.sendWakeOnLAN()
        }
        remoteController.onReconnect = { [weak self] in
            self?.client.connect(resetToken: false, allowAutoRediscover: true)
        }
        remoteController.onVisibilityChanged = { [weak self] _ in
            self?.syncConnectionToHardwareState()
        }
        remoteController.stateModel.update(state: client.state, hasMac: client.savedWifiMac != nil)

        // Media key interception
        keyInterceptor.shouldIntercept = { [weak self] in
            return self?.isRoutingActive ?? false
        }
        keyInterceptor.onMediaKey = { [weak self] key in
            guard let self = self else { return }
            switch key {
            case .volumeUp:   self.client.sendKey("KEY_VOLUP", repeatCount: self.volumeStep)
            case .volumeDown: self.client.sendKey("KEY_VOLDOWN", repeatCount: self.volumeStep)
            case .mute:       self.client.sendKey("KEY_MUTE")
            }
        }

        if !keyInterceptor.start() {
            startAccessibilityPolling()
        }

        // Mac sleep / wake observers
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        // Restore Desktop Remote Widget if user placed it on their Desktop
        remoteController.restoreIfEnabled()
        syncConnectionToHardwareState()
    }

    // MARK: - Custom URL Scheme Handler (for Native macOS WidgetKit Buttons)

    func application(_ application: NSApplication, open urls: [URL]) {
        let allowedKeys: Set<String> = [
            "KEY_VOLUP", "KEY_VOLDOWN", "KEY_MUTE", "KEY_POWER",
            "KEY_HDMI1", "KEY_HDMI2", "KEY_HOME", "KEY_RETURN",
            "KEY_PLAY_PAUSE", "KEY_UP", "KEY_DOWN", "KEY_LEFT", "KEY_RIGHT", "KEY_ENTER"
        ]

        for url in urls {
            guard url.scheme == "samsungmonitor",
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                continue
            }

            let action = url.host ?? ""
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            })

            switch action {
            case "key":
                if let code = query["code"], allowedKeys.contains(code) {
                    if code == "KEY_VOLUP" || code == "KEY_VOLDOWN" {
                        client.sendKey(code, repeatCount: volumeStep)
                    } else {
                        client.sendKey(code)
                    }
                }
            case "app":
                if let name = query["name"], let app = SamsungStreamingApp(rawValue: name.lowercased()) {
                    client.launchApp(app)
                }
            case "wake":
                _ = client.sendWakeOnLAN()
            case "open-remote":
                remoteController.show(mode: .floating, activate: true)
            default:
                break
            }
        }
    }

    private func setupStatusBarInteraction() {
        guard let button = statusItem.button else { return }
        let overlay = StatusBarInteractionView(frame: button.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.statusButton = button
        overlay.onScrollUp = { [weak self] in
            guard let self = self, !self.client.monitorIP.isEmpty else { return }
            self.client.sendKey("KEY_VOLUP", repeatCount: self.volumeStep)
        }
        overlay.onScrollDown = { [weak self] in
            guard let self = self, !self.client.monitorIP.isEmpty else { return }
            self.client.sendKey("KEY_VOLDOWN", repeatCount: self.volumeStep)
        }
        overlay.onMuteClick = { [weak self] in
            guard let self = self, !self.client.monitorIP.isEmpty else { return }
            self.client.sendKey("KEY_MUTE")
        }
        button.addSubview(overlay)
    }

    @objc private func handleDisplayChange() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self else { return }
            self.currentAudioOutput = self.audioMonitor.currentOutput()
            self.syncConnectionToHardwareState()
            self.updateStatusIcon()
        }
    }

    private func syncConnectionToHardwareState() {
        let shouldBeConnected = remoteController.isVisible ||
            (isInterceptionEnabled && (!onlyWhenHDMIActive || currentAudioOutput.isHDMIOrExternalDisplay))
        if shouldBeConnected {
            if !client.isConnectedOrConnecting {
                client.connect(resetToken: false, allowAutoRediscover: true)
            }
        } else if onlyWhenHDMIActive && !remoteController.isVisible {
            if client.isConnectedOrConnecting {
                client.disconnect(updateState: true)
            }
        }
    }

    @objc private func handleSystemSleep() {
        guard autoSleepWakeEnabled, !client.monitorIP.isEmpty else { return }
        if !onlyWhenHDMIActive || currentAudioOutput.isHDMIOrExternalDisplay {
            client.sendKey("KEY_POWER")
        }
    }

    @objc private func handleSystemWake() {
        if autoSleepWakeEnabled && !client.monitorIP.isEmpty {
            _ = client.sendWakeOnLAN()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self else { return }
            self.currentAudioOutput = self.audioMonitor.currentOutput()
            self.syncConnectionToHardwareState()
            self.updateStatusIcon()
        }
    }

    private func startAccessibilityPolling() {
        accessibilityPollTimer?.invalidate()
        accessibilityPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] timer in
            guard let self = self else { return }
            if self.keyInterceptor.start() {
                timer.invalidate()
                self.accessibilityPollTimer = nil
                self.updateStatusIcon()
            }
        }
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let symbolName: String
        let alpha: CGFloat

        if !MediaKeyInterceptor.isAccessibilityGranted(prompt: false) {
            symbolName = "speaker.badge.exclamationmark"
            alpha = 1.0
        } else if !isRoutingActive && !remoteController.isVisible {
            symbolName = "speaker.wave.2"
            alpha = 0.45
        } else {
            switch client.state {
            case .connected:
                symbolName = "speaker.wave.2.fill"
                alpha = 1.0
            case .connecting, .waitingForAllow:
                symbolName = "speaker.wave.1"
                alpha = 0.85
            case .unconfigured, .disconnected:
                symbolName = "speaker.slash"
                alpha = 0.65
            }
        }

        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Samsung Monitor")
        image?.isTemplate = true
        button.image = image
        button.alphaValue = alpha
        button.toolTip = "Samsung Monitor — Scroll to adjust volume, Option-click to mute"
    }

    // MARK: - Menu Construction

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // 1. Connection status
        let statusTitle: String
        switch client.state {
        case .unconfigured:
            statusTitle = "Monitor: Not configured"
        case .connecting:
            statusTitle = "Monitor: Connecting (\(client.monitorIP))..."
        case .waitingForAllow:
            statusTitle = "Monitor: Click 'Allow' on TV screen..."
        case .connected(let name):
            let label = SamsungDisplayClient.cleanDisplayName(name ?? "Samsung Display")
            statusTitle = "\(label) • Connected (\(client.monitorIP))"
        case .disconnected(let reason):
            if let reason = reason, !reason.isEmpty {
                statusTitle = "Disconnected (\(reason))"
            } else {
                statusTitle = "Disconnected (\(client.monitorIP))"
            }
        }
        let statusMenuItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        // 2. Audio output status
        let routeTag = isRoutingActive ? "Active" : "Pass-through"
        let audioTitle = "Audio: \(currentAudioOutput.name) (\(currentAudioOutput.transportLabel)) • \(routeTag)"
        let audioItem = NSMenuItem(title: audioTitle, action: nil, keyEquivalent: "")
        audioItem.isEnabled = false
        menu.addItem(audioItem)

        // Accessibility warning if needed
        if !MediaKeyInterceptor.isAccessibilityGranted(prompt: false) {
            menu.addItem(.separator())
            let axItem = NSMenuItem(
                title: "⚠ Grant Accessibility Permission (for Volume Keys)...",
                action: #selector(requestAccessibilityPermission),
                keyEquivalent: ""
            )
            axItem.target = self
            menu.addItem(axItem)
        }

        menu.addItem(.separator())

        // 3. Desktop Remote Widget & Floating Remote
        let hasIP = !client.monitorIP.isEmpty
        let desktopWidgetItem = NSMenuItem(
            title: "Desktop Remote Widget",
            action: #selector(toggleDesktopWidget),
            keyEquivalent: "w"
        )
        desktopWidgetItem.target = self
        desktopWidgetItem.state = (remoteController.isVisible && remoteController.stateModel.placementMode == .desktopWidget) ? .on : .off
        menu.addItem(desktopWidgetItem)

        let floatingTitle = (remoteController.isVisible && remoteController.stateModel.placementMode == .floating)
            ? "Hide Floating Remote"
            : "Open Floating Remote..."
        let floatingItem = NSMenuItem(title: floatingTitle, action: #selector(toggleFloatingRemote), keyEquivalent: "r")
        floatingItem.target = self
        menu.addItem(floatingItem)

        menu.addItem(.separator())

        let volUp = NSMenuItem(title: "Volume Up", action: #selector(sendVolUp), keyEquivalent: "")
        volUp.target = self
        volUp.isEnabled = hasIP
        menu.addItem(volUp)

        let volDown = NSMenuItem(title: "Volume Down", action: #selector(sendVolDown), keyEquivalent: "")
        volDown.target = self
        volDown.isEnabled = hasIP
        menu.addItem(volDown)

        let mute = NSMenuItem(title: "Mute / Unmute", action: #selector(sendMute), keyEquivalent: "")
        mute.target = self
        mute.isEnabled = hasIP
        menu.addItem(mute)

        let remoteMenu = NSMenu()
        let hdmi1Item = NSMenuItem(title: "Switch to HDMI 1", action: #selector(sendHDMI1), keyEquivalent: "")
        hdmi1Item.target = self
        hdmi1Item.isEnabled = hasIP
        remoteMenu.addItem(hdmi1Item)

        let hdmi2Item = NSMenuItem(title: "Switch to HDMI 2", action: #selector(sendHDMI2), keyEquivalent: "")
        hdmi2Item.target = self
        hdmi2Item.isEnabled = hasIP
        remoteMenu.addItem(hdmi2Item)

        remoteMenu.addItem(.separator())

        let netflixItem = NSMenuItem(title: "Launch Netflix", action: #selector(launchNetflix), keyEquivalent: "")
        netflixItem.target = self
        netflixItem.isEnabled = hasIP
        remoteMenu.addItem(netflixItem)

        let youtubeItem = NSMenuItem(title: "Launch YouTube", action: #selector(launchYouTube), keyEquivalent: "")
        youtubeItem.target = self
        youtubeItem.isEnabled = hasIP
        remoteMenu.addItem(youtubeItem)

        let primeItem = NSMenuItem(title: "Launch Prime Video", action: #selector(launchPrime), keyEquivalent: "")
        primeItem.target = self
        primeItem.isEnabled = hasIP
        remoteMenu.addItem(primeItem)

        let hotstarItem = NSMenuItem(title: "Launch Hotstar", action: #selector(launchHotstar), keyEquivalent: "")
        hotstarItem.target = self
        hotstarItem.isEnabled = hasIP
        remoteMenu.addItem(hotstarItem)

        remoteMenu.addItem(.separator())

        let powerItem = NSMenuItem(title: "Power / Standby", action: #selector(sendPower), keyEquivalent: "")
        powerItem.target = self
        powerItem.isEnabled = hasIP
        remoteMenu.addItem(powerItem)

        let wakeItem = NSMenuItem(title: "Wake Monitor (Wake-on-LAN)", action: #selector(sendWake), keyEquivalent: "")
        wakeItem.target = self
        wakeItem.isEnabled = (client.savedWifiMac != nil)
        remoteMenu.addItem(wakeItem)

        remoteMenu.addItem(.separator())

        let homeItem = NSMenuItem(title: "Smart Hub (Home)", action: #selector(sendHome), keyEquivalent: "")
        homeItem.target = self
        homeItem.isEnabled = hasIP
        remoteMenu.addItem(homeItem)

        let backItem = NSMenuItem(title: "Back", action: #selector(sendBack), keyEquivalent: "")
        backItem.target = self
        backItem.isEnabled = hasIP
        remoteMenu.addItem(backItem)

        let remoteParent = NSMenuItem(title: "Quick Remote Actions", action: nil, keyEquivalent: "")
        remoteParent.submenu = remoteMenu
        menu.addItem(remoteParent)

        menu.addItem(.separator())

        // 4. Behavior Toggles
        let interceptItem = NSMenuItem(
            title: "Control Display with Mac Volume Keys",
            action: #selector(toggleInterception),
            keyEquivalent: ""
        )
        interceptItem.target = self
        interceptItem.state = isInterceptionEnabled ? .on : .off
        menu.addItem(interceptItem)

        let hdmiOnlyItem = NSMenuItem(
            title: "Only When HDMI / Samsung Audio Selected",
            action: #selector(toggleHDMIOnly),
            keyEquivalent: ""
        )
        hdmiOnlyItem.target = self
        hdmiOnlyItem.state = onlyWhenHDMIActive ? .on : .off
        menu.addItem(hdmiOnlyItem)

        let stepMenu = NSMenu()
        for step in [1, 2, 3] {
            let label = step == 1 ? "1x (Fine)" : (step == 2 ? "2x (Balanced)" : "3x (Fast)")
            let item = NSMenuItem(title: label, action: #selector(selectVolumeStep(_:)), keyEquivalent: "")
            item.target = self
            item.tag = step
            item.state = (volumeStep == step) ? .on : .off
            stepMenu.addItem(item)
        }
        let stepParent = NSMenuItem(title: "Volume Step (\(volumeStep)x)", action: nil, keyEquivalent: "")
        stepParent.submenu = stepMenu
        menu.addItem(stepParent)

        let sleepWakeItem = NSMenuItem(
            title: "Auto Sleep & Wake Display with Mac",
            action: #selector(toggleAutoSleepWake),
            keyEquivalent: ""
        )
        sleepWakeItem.target = self
        sleepWakeItem.state = autoSleepWakeEnabled ? .on : .off
        menu.addItem(sleepWakeItem)

        let launchItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchItem.target = self
        launchItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(launchItem)

        menu.addItem(.separator())

        // 5. Setup & Advanced submenu
        let advMenu = NSMenu()
        let discoverItem = NSMenuItem(title: "Auto-Discover Samsung Display...", action: #selector(autoDiscoverMonitor), keyEquivalent: "")
        discoverItem.target = self
        advMenu.addItem(discoverItem)

        let setIPTitle = hasIP ? "Set Monitor IP (\(client.monitorIP))..." : "Set Monitor IP..."
        let setIPItem = NSMenuItem(title: setIPTitle, action: #selector(promptForIP), keyEquivalent: "")
        setIPItem.target = self
        advMenu.addItem(setIPItem)

        if hasIP {
            let reconnectItem = NSMenuItem(title: "Reconnect", action: #selector(reconnectMonitor), keyEquivalent: "")
            reconnectItem.target = self
            advMenu.addItem(reconnectItem)

            let pairItem = NSMenuItem(title: "Re-Pair (Reset Token)", action: #selector(rePairMonitor), keyEquivalent: "")
            pairItem.target = self
            advMenu.addItem(pairItem)
        }

        advMenu.addItem(.separator())

        let resetItem = NSMenuItem(title: "Reset Saved Settings...", action: #selector(resetSettings), keyEquivalent: "")
        resetItem.target = self
        advMenu.addItem(resetItem)

        let uninstallItem = NSMenuItem(title: "Uninstall Samsung Monitor...", action: #selector(uninstallApp), keyEquivalent: "")
        uninstallItem.target = self
        advMenu.addItem(uninstallItem)

        let advParent = NSMenuItem(title: "Setup & Advanced", action: nil, keyEquivalent: "")
        advParent.submenu = advMenu
        menu.addItem(advParent)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Samsung Monitor", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Actions

    @objc private func toggleDesktopWidget() {
        remoteController.toggleDesktopWidget()
    }

    @objc private func toggleFloatingRemote() {
        remoteController.toggleFloatingRemote()
    }

    @objc private func sendVolUp() { client.sendKey("KEY_VOLUP", repeatCount: volumeStep) }
    @objc private func sendVolDown() { client.sendKey("KEY_VOLDOWN", repeatCount: volumeStep) }
    @objc private func sendMute() { client.sendKey("KEY_MUTE") }
    @objc private func sendPower() { client.sendKey("KEY_POWER") }
    @objc private func sendWake() { _ = client.sendWakeOnLAN() }
    @objc private func sendHDMI1() { client.sendKey("KEY_HDMI1") }
    @objc private func sendHDMI2() { client.sendKey("KEY_HDMI2") }
    @objc private func launchNetflix() { client.launchApp(.netflix) }
    @objc private func launchYouTube() { client.launchApp(.youtube) }
    @objc private func launchPrime() { client.launchApp(.prime) }
    @objc private func launchHotstar() { client.launchApp(.hotstar) }
    @objc private func sendHome() { client.sendKey("KEY_HOME") }
    @objc private func sendBack() { client.sendKey("KEY_RETURN") }

    @objc private func toggleInterception() {
        isInterceptionEnabled.toggle()
        syncConnectionToHardwareState()
    }

    @objc private func toggleHDMIOnly() {
        onlyWhenHDMIActive.toggle()
        syncConnectionToHardwareState()
    }

    @objc private func selectVolumeStep(_ sender: NSMenuItem) {
        volumeStep = sender.tag
    }

    @objc private func toggleAutoSleepWake() {
        autoSleepWakeEnabled.toggle()
    }

    @objc private func reconnectMonitor() {
        client.connect(resetToken: false)
    }

    @objc private func rePairMonitor() {
        client.connect(resetToken: true)
    }

    @objc private func requestAccessibilityPermission() {
        _ = MediaKeyInterceptor.isAccessibilityGranted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startAccessibilityPolling()
    }

    @objc private func autoDiscoverMonitor() {
        client.discoverMonitors { [weak self] devices in
            guard let self = self else { return }
            NSApp.activate(ignoringOtherApps: true)

            if devices.isEmpty {
                let alert = NSAlert()
                alert.messageText = "No Samsung Display Found"
                alert.informativeText = "Make sure your Samsung Monitor or TV is turned on and connected to the same Wi-Fi network as your Mac.\n\nYou can also enter the IP manually from Settings → General → Network → Network Status."
                alert.addButton(withTitle: "Enter IP Manually")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() == .alertFirstButtonReturn {
                    self.promptForIP()
                }
                return
            }

            if devices.count == 1, let device = devices.first {
                self.client.monitorIP = device.ip
                self.client.savedDeviceName = device.name
                self.client.savedDeviceId = device.deviceId
                self.client.savedWifiMac = device.wifiMac
                self.client.connect()

                let alert = NSAlert()
                alert.messageText = "Found \(device.name)"
                alert.informativeText = "Connecting to \(device.ip).\n\nIf a prompt appears on your Samsung display, click 'Allow' with your remote to finish pairing."
                alert.addButton(withTitle: "OK")
                alert.runModal()
            } else {
                let alert = NSAlert()
                alert.messageText = "Select Your Samsung Display"
                alert.informativeText = "Multiple Samsung displays were found on your network:"
                let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26))
                for d in devices {
                    popup.addItem(withTitle: "\(d.name) (\(d.ip))")
                }
                alert.accessoryView = popup
                alert.addButton(withTitle: "Connect")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() == .alertFirstButtonReturn {
                    let chosen = devices[popup.indexOfSelectedItem]
                    self.client.monitorIP = chosen.ip
                    self.client.savedDeviceName = chosen.name
                    self.client.savedDeviceId = chosen.deviceId
                    self.client.savedWifiMac = chosen.wifiMac
                    self.client.connect()
                }
            }
        }
    }

    @objc private func promptForIP() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Samsung Display IP Address"
        alert.informativeText = "Find this on your Samsung Monitor/TV under:\nSettings → General → Network → Network Status"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        input.placeholderString = "e.g. 192.168.1.42"
        input.stringValue = client.monitorIP
        alert.accessoryView = input
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")

        alert.window.initialFirstResponder = input
        if alert.runModal() == .alertFirstButtonReturn {
            let ip = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !ip.isEmpty {
                guard SamsungDisplayClient.isPrivateLocalIPv4(ip) else {
                    let err = NSAlert()
                    err.messageText = "Invalid Local IP Address"
                    err.informativeText = "For security, Samsung Monitor only connects to local network IPv4 addresses (e.g. 192.168.x.x, 10.x.x.x, or 172.16.x.x)."
                    err.runModal()
                    return
                }
                client.monitorIP = ip
                client.connect(resetToken: false)
            }
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Launch at Login"
            alert.informativeText = "Could not update login item: \(error.localizedDescription)"
            alert.runModal()
        }
    }

    @objc private func resetSettings() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Reset Saved Settings?"
        alert.informativeText = "This will clear the saved monitor IP, pairing token, and preferences."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            client.resetAllSettings()
            UserDefaults.standard.removeObject(forKey: enabledKey)
            UserDefaults.standard.removeObject(forKey: onlyHDMIKey)
            UserDefaults.standard.removeObject(forKey: volumeStepKey)
            UserDefaults.standard.removeObject(forKey: autoSleepWakeKey)
            updateStatusIcon()
        }
    }

    @objc private func uninstallApp() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Uninstall Samsung Monitor?"
        alert.alertStyle = .warning
        alert.informativeText = "This will:\n• Disable Launch at Login\n• Clear saved preferences & Accessibility permission\n• Move SamsungMonitor.app to the Trash and quit"
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        client.disconnect(updateState: false)
        try? SMAppService.mainApp.unregister()

        if let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            proc.arguments = ["reset", "Accessibility", bundleID]
            try? proc.run()
            proc.waitUntilExit()
        }

        let appURL = Bundle.main.bundleURL
        NSWorkspace.shared.recycle([appURL]) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

    @objc private func quitApp() {
        client.disconnect(updateState: false)
        NSApp.terminate(nil)
    }
}
