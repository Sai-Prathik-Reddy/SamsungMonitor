import Foundation
import Darwin

enum SamsungStreamingApp: String, CaseIterable {
    case netflix
    case youtube
    case prime
    case hotstar

    var displayName: String {
        switch self {
        case .netflix: return "Netflix"
        case .youtube: return "YouTube"
        case .prime: return "Prime"
        case .hotstar: return "Hotstar"
        }
    }

    /// Samsung Tizen App IDs (newest 2020+ IDs first, with legacy/package fallbacks)
    var candidateAppIds: [String] {
        switch self {
        case .netflix:
            return ["3201907018807", "11101200001", "org.tizen.netflixapp"]
        case .youtube:
            return ["111299001912", "9Ur5IzDKqV.TizenYouTube"]
        case .prime:
            return ["3201910019365", "3201512006785", "org.tizen.primevideo"]
        case .hotstar:
            return ["3202204027038", "3202009021709", "3201901017640", "MCmYXNxgcu.DisneyPlus"]
        }
    }
}

enum SamsungConnectionState: Equatable {
    case unconfigured
    case connecting
    case waitingForAllow
    case connected(deviceName: String?)
    case disconnected(reason: String?)
}

struct DiscoveredSamsungDevice {
    let ip: String
    let name: String
    let model: String
    let deviceId: String?
    let wifiMac: String?
}

final class SamsungDisplayClient: NSObject, URLSessionDelegate, URLSessionWebSocketDelegate {
    private let clientNameBase64 = Data("SamsungMonitor".utf8).base64EncodedString()
    private let ipKey = "SamsungMonitor.MonitorIP"
    private let tokenKey = "SamsungMonitor.AuthToken"
    private let nameKey = "SamsungMonitor.MonitorName"
    private let deviceIdKey = "SamsungMonitor.DeviceID"
    private let macKey = "SamsungMonitor.WifiMac"

    private var session: URLSession!
    private var webSocketTask: URLSessionWebSocketTask?
    private var pingTimer: Timer?
    private var pendingKeys: [String] = []
    private var isSocketReady = false
    private var isAutoRecovering = false
    private var lastAutoDiscoveryTime: Date = .distantPast

    var onStateChanged: ((SamsungConnectionState) -> Void)?

