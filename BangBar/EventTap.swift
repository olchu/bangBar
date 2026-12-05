import AppKit
import OSLog

/// Not an `Unmanaged<CGEvent>?`: a nil meaning "swallow" is too easy to confuse with the nil of `self?.handle(...)`.
enum EventTapDecision {
    case pass
    case swallow
}

/// An event tap on the main run loop, session level unless told otherwise. While `isEnabled` it installs as soon as Accessibility is granted,
/// removes itself when Accessibility is revoked (watching for both), and turns itself back on when macOS disables
/// it after a slow callback.
final class EventTap: NSObject {
    typealias Handler = (_ type: CGEventType, _ event: CGEvent, _ proxy: CGEventTapProxy) -> EventTapDecision

    private static let logger = Logger(subsystem: "BangBar", category: "EventTap")
    private static let accessibilityChangedNotification = NSNotification.Name("com.apple.accessibility.api")

    private let name: String
    private let location: CGEventTapLocation
    private let mask: CGEventMask
    private let handler: Handler
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionTimer: Timer?

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            update()
        }
    }

    var isInstalled: Bool { tap != nil }

    init(name: String, location: CGEventTapLocation = .cgSessionEventTap, mask: CGEventMask, handler: @escaping Handler) {
        self.name = name
        self.location = location
        self.mask = mask
        self.handler = handler
        super.init()
    }

    static func mask(_ types: [CGEventType]) -> CGEventMask {
        types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
    }

    deinit {
        stopPermissionPolling()
        remove()
    }

    private func update() {
        guard isEnabled else {
            stopPermissionPolling()
            remove()
            return
        }
        // Revoking Accessibility stops event delivery without telling the tap, so trust stays watched once installed.
        if AccessibilityAccess.isTrusted {
            install()
        } else {
            remove()
        }
        startPermissionPolling()
    }

    private func install() {
        guard tap == nil else { return }
        let callback: CGEventTapCallBack = { proxy, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let eventTap = Unmanaged<EventTap>.fromOpaque(refcon).takeUnretainedValue()
            return MainActor.assumeIsolated { eventTap.handle(type: type, event: event, proxy: proxy) }
        }
        guard let tap = CGEvent.tapCreate(
            tap: location,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Self.logger.error("Failed to create the \(self.name, privacy: .public) event tap")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
    }

    private func remove() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        self.tap = nil
        runLoopSource = nil
    }

    private func handle(type: CGEventType, event: CGEvent, proxy: CGEventTapProxy) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        return handler(type, event, proxy) == .swallow ? nil : Unmanaged.passUnretained(event)
    }

    /// Fast while waiting for the user to grant access. Once the tap runs, the system's Accessibility change
    /// notification reports a revocation, and the slow poll only backs up that undocumented notification.
    private func startPermissionPolling() {
        if permissionTimer == nil {
            // AppKit holds distributed notifications while the app is inactive, which for a menu bar app is nearly always.
            DistributedNotificationCenter.default().addObserver(
                self,
                selector: #selector(accessibilityChanged),
                name: Self.accessibilityChangedNotification,
                object: nil,
                suspensionBehavior: .deliverImmediately
            )
        }
        let interval: TimeInterval = tap == nil ? 2 : 30
        guard permissionTimer?.timeInterval != interval else { return }
        permissionTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = interval / 2
        permissionTimer = timer
    }

    @objc private func accessibilityChanged() {
        // The trust value updates shortly after the notification; a second check covers a slow update, which
        // would otherwise wait for the slow poll.
        for delay in [0.5, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.update()
            }
        }
    }

    private func stopPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        DistributedNotificationCenter.default().removeObserver(self, name: Self.accessibilityChangedNotification, object: nil)
    }
}
