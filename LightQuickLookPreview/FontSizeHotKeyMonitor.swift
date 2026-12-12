import Carbon.HIToolbox
import os

private final class CarbonCallbackContext: @unchecked Sendable {
    let event: EventRef
    let userData: UnsafeMutableRawPointer

    init(event: EventRef, userData: UnsafeMutableRawPointer) {
        self.event = event
        self.userData = userData
    }
}

private final class CarbonRegistrationState: @unchecked Sendable {
    var eventHandler: EventHandlerRef?
    var zoomHotKeys: [FontSizeHotKeyMonitor.Shortcut: () -> Void] = [:]
    var releaseFindHotKey: (() -> Void)?
}

@MainActor
final class FontSizeHotKeyMonitor {
    enum Action: UInt32, Hashable {
        case decrease = 1
        case increase = 2
        case find = 3
    }

    struct Shortcut: Hashable {
        let action: Action
        let keyCode: UInt32
        let modifiers: UInt32
        let identifier: UInt32
    }

    struct RegistrationAttempt {
        let status: OSStatus
        let release: (() -> Void)?
    }

    static let signature: OSType = 0x4C_51_4C_4B // LQLK
    static let shortcuts = [
        Shortcut(
            action: .decrease,
            keyCode: UInt32(kVK_ANSI_Minus),
            modifiers: UInt32(cmdKey),
            identifier: Action.decrease.rawValue
        ),
        Shortcut(
            action: .increase,
            keyCode: UInt32(kVK_ANSI_Equal),
            modifiers: UInt32(cmdKey | shiftKey),
            identifier: Action.increase.rawValue
        ),
        // Many macOS apps also accept Command-= as the unshifted form of Command-+.
        Shortcut(
            action: .increase,
            keyCode: UInt32(kVK_ANSI_Equal),
            modifiers: UInt32(cmdKey),
            identifier: Action.increase.rawValue
        ),
    ]
    static let findShortcut = Shortcut(action: .find, keyCode: UInt32(kVK_ANSI_F),
                                       modifiers: UInt32(cmdKey), identifier: Action.find.rawValue)

    private static let logger = Logger(
        subsystem: "io.github.uponom.LightQuickLook.Preview",
        category: "FontSizeHotKeys"
    )
    private static let carbonEventHandler: EventHandlerUPP = { _, event, userData in
        guard let event, let userData else { return OSStatus(eventNotHandledErr) }
        let context = CarbonCallbackContext(event: event, userData: userData)
        return MainActor.assumeIsolated {
            let monitor = Unmanaged<FontSizeHotKeyMonitor>
                .fromOpaque(context.userData)
                .takeUnretainedValue()
            return monitor.handle(event: context.event)
        }
    }

    private let registration = CarbonRegistrationState()
    private let actionHandler: (Action) -> Void
    private let registerShortcut: (Shortcut) -> RegistrationAttempt
    private var lastZoomAttempt: ContinuousClock.Instant?
    private var lastFindAttempt: ContinuousClock.Instant?
    private var findStatus: OSStatus?

    private(set) var registrationStatuses: [OSStatus] = []

    var isRunning: Bool {
        registration.eventHandler != nil
    }

    init(registerShortcut: ((Shortcut) -> RegistrationAttempt)? = nil,
         actionHandler: @escaping (Action) -> Void) {
        self.registerShortcut = registerShortcut ?? Self.registerCarbonShortcut
        self.actionHandler = actionHandler
    }

    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        stop()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var installedHandler: EventHandlerRef?
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.carbonEventHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &installedHandler
        )
        guard handlerStatus == noErr, let installedHandler else {
            registrationStatuses = [handlerStatus]
            Self.logger.error("Unable to install font-size hotkey handler: \(handlerStatus)")
            return false
        }
        registration.eventHandler = installedHandler
        return true
    }

    func refreshZoomShortcuts() {
        let now = ContinuousClock.now
        guard isRunning, registration.zoomHotKeys.count < Self.shortcuts.count,
              lastZoomAttempt.map({ $0.duration(to: now) >= .seconds(1) }) ?? true else { return }
        lastZoomAttempt = now
        let statuses = Self.shortcuts.map { shortcut -> OSStatus in
            if registration.zoomHotKeys[shortcut] != nil { return noErr }
            let attempt = registerShortcut(shortcut)
            registration.zoomHotKeys[shortcut] = attempt.release
            return attempt.status
        }
        if statuses != registrationStatuses, registration.zoomHotKeys.count < Self.shortcuts.count {
            Self.logger.error(
                "Some font-size hotkeys are unavailable. Statuses: \(statuses.description, privacy: .public)"
            )
        }
        registrationStatuses = statuses
    }

    func stop() {
        setFindEnabled(false)
        for release in registration.zoomHotKeys.values { release() }
        registration.zoomHotKeys.removeAll()
        if let eventHandler = registration.eventHandler {
            RemoveEventHandler(eventHandler)
            registration.eventHandler = nil
        }
        lastZoomAttempt = nil
        registrationStatuses = []
    }

    @discardableResult
    func setFindEnabled(_ enabled: Bool) -> Bool {
        if !enabled {
            registration.releaseFindHotKey?()
            registration.releaseFindHotKey = nil
            lastFindAttempt = nil
            findStatus = nil
            return true
        }
        if registration.releaseFindHotKey != nil { return true }
        let now = ContinuousClock.now
        guard isRunning, lastFindAttempt.map({ $0.duration(to: now) >= .seconds(1) }) ?? true else { return false }
        lastFindAttempt = now
        let attempt = registerShortcut(Self.findShortcut)
        registration.releaseFindHotKey = attempt.release
        if attempt.release != nil {
            Self.logger.info("Registered Command-F for Quick Look")
        } else if attempt.status != findStatus {
            Self.logger.error("Unable to register Command-F for Quick Look: \(attempt.status)")
        }
        findStatus = attempt.status
        return attempt.release != nil
    }

    @discardableResult
    func route(signature: OSType, identifier: UInt32) -> Bool {
        guard signature == Self.signature, let action = Action(rawValue: identifier) else { return false }
        actionHandler(action)
        return true
    }

    private static func registerCarbonShortcut(_ shortcut: Shortcut) -> RegistrationAttempt {
        var hotKey: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            EventHotKeyID(signature: Self.signature, id: shortcut.identifier),
            GetApplicationEventTarget(),
            OptionBits(kEventHotKeyNoOptions),
            &hotKey
        )
        guard status == noErr, let hotKey else { return RegistrationAttempt(status: status, release: nil) }
        return RegistrationAttempt(status: status, release: { UnregisterEventHotKey(hotKey) })
    }

    private func handle(event: EventRef) -> OSStatus {
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard status == noErr else { return status }
        guard route(signature: hotKeyID.signature, identifier: hotKeyID.id) else {
            return OSStatus(eventNotHandledErr)
        }
        return noErr
    }

    deinit {
        registration.releaseFindHotKey?()
        for release in registration.zoomHotKeys.values { release() }
        if let eventHandler = registration.eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }
}
