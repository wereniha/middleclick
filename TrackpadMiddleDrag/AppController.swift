// AppController.swift
// Wires together: MultitouchSupport frames -> GestureEngine -> MouseEmulator,
// the event filter, settings, permissions and system notifications.

import AppKit
import Combine
import ServiceManagement

/// Bridges the C frame callback (no context pointer) to the controller.
private enum FrameRouter {
    static weak var controller: AppController?
}

private let frameCallback: MTBFrameCallback = { deviceID, touches, count, widthMM, heightMM in
    FrameRouter.controller?.handleFrame(device: UInt(deviceID), touches: touches,
                                        count: Int(count), widthMM: Double(widthMM),
                                        heightMM: Double(heightMM))
}

@MainActor
final class AppController: ObservableObject {
    // MARK: Settings (persisted)
    @Published var enabled: Bool { didSet { save(); applyConfig() } }
    @Published var threeFingerControl: Bool { didSet { save(); applyConfig() } }
    @Published var sensitivityMM: Double { didSet { save(); applyConfig() } }
    @Published var speed: Double { didSet { save(); applyConfig() } }
    @Published var invert: Bool { didSet { save(); applyConfig() } }
    @Published var pressOnTouch: Bool { didSet { save(); applyConfig() } }
    @Published var onlyInGame: Bool { didSet { save(); updateFrontmostApp() } }
    @Published var gameMatch: String { didSet { save(); updateFrontmostApp() } }
    @Published var blockScroll: Bool { didSet { save(); applyFilterPolicy() } }
    @Published var blockSystemGestures: Bool { didSet { save(); applyFilterPolicy() } }

    // MARK: Live state
    @Published private(set) var phase: GesturePhase = .idle
    @Published private(set) var fingerCount = 0
    @Published private(set) var buttonDown = false
    @Published private(set) var deviceCount = 0
    @Published private(set) var multitouchError: String?
    @Published private(set) var framesReceived = false
    @Published private(set) var accessibilityOK = false
    @Published private(set) var inputMonitoringOK = false
    @Published private(set) var filterRunning = false
    @Published private(set) var conflicts: [GestureConflict] = []
    @Published private(set) var frontmostAppName = ""
    @Published private(set) var frontmostAllowed = true
    @Published var launchAtLogin: Bool = false {
        didSet { if launchAtLogin != oldValue { setLaunchAtLogin(launchAtLogin) } }
    }

    /// Base cursor speed: pixels per millimetre at speed 1.0.
    static let basePixelsPerMM = 10.0

    // Shared with the MultitouchSupport thread; GestureEngine is internally locked.
    nonisolated(unsafe) private let engine: GestureEngine
    private let mouse = MouseEmulator()
    private let filter = EventFilter()
    private var watchdog: DispatchSourceTimer?
    private var permissionTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var signalSources: [DispatchSourceSignal] = []
    private let defaults = UserDefaults.standard
    private var loading = true

    // Written from the MultitouchSupport thread, read on main.
    nonisolated(unsafe) private let frameFlagLock = NSLock()
    nonisolated(unsafe) private var sawFrame = false

