import AppKit
import ApplicationServices

enum VolumeMediaKey {
    case volumeUp
    case volumeDown
    case mute
}

final class MediaKeyInterceptor {
    var shouldIntercept: (() -> Bool)?
    var onMediaKey: ((VolumeMediaKey) -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var lastKeyTime: TimeInterval = 0

    static func isAccessibilityGranted(prompt: Bool = false) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    func start() -> Bool {
        if eventTap != nil {
            return true
        }

        guard MediaKeyInterceptor.isAccessibilityGranted(prompt: false) else {
            return false
        }

        // NX_SYSDEFINED = 14
        let mask: CGEventMask = (1 << 14)
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, cgEvent, refcon -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else {
                    return Unmanaged.passUnretained(cgEvent)
                }
                let interceptor = Unmanaged<MediaKeyInterceptor>.fromOpaque(refcon).takeUnretainedValue()

                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = interceptor.eventTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passUnretained(cgEvent)
                }

                return interceptor.handleEvent(cgEvent)
            },
            userInfo: refcon
        ) else {
            return false
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    private func handleEvent(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        guard let nsEvent = NSEvent(cgEvent: cgEvent),
              nsEvent.type == .systemDefined,
              nsEvent.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(cgEvent)
        }

        let data1 = nsEvent.data1
        let keyCode = Int32((data1 & 0xFFFF0000) >> 16)
        let keyFlags = data1 & 0x0000FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        let isKeyDown = (keyState == 0x0A)
        let isKeyUp = (keyState == 0x0B)

        let mediaKey: VolumeMediaKey?
        switch keyCode {
        case NX_KEYTYPE_SOUND_UP:
            mediaKey = .volumeUp
        case NX_KEYTYPE_SOUND_DOWN:
            mediaKey = .volumeDown
        case NX_KEYTYPE_MUTE:
            mediaKey = .mute
        default:
            mediaKey = nil
        }

        guard let key = mediaKey else {
            return Unmanaged.passUnretained(cgEvent)
        }

        guard shouldIntercept?() == true else {
            return Unmanaged.passUnretained(cgEvent)
        }

        // Swallow both key-down and key-up so macOS doesn't display the disabled volume HUD
        if isKeyDown {
            let now = ProcessInfo.processInfo.systemUptime
            // Light throttle so holding down a key feels smooth without flooding the TV
            if now - lastKeyTime >= 0.08 {
                lastKeyTime = now
                DispatchQueue.main.async { [weak self] in
                    self?.onMediaKey?(key)
                }
            }
            return nil
        } else if isKeyUp {
            return nil
        }

        return Unmanaged.passUnretained(cgEvent)
    }

    deinit {
        stop()
    }
}