    private(set) var state: SamsungConnectionState = .unconfigured {
        didSet {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.onStateChanged?(self.state)
            }
        }
    }

    var isConnectedOrConnecting: Bool {
        switch state {
        case .connected, .connecting, .waitingForAllow:
            return true
        case .unconfigured, .disconnected:
            return false
        }
    }

    var monitorIP: String {
        get { UserDefaults.standard.string(forKey: ipKey) ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != monitorIP {
                UserDefaults.standard.removeObject(forKey: tokenKey)
                UserDefaults.standard.removeObject(forKey: nameKey)
                UserDefaults.standard.removeObject(forKey: deviceIdKey)
                UserDefaults.standard.removeObject(forKey: macKey)
            }
            UserDefaults.standard.set(trimmed, forKey: ipKey)
        }
    }

    func updateIPKeepingToken(_ newIP: String) {
        let trimmed = newIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UserDefaults.standard.set(trimmed, forKey: ipKey)
    }

    var savedToken: String? {
        get { UserDefaults.standard.string(forKey: tokenKey) }
        set {
            if let value = newValue, !value.isEmpty {
                UserDefaults.standard.set(value, forKey: tokenKey)
            } else {
                UserDefaults.standard.removeObject(forKey: tokenKey)
            }
        }
    }

    var savedDeviceName: String? {
        get { UserDefaults.standard.string(forKey: nameKey) }
        set {
            if let value = newValue, !value.isEmpty {
                UserDefaults.standard.set(value, forKey: nameKey)
            } else {
                UserDefaults.standard.removeObject(forKey: nameKey)
            }
        }
    }

    var savedDeviceId: String? {
        get { UserDefaults.standard.string(forKey: deviceIdKey) }
        set {
            if let value = newValue, !value.isEmpty {
                UserDefaults.standard.set(value, forKey: deviceIdKey)
            } else {
                UserDefaults.standard.removeObject(forKey: deviceIdKey)
            }
        }
    }

    var savedWifiMac: String? {
        get { UserDefaults.standard.string(forKey: macKey) }
        set {
            if let value = newValue, !value.isEmpty {
                UserDefaults.standard.set(value, forKey: macKey)
            } else {
                UserDefaults.standard.removeObject(forKey: macKey)
            }
        }
    }

    // MARK: - Validation & Display Name Cleanup

    /// Ensures we only ever connect to RFC1918 / link-local private IPv4 addresses on the local LAN.
    static func isPrivateLocalIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let octets = parts.compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else { return false }

        // 10.0.0.0/8
        if octets[0] == 10 { return true }
        // 172.16.0.0/12
        if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
        // 192.168.0.0/16
        if octets[0] == 192 && octets[1] == 168 { return true }
        // 169.254.0.0/16 (link-local)
        if octets[0] == 169 && octets[1] == 254 { return true }
        return false
    }

    /// Decodes HTML entities returned by Samsung's Tizen API (e.g. &apos;, &quot;) and cleans prefixes.
    static func cleanDisplayName(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip common Samsung prefixes like "[TV] " or "[Monitor] "
        for prefix in ["[TV] ", "[Monitor] "] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
            }
        }
        return s.isEmpty ? "Samsung Display" : s
    }

    /// Compact label for the Remote header (e.g., "M7", "M8", "M5", or clean short model name).
    static func shortRemoteName(from raw: String?) -> String {
        guard let raw = raw, !raw.isEmpty else { return "Samsung Monitor" }
        let clean = cleanDisplayName(raw)
        let upper = clean.uppercased()
        for series in ["M9", "M8", "M7", "M5"] {
            if upper.contains("SMART MONITOR \(series)") || upper.hasSuffix(" \(series)") || upper.contains(" \(series) ") {
                return series
            }
        }
        if let range = clean.range(of: "'s ") {
            let trimmed = String(clean[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return clean
    }

    override init() {
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 5
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func resetAllSettings() {
        disconnect(updateState: false)
        UserDefaults.standard.removeObject(forKey: ipKey)
        UserDefaults.standard.removeObject(forKey: tokenKey)
        UserDefaults.standard.removeObject(forKey: nameKey)
        UserDefaults.standard.removeObject(forKey: deviceIdKey)
        UserDefaults.standard.removeObject(forKey: macKey)
        state = .unconfigured
    }

    func connect(resetToken: Bool = false, allowAutoRediscover: Bool = true) {
        let ip = monitorIP
        guard !ip.isEmpty else {
            state = .unconfigured
            if allowAutoRediscover {
                attemptSilentAutoRediscover()
            }
            return
        }

        guard SamsungDisplayClient.isPrivateLocalIPv4(ip) else {
            state = .disconnected(reason: "Only local LAN IPs allowed")
            return
        }

        if resetToken {
            savedToken = nil
        }

        disconnect(updateState: false)
        state = .connecting
        isSocketReady = false

        var urlString = "wss://\(ip):8002/api/v2/channels/samsung.remote.control?name=\(clientNameBase64)"
        if let token = savedToken, !token.isEmpty {
            urlString += "&token=\(token)"
        }

        guard let url = URL(string: urlString) else {
            state = .disconnected(reason: "Invalid IP address")
            return
        }

        fetchDeviceInfo(ip: ip)

        let task = session.webSocketTask(with: url)
        self.webSocketTask = task
        task.resume()
        receiveNextMessage(allowAutoRediscover: allowAutoRediscover)

        if savedToken == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self = self else { return }
                if case .connecting = self.state {
                    self.state = .waitingForAllow
                }
            }
        }
    }

    func disconnect(updateState: Bool = true) {
        pingTimer?.invalidate()
        pingTimer = nil
        isSocketReady = false
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        if updateState {
            state = monitorIP.isEmpty ? .unconfigured : .disconnected(reason: nil)
        }
    }

    func sendKey(_ key: String, repeatCount: Int = 1) {
        let count = max(1, min(repeatCount, 5))
        for i in 0..<count {
            if i == 0 {
                enqueueOrSendKey(key)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.05) { [weak self] in
                    self?.enqueueOrSendKey(key)
                }
            }
        }
    }

    private func enqueueOrSendKey(_ key: String) {
        if monitorIP.isEmpty {
            pendingKeys.append(key)
            attemptSilentAutoRediscover()
            return
        }

        if !isSocketReady || webSocketTask == nil {
            pendingKeys.append(key)
            if pendingKeys.count > 6 {
                pendingKeys.removeFirst(pendingKeys.count - 6)
            }
            if case .connecting = state { return }
            if case .waitingForAllow = state { return }
            connect(allowAutoRediscover: true)
            return
        }

        sendKeyImmediate(key)
    }

    private func sendKeyImmediate(_ key: String) {
        let payload: [String: Any] = [
            "method": "ms.remote.control",
            "params": [
                "Cmd": "Click",
                "DataOfCmd": key,
                "Option": "false",
                "TypeOfRemote": "SendRemoteKey"
            ]
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else {
            return
        }

        webSocketTask?.send(.string(text)) { [weak self] error in
            if let error = error {
                self?.isSocketReady = false
                self?.state = .disconnected(reason: error.localizedDescription)
            }
        }
    }

    private func flushPendingKeys() {
        let keys = pendingKeys
        pendingKeys.removeAll()
        for (idx, key) in keys.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.05) { [weak self] in
                self?.sendKeyImmediate(key)
            }
        }
    }

    // MARK: - Launch Streaming Apps (Netflix, YouTube, Prime, Hotstar)

    func launchApp(_ app: SamsungStreamingApp) {
        let ip = monitorIP
        guard !ip.isEmpty, SamsungDisplayClient.isPrivateLocalIPv4(ip) else { return }
        tryLaunchAppREST(ip: ip, candidates: app.candidateAppIds, index: 0)
    }

    private func tryLaunchAppREST(ip: String, candidates: [String], index: Int) {
        guard index < candidates.count else {
            // Fallback: try launching primary app ID via WebSocket
            if let primary = candidates.first {
                sendWebSocketAppLaunch(appId: primary)
            }
            return
        }

        let appId = candidates[index]
        guard let url = URL(string: "http://\(ip):8001/api/v2/applications/\(appId)") else {
            tryLaunchAppREST(ip: ip, candidates: candidates, index: index + 1)
            return
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 2.5

        session.dataTask(with: req) { [weak self] _, response, error in
            if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), error == nil {
                return
            }
            // Try next candidate ID
            self?.tryLaunchAppREST(ip: ip, candidates: candidates, index: index + 1)
        }.resume()
    }

    private func sendWebSocketAppLaunch(appId: String) {
        let payload: [String: Any] = [
            "method": "ms.channel.emit",
            "params": [
                "event": "ed.apps.launch",
                "to": "host",
                "data": [
                    "appId": appId,
                    "action_type": "DEEP_LINK"
                ]
            ]
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else {
            return
        }

        if !isSocketReady || webSocketTask == nil {
            connect(allowAutoRediscover: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.webSocketTask?.send(.string(text)) { _ in }
            }
        } else {
            webSocketTask?.send(.string(text)) { _ in }
        }
    }

    // MARK: - Wake-on-LAN

    @discardableResult
    func sendWakeOnLAN() -> Bool {
        guard let macString = savedWifiMac else { return false }
        let parts = macString.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard parts.count == 6 else { return false }

        // Magic packet: 6 x 0xFF + 16 x MAC
        var packet = [UInt8](repeating: 0xFF, count: 6)
        for _ in 0..<16 {
            packet.append(contentsOf: parts)
        }

        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return false }
        defer { close(sock) }

        var broadcast: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))

        var targets = ["255.255.255.255"]
        // Also try subnet broadcast (e.g., 192.168.1.255)
        let ipOctets = monitorIP.split(separator: ".")
        if ipOctets.count == 4 {
            targets.append("\(ipOctets[0]).\(ipOctets[1]).\(ipOctets[2]).255")
        }

        var sentAny = false
        for target in targets {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = UInt16(9).bigEndian
            if inet_pton(AF_INET, target, &addr.sin_addr) == 1 {
                let res = packet.withUnsafeBytes { bufPtr in
                    withUnsafePointer(to: &addr) { addrPtr in
                        addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                            sendto(sock, bufPtr.baseAddress, packet.count, 0, sockAddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
                if res > 0 { sentAny = true }
            }
        }
        return sentAny
    }

    // MARK: - WebSocket Receiving & Auto-Recovery

    private func receiveNextMessage(allowAutoRediscover: Bool) {
        webSocketTask?.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handleServerMessage(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.handleServerMessage(text)
                    }
                @unknown default:
                    break
                }
                self.receiveNextMessage(allowAutoRediscover: allowAutoRediscover)

            case .failure(let error):
                let wasReady = self.isSocketReady
                self.isSocketReady = false
                DispatchQueue.main.async {
                    self.pingTimer?.invalidate()
                    self.pingTimer = nil
                }
                if self.webSocketTask != nil {
                    self.state = .disconnected(reason: error.localizedDescription)
                    if !wasReady && allowAutoRediscover {
                        self.attemptSilentAutoRediscover()
                    }
                }
            }
        }
    }

    private func attemptSilentAutoRediscover() {
        let now = Date()
        guard !isAutoRecovering, now.timeIntervalSince(lastAutoDiscoveryTime) > 20 else {
            return
        }
        isAutoRecovering = true
        lastAutoDiscoveryTime = now

        discoverMonitors { [weak self] devices in
            guard let self = self else { return }
            self.isAutoRecovering = false
            guard !devices.isEmpty else { return }

            let matched: DiscoveredSamsungDevice?
            if let savedId = self.savedDeviceId {
                matched = devices.first(where: { $0.deviceId == savedId }) ?? (devices.count == 1 ? devices.first : nil)
            } else {
                matched = devices.first
            }

            guard let device = matched else { return }

            let sameDevice = (self.savedDeviceId != nil && device.deviceId == self.savedDeviceId)
            if device.ip != self.monitorIP {
                if sameDevice || self.monitorIP.isEmpty {
                    self.updateIPKeepingToken(device.ip)
                } else {
                    self.monitorIP = device.ip
                }
            }
            self.savedDeviceName = device.name
            if let id = device.deviceId { self.savedDeviceId = id }
            if let mac = device.wifiMac { self.savedWifiMac = mac }
            self.connect(resetToken: false, allowAutoRediscover: false)
        }
    }

    private func handleServerMessage(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = json["event"] as? String else {
            return
        }

        if event == "ms.channel.connect" {
            if let payloadData = json["data"] as? [String: Any],
               let token = payloadData["token"] as? String, !token.isEmpty {
                savedToken = token
            }
            isSocketReady = true
            state = .connected(deviceName: savedDeviceName)
            startPingTimer()
            flushPendingKeys()
        } else if event == "ms.channel.unauthorized" {
            isSocketReady = false
            savedToken = nil
            state = .disconnected(reason: "Denied on monitor — click Re-Pair")
        } else if event == "ms.channel.timeOut" {
            isSocketReady = false
            state = .disconnected(reason: "Pairing timed out — click Allow on monitor")
        }
    }

    private func startPingTimer() {
        DispatchQueue.main.async { [weak self] in
            self?.pingTimer?.invalidate()
            self?.pingTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                self?.webSocketTask?.sendPing { error in
                    if error != nil {
                        self?.isSocketReady = false
                    }
                }
            }
        }
    }

    private func fetchDeviceInfo(ip: String) {
        guard let url = URL(string: "http://\(ip):8001/api/v2/") else { return }
        session.dataTask(with: url) { [weak self] data, _, _ in
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let device = json["device"] as? [String: Any] else { return }
            if let name = device["name"] as? String {
                let cleanName = SamsungDisplayClient.cleanDisplayName(name)
                self?.savedDeviceName = cleanName
                if case .connected = self?.state {
                    self?.state = .connected(deviceName: cleanName)
                }
            }
            if let id = (device["id"] as? String) ?? (json["id"] as? String) {
                self?.savedDeviceId = id
            }
            if let mac = device["wifiMac"] as? String, !mac.isEmpty {
                self?.savedWifiMac = mac
            }
        }.resume()
    }

    // Security: ONLY accept the self-signed TLS certificate for the configured private local LAN monitor IP.
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let serverTrust = challenge.protectionSpace.serverTrust,
           challenge.protectionSpace.host == monitorIP,
           SamsungDisplayClient.isPrivateLocalIPv4(challenge.protectionSpace.host) {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    // MARK: - SSDP Auto-Discovery

    func discoverMonitors(completion: @escaping ([DiscoveredSamsungDevice]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let candidateIPs = self.ssdpScanSamsungIPs(timeoutSeconds: 2.5)
            guard !candidateIPs.isEmpty else {
                DispatchQueue.main.async { completion([]) }
                return
            }

            let group = DispatchGroup()
            var found: [DiscoveredSamsungDevice] = []
            let lock = NSLock()

            for ip in candidateIPs {
                group.enter()
                guard let url = URL(string: "http://\(ip):8001/api/v2/") else {
                    group.leave()
                    continue
                }
                var req = URLRequest(url: url)
                req.timeoutInterval = 2.0
                self.session.dataTask(with: req) { data, _, _ in
                    defer { group.leave() }
                    guard let data = data,
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let device = json["device"] as? [String: Any] else { return }
                    let rawName = (device["name"] as? String) ?? "Samsung Smart Monitor"
                    let name = SamsungDisplayClient.cleanDisplayName(rawName)
                    let model = (device["modelName"] as? String) ?? ""
                    let deviceId = (device["id"] as? String) ?? (json["id"] as? String)
                    let wifiMac = device["wifiMac"] as? String
                    lock.lock()
                    found.append(DiscoveredSamsungDevice(ip: ip, name: name, model: model, deviceId: deviceId, wifiMac: wifiMac))
                    lock.unlock()
                }.resume()
            }

            group.notify(queue: .main) {
                completion(found)
            }
        }
    }

    private func ssdpScanSamsungIPs(timeoutSeconds: Double) -> Set<String> {
        var ips = Set<String>()
        let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { return ips }
        defer { close(sock) }

        var reuse: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(1900).bigEndian
        inet_pton(AF_INET, "239.255.255.250", &addr.sin_addr)

        let queries = [
            "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: urn:samsung.com:device:RemoteControlReceiver:1\r\n\r\n",
            "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: ssdp:all\r\n\r\n"
        ]

        for query in queries {
            query.withCString { ptr in
                withUnsafePointer(to: &addr) { addrPtr in
                    addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                        _ = sendto(sock, ptr, strlen(ptr), 0, sockAddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var buffer = [UInt8](repeating: 0, count: 4096)

        while Date() < deadline {
            var senderAddr = sockaddr_in()
            var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let bytesRead = withUnsafeMutablePointer(to: &senderAddr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddrPtr in
                    recvfrom(sock, &buffer, buffer.count, 0, sockAddrPtr, &senderLen)
                }
            }

            if bytesRead > 0 {
                let response = String(decoding: buffer[0..<bytesRead], as: UTF8.self)
                let lower = response.lowercased()
                if lower.contains("samsung") || lower.contains(":8001") || lower.contains(":9197") || lower.contains("tizen") {
                    var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    var inAddr = senderAddr.sin_addr
                    if inet_ntop(AF_INET, &inAddr, &ipBuf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        let ip = String(cString: ipBuf)
                        ips.insert(ip)
                    }
                }
            }
        }

        return ips
    }
}