    init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "enabled": true,
            "threeFingerControl": true,
            "sensitivityMM": 1.5,
            "speed": 1.0,
            "invert": false,
            "pressOnTouch": false,
            "onlyInGame": false,
            "gameMatch": "hoi4, Hearts of Iron",
            "blockScroll": true,
            "blockSystemGestures": false,
        ])
        enabled = d.bool(forKey: "enabled")
        threeFingerControl = d.bool(forKey: "threeFingerControl")
        sensitivityMM = d.double(forKey: "sensitivityMM")
        speed = d.double(forKey: "speed")
        invert = d.bool(forKey: "invert")
        pressOnTouch = d.bool(forKey: "pressOnTouch")
        onlyInGame = d.bool(forKey: "onlyInGame")
        gameMatch = d.string(forKey: "gameMatch") ?? "hoi4"
        blockScroll = d.bool(forKey: "blockScroll")
        blockSystemGestures = d.bool(forKey: "blockSystemGestures")

        engine = GestureEngine(output: nil)
        engine.setOutput(mouse)
        loading = false

        FrameRouter.controller = self
        setup()
    }

    // MARK: Status for the UI

    enum Status { case disabled, needsPermission, noTrackpad, idle, armed, dragging, paused }

    var status: Status {
        if !enabled || !threeFingerControl { return .disabled }
        if !accessibilityOK { return .needsPermission }
        if deviceCount == 0 { return .noTrackpad }
        if !frontmostAllowed { return .paused }
        switch phase {
        case .dragging: return .dragging
        case .armed: return .armed
        default: return .idle
        }
    }

    var menuBarSymbol: String {
        switch status {
        case .disabled: return "hand.raised.slash"
        case .needsPermission, .noTrackpad: return "exclamationmark.triangle"
        case .paused: return "hand.raised"
        case .idle: return "hand.point.up.left"
        case .armed: return "hand.draw"
        case .dragging: return "hand.draw.fill"
        }
    }

    // MARK: Setup

    private func setup() {
        engine.onChange = { [weak self] snap in
            Task { @MainActor in
                self?.phase = snap.phase
                self?.fingerCount = snap.fingerCount
            }
        }
        mouse.onButtonStateChange = { [weak self] down in
            Task { @MainActor in self?.buttonDown = down }
        }
        filter.stateProvider = { [engine] in engine.snapshot() }

        startMultitouch()
        startWatchdog()
        observeSystem()
        installSignalHandlers()
        refreshPermissions()
        refreshConflicts()
        updateFrontmostApp()
        launchAtLogin = SMAppService.mainApp.status == .enabled

        // Poll permissions until both are granted; the user grants them in
        // System Settings while the app is running.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.periodicCheck() }
        }
    }

    private func periodicCheck() {
        refreshPermissions()
        frameFlagLock.lock()
        let saw = sawFrame
        frameFlagLock.unlock()
        if saw != framesReceived { framesReceived = saw }
    }

    func refreshPermissions() {
        let ax = Permissions.accessibilityGranted
        let im = Permissions.inputMonitoringGranted
        if ax != accessibilityOK { accessibilityOK = ax }
        if im != inputMonitoringOK { inputMonitoringOK = im }
        applyConfig()
        applyFilterPolicy()
    }

    func refreshConflicts() {
        conflicts = ConflictDetector.detect()
    }

    // MARK: Multitouch

    func startMultitouch() {
        engine.reset(now: now())
        if !MTBLoad() {
            multitouchError = String(cString: MTBLastError())
            deviceCount = 0
            return
        }
        let n = Int(MTBStart(frameCallback))
        deviceCount = n
        multitouchError = n == 0 ? String(cString: MTBLastError()) : nil
    }

    func stopMultitouch() {
        MTBStop()
        engine.reset(now: now())
        mouse.forceRelease()
    }

    /// Called on a MultitouchSupport thread.
    nonisolated func handleFrame(device: UInt, touches: UnsafePointer<MTBTouch>?,
                                 count: Int, widthMM: Double, heightMM: Double) {
        var contacts: [FingerContact] = []
        contacts.reserveCapacity(count)
        if let touches {
            for i in 0..<count {
                let t = touches[i]
                // Sanity check against a changed private struct layout.
                guard t.x.isFinite, t.y.isFinite,
                      t.x > -0.2, t.x < 1.2, t.y > -0.2, t.y < 1.2 else { continue }
                contacts.append(FingerContact(id: t.identifier, x: Double(t.x), y: Double(t.y)))
            }
        }
        frameFlagLock.lock()
        sawFrame = true
        frameFlagLock.unlock()
        engine.process(device: device, touches: contacts,
                       surfaceWidthMM: widthMM, surfaceHeightMM: heightMM,
                       now: ProcessInfo.processInfo.systemUptime)
    }

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInteractive))
        timer.schedule(deadline: .now() + 0.05, repeating: 0.05)
        timer.setEventHandler { [engine] in
            engine.tick(now: ProcessInfo.processInfo.systemUptime)
        }
        timer.resume()
        watchdog = timer
    }

    // MARK: Configuration

    private func applyConfig() {
        guard !loading else { return }
        var c = GestureConfig()
        c.active = enabled && threeFingerControl && accessibilityOK && frontmostAllowed
        c.activationThresholdMM = sensitivityMM
        c.pixelsPerMM = Self.basePixelsPerMM * speed
        c.invert = invert
        c.pressOnTouch = pressOnTouch
        // When inactive the engine releases the button itself if it was held.
        engine.update(config: c, now: now())
    }

    private func applyFilterPolicy() {
        guard !loading else { return }
        filter.policy = FilterPolicy(blockScroll: blockScroll, blockSystemGestures: blockSystemGestures)
        let wantFilter = enabled && threeFingerControl && accessibilityOK
            && (blockScroll || blockSystemGestures)
        if wantFilter && !filter.isRunning {
            filter.start()
        } else if !wantFilter && filter.isRunning {
            filter.stop()
        }
        if filterRunning != filter.isRunning { filterRunning = filter.isRunning }
    }

    // MARK: Frontmost application filter

    private func updateFrontmostApp() {
        guard !loading else { return }
        let app = NSWorkspace.shared.frontmostApplication
        frontmostAppName = app?.localizedName ?? ""
        if !onlyInGame {
            frontmostAllowed = true
        } else if let app, app.bundleIdentifier != Bundle.main.bundleIdentifier {
            let haystack = [app.localizedName, app.bundleIdentifier,
                            app.bundleURL?.lastPathComponent, app.executableURL?.lastPathComponent]
                .compactMap { $0?.lowercased() }
            let needles = gameMatch.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                .filter { !$0.isEmpty }
            frontmostAllowed = needles.contains { n in haystack.contains { $0.contains(n) } }
        } else if app?.bundleIdentifier == Bundle.main.bundleIdentifier {
            // Our own menu is open: keep the previous decision.
        } else {
            frontmostAllowed = false
        }
        applyConfig()
    }

    // MARK: System events

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateFrontmostApp() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stopMultitouch() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            // The multitouch devices are recreated after wake; give the
            // driver a moment.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                Task { @MainActor in self?.startMultitouch() }
            }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.engine.reset(now: ProcessInfo.processInfo.systemUptime) }
        })
        let dnc = DistributedNotificationCenter.default()
        observers.append(dnc.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"),
                                         object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.startMultitouch() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
            // A Magic Trackpad may have been connected together with a display.
            Task { @MainActor in self?.startMultitouch() }
        })
    }

    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                Task { @MainActor in
                    self?.shutdown()
                    exit(0)
                }
            }
            src.resume()
            signalSources.append(src)
        }
    }

    /// Called before the app quits. Guarantees the virtual button is released.
    func shutdown() {
        MTBStop()
        engine.reset(now: now())
        mouse.forceRelease()
        filter.stop()
    }

    // MARK: Actions

    func emergencyRelease() {
        engine.reset(now: now())
        mouse.forceRelease()
    }

    func restartTrackpad() {
        stopMultitouch()
        frameFlagLock.lock(); sawFrame = false; frameFlagLock.unlock()
        framesReceived = false
        startMultitouch()
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Launch at login change failed: \(error)")
        }
        let actual = SMAppService.mainApp.status == .enabled
        if actual != launchAtLogin { launchAtLogin = actual }
    }

    // MARK: Persistence

    private func save() {
        guard !loading else { return }
        defaults.set(enabled, forKey: "enabled")
        defaults.set(threeFingerControl, forKey: "threeFingerControl")
        defaults.set(sensitivityMM, forKey: "sensitivityMM")
        defaults.set(speed, forKey: "speed")
        defaults.set(invert, forKey: "invert")
        defaults.set(pressOnTouch, forKey: "pressOnTouch")
        defaults.set(onlyInGame, forKey: "onlyInGame")
        defaults.set(gameMatch, forKey: "gameMatch")
        defaults.set(blockScroll, forKey: "blockScroll")
        defaults.set(blockSystemGestures, forKey: "blockSystemGestures")
    }

    private func now() -> Double { ProcessInfo.processInfo.systemUptime }
}
