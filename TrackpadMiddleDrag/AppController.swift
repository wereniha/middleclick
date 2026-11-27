// AppController.swift
// Wires together: MultitouchSupport frames -> GestureEngine -> MouseEmulator,
// the event tap, settings, permissions, diagnostics and system notifications.

import AppKit
import Combine
import ServiceManagement

/// Bridges C callbacks (no context pointer) to the controller.
private enum CallbackRouter {
    static weak var controller: AppController?
}

private let frameCallback: MTBFrameCallback = { deviceID, touches, count, widthMM, heightMM in
    CallbackRouter.controller?.handleFrame(device: UInt(deviceID), touches: touches,
                                           count: Int(count), widthMM: Double(widthMM),
                                           heightMM: Double(heightMM))
}

private let deviceArrivalCallback: @convention(c) () -> Void = {
    // Called on the main run loop.
    Task { @MainActor in
        CallbackRouter.controller?.scheduleRestart(after: 2, reason: "multitouch device added")
    }
}

/// Frame statistics written on the MultitouchSupport thread.
private struct FrameStats {
    var frames: Int = 0
    var maxFingers: Int = 0
    var stages: Set<Int32> = []
    var invalidTouches: Int = 0
}

@MainActor
final class AppController: ObservableObject {
    // MARK: Settings (persisted)
    @Published var enabled: Bool { didSet { settingsChanged() } }
    @Published var fingers: Int { didSet { settingsChanged() } }
    @Published var tapEnabled: Bool { didSet { settingsChanged() } }
    @Published var physicalClickEnabled: Bool { didSet { settingsChanged() } }
    @Published var dragEnabled: Bool { didSet { settingsChanged() } }
    @Published var sensitivityMM: Double { didSet { settingsChanged() } }
    @Published var speed: Double { didSet { settingsChanged() } }
    @Published var invert: Bool { didSet { settingsChanged() } }
    @Published var pressOnTouch: Bool { didSet { settingsChanged() } }
    @Published var tapMaxDurationMS: Double { didSet { settingsChanged() } }
    @Published var onlyInGame: Bool { didSet { settingsChanged(); updateFrontmostApp() } }
    @Published var gameMatch: String { didSet { settingsChanged(); updateFrontmostApp() } }
    @Published var blockScroll: Bool { didSet { settingsChanged() } }
    @Published var blockSystemGestures: Bool { didSet { settingsChanged() } }

    // MARK: Live state
    @Published private(set) var phase: GesturePhase = .idle
    @Published private(set) var fingerCount = 0
    @Published private(set) var buttonDown = false
    @Published private(set) var deviceCount = 0
    @Published private(set) var multitouchError: String?
    @Published private(set) var framesReceived = 0
    @Published private(set) var accessibilityOK = false
    @Published private(set) var inputMonitoringOK = false
    @Published private(set) var filterRunning = false
    @Published private(set) var filterError: String?
    @Published private(set) var conflicts: [GestureConflict] = []
    @Published private(set) var frontmostAppName = ""
    @Published private(set) var frontmostAllowed = true
    @Published private(set) var lastAction = "—"
    @Published var launchAtLogin: Bool = false {
        didSet { if launchAtLogin != oldValue { setLaunchAtLogin(launchAtLogin) } }
    }

    /// Base cursor speed: pixels per millimetre at speed 1.0.
    static let basePixelsPerMM = 10.0

    // Shared with the MultitouchSupport and event-tap threads; all three
    // classes are internally locked.
    nonisolated(unsafe) private let engine: GestureEngine
    nonisolated(unsafe) private let mouse = MouseEmulator()
    private let filter = EventFilter()

    private var watchdog: DispatchSourceTimer?
    private var permissionTimer: Timer?
    private var restartTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var signalSources: [DispatchSourceSignal] = []
    private let defaults = UserDefaults.standard
    private var loading = true

    private let statsLock = NSLock()
    nonisolated(unsafe) private var stats = FrameStats()

    init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "enabled": true,
            "fingers": 3,
            "tapEnabled": true,
            "physicalClickEnabled": true,
            "dragEnabled": d.object(forKey: "threeFingerControl") as? Bool ?? true,
            "sensitivityMM": 2.0,
            "speed": 1.0,
            "invert": false,
            "pressOnTouch": false,
            "tapMaxDurationMS": 300.0,
            "onlyInGame": false,
            "gameMatch": "hoi4, Hearts of Iron",
            "blockScroll": true,
            "blockSystemGestures": false,
        ])
        enabled = d.bool(forKey: "enabled")
        fingers = min(max(d.integer(forKey: "fingers"), 3), 5)
        tapEnabled = d.bool(forKey: "tapEnabled")
        physicalClickEnabled = d.bool(forKey: "physicalClickEnabled")
        dragEnabled = d.bool(forKey: "dragEnabled")
        sensitivityMM = d.double(forKey: "sensitivityMM")
        speed = d.double(forKey: "speed")
        invert = d.bool(forKey: "invert")
        pressOnTouch = d.bool(forKey: "pressOnTouch")
        tapMaxDurationMS = d.double(forKey: "tapMaxDurationMS")
        onlyInGame = d.bool(forKey: "onlyInGame")
        gameMatch = d.string(forKey: "gameMatch") ?? "hoi4"
        blockScroll = d.bool(forKey: "blockScroll")
        blockSystemGestures = d.bool(forKey: "blockSystemGestures")

        engine = GestureEngine(output: nil)
        engine.setOutput(mouse)
        loading = false

        CallbackRouter.controller = self
        setup()
    }

    // MARK: Status for the UI

    enum Status { case disabled, needsPermission, noTrackpad, idle, armed, dragging, paused }

    var status: Status {
        if !enabled || !(tapEnabled || physicalClickEnabled || dragEnabled) { return .disabled }
        if !accessibilityOK { return .needsPermission }
        if deviceCount == 0 { return .noTrackpad }
        if !frontmostAllowed { return .paused }
        switch phase {
        case .dragging: return .dragging
        case .armed: return .armed
        default: return buttonDown ? .dragging : .idle
        }
    }

    var menuBarSymbol: String {
        switch status {
        case .disabled: return "computermouse"
        case .needsPermission, .noTrackpad: return "exclamationmark.triangle"
        case .paused: return "hand.raised"
        case .idle: return "hand.point.up.left"
        case .armed: return "hand.draw"
        case .dragging: return "hand.draw.fill"
        }
    }

    // MARK: Setup

    private func setup() {
        let info = Bundle.main.infoDictionary
        DiagnosticLog.log("start: version \(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?")), "
                          + "macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(Self.hardwareModel()), "
                          + "bundle \(Bundle.main.bundlePath)")

        engine.onChange = { [weak self] snap in
            Task { @MainActor in
                guard let self else { return }
                if self.phase != snap.phase {
                    DiagnosticLog.log("phase \(self.phase) -> \(snap.phase) (fingers \(snap.fingerCount))")
                }
                self.phase = snap.phase
                self.fingerCount = snap.fingerCount
            }
        }
        engine.onEvent = { [weak self] event in
            Task { @MainActor in self?.record(event) }
        }
        mouse.onButtonStateChange = { [weak self] down in
            Task { @MainActor in self?.buttonDown = down }
        }
        filter.stateProvider = { [engine] in engine.snapshot() }
        filter.onHardwareDown = { [engine] in engine.hardwareButtonDown(now: ProcessInfo.processInfo.systemUptime) }
        filter.onHardwareUp = { [engine] in engine.hardwareButtonUp(now: ProcessInfo.processInfo.systemUptime) }

        if !MTBObserveDeviceArrival(deviceArrivalCallback) {
            DiagnosticLog.log("warning: IOKit device arrival notification not installed")
        }
        startMultitouch(reason: "launch")
        startWatchdog()
        observeSystem()
        installSignalHandlers()
        refreshPermissions()
        refreshConflicts()
        updateFrontmostApp()
        launchAtLogin = SMAppService.mainApp.status == .enabled

        // Poll permissions and frame statistics; the user grants permissions
        // in System Settings while the app is running.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.periodicCheck() }
        }
    }

    private func record(_ event: GestureEvent) {
        let text: String
        switch event {
        case .dragBegan: text = "перетаскивание: кнопка зажата"
        case .dragEnded: text = "перетаскивание: кнопка отпущена"
        case .tapClick: text = "касание → средний клик"
        case .hardwareMiddleDown: text = "нажатие → средняя кнопка вниз"
        case .hardwareMiddleUp: text = "нажатие → средняя кнопка вверх"
        }
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        lastAction = "\(time): \(text)"
        DiagnosticLog.log("event \(event)")
    }

    private func periodicCheck() {
        refreshPermissions()
        statsLock.lock()
        let frames = stats.frames
        statsLock.unlock()
        if frames != framesReceived {
            if framesReceived == 0 { DiagnosticLog.log("first touch frames received") }
            framesReceived = frames
        }
    }

    func refreshPermissions() {
        let ax = Permissions.accessibilityGranted
        let im = Permissions.inputMonitoringGranted
        if ax != accessibilityOK {
            accessibilityOK = ax
            DiagnosticLog.log("accessibility permission: \(ax)")
        }
        if im != inputMonitoringOK {
            inputMonitoringOK = im
            DiagnosticLog.log("input monitoring permission: \(im)")
        }
        applyConfig()
        applyFilter()
    }

    func refreshConflicts() {
        conflicts = ConflictDetector.detect(fingers: fingers)
    }

    // MARK: Multitouch

    func startMultitouch(reason: String) {
        engine.reset(now: now())
        guard MTBLoad() else {
            multitouchError = String(cString: MTBLastError())
            deviceCount = 0
            DiagnosticLog.log("MultitouchSupport load failed: \(multitouchError ?? "")")
            return
        }
        let n = Int(MTBStart(frameCallback))
        deviceCount = n
        multitouchError = n == 0 ? String(cString: MTBLastError()) : nil
        let sizes = (0..<n).map { i -> String in
            var buf = [CChar](repeating: 0, count: 64)
            MTBDeviceInfo(Int32(i), &buf, 64)
            return String(cString: buf)
        }
        DiagnosticLog.log("multitouch started (\(reason)): \(n) device(s) \(sizes.joined(separator: ", "))"
                          + (multitouchError.map { " error: \($0)" } ?? ""))
    }

    func stopMultitouch() {
        MTBStop()
        engine.reset(now: now())
        mouse.forceRelease()
    }

    /// Debounced restart of the touch listeners (wake, device added, display change).
    func scheduleRestart(after delay: TimeInterval, reason: String) {
        restartTimer?.invalidate()
        restartTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.restartListeners(reason: reason) }
        }
    }

    private func restartListeners(reason: String) {
        stopMultitouch()
        startMultitouch(reason: reason)
        if filter.isRunning {
            filter.stop()
            filterRunning = false
        }
        applyFilter()
    }

    /// Called on a MultitouchSupport thread.
    nonisolated func handleFrame(device: UInt, touches: UnsafePointer<MTBTouch>?,
                                 count: Int, widthMM: Double, heightMM: Double) {
        var contacts: [FingerContact] = []
        contacts.reserveCapacity(count)
        var invalid = 0
        var stages: Set<Int32> = []
        if let touches {
            for i in 0..<count {
                let t = touches[i]
                stages.insert(t.stage)
                // Sanity check against a changed private struct layout.
                guard t.x.isFinite, t.y.isFinite,
                      t.x > -0.2, t.x < 1.2, t.y > -0.2, t.y < 1.2 else { invalid += 1; continue }
                contacts.append(FingerContact(id: t.identifier, x: Double(t.x), y: Double(t.y)))
            }
        }
        statsLock.lock()
        stats.frames &+= 1
        stats.maxFingers = max(stats.maxFingers, contacts.count)
        stats.stages.formUnion(stages)
        stats.invalidTouches += invalid
        statsLock.unlock()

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

    private func settingsChanged() {
        guard !loading else { return }
        save()
        refreshConflicts()
        applyConfig()
        applyFilter()
    }

    private func applyConfig() {
        guard !loading else { return }
        var c = GestureConfig()
        c.active = enabled && accessibilityOK && frontmostAllowed
        c.requiredFingers = fingers
        c.dragEnabled = dragEnabled
        c.activationThresholdMM = sensitivityMM
        c.pixelsPerMM = Self.basePixelsPerMM * speed
        c.invert = invert
        c.pressOnTouch = pressOnTouch
        c.tapEnabled = tapEnabled
        c.tapMaxDuration = tapMaxDurationMS / 1000
        c.physicalClickEnabled = physicalClickEnabled
        // When inactive the engine releases the button itself if it was held.
        if c != engine.currentConfig { engine.update(config: c, now: now()) }
    }

    private func applyFilter() {
        guard !loading else { return }
        filter.policy = FilterPolicy(blockScroll: blockScroll, blockSystemGestures: blockSystemGestures)
        let wantFilter = enabled && accessibilityOK
            && (physicalClickEnabled || (dragEnabled && (blockScroll || blockSystemGestures)))
        if wantFilter && !filter.isRunning {
            if filter.start() {
                filterError = nil
                DiagnosticLog.log("event tap started")
            } else {
                filterError = "не удалось создать event tap"
                DiagnosticLog.log("event tap creation FAILED (accessibility \(accessibilityOK), input monitoring \(inputMonitoringOK))")
            }
        } else if !wantFilter && filter.isRunning {
            filter.stop()
            DiagnosticLog.log("event tap stopped")
        }
        if filterRunning != filter.isRunning { filterRunning = filter.isRunning }
    }

    // MARK: Frontmost application filter

    private func updateFrontmostApp() {
        guard !loading else { return }
        let app = NSWorkspace.shared.frontmostApplication
        if app?.bundleIdentifier == Bundle.main.bundleIdentifier { return } // our menu is open
        frontmostAppName = app?.localizedName ?? ""
        let allowed: Bool
        if !onlyInGame {
            allowed = true
        } else if let app {
            let haystack = [app.localizedName, app.bundleIdentifier,
                            app.bundleURL?.lastPathComponent, app.executableURL?.lastPathComponent]
                .compactMap { $0?.lowercased() }
            let needles = gameMatch.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                .filter { !$0.isEmpty }
            allowed = needles.contains { n in haystack.contains { $0.contains(n) } }
        } else {
            allowed = false
        }
        if allowed != frontmostAllowed {
            frontmostAllowed = allowed
            DiagnosticLog.log("frontmost app \"\(frontmostAppName)\" allowed: \(allowed)")
        }
        applyConfig()
    }

    // MARK: System events

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: Notification.Name,
                _ action: @escaping @MainActor (AppController) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in if let self { action(self) } }
            })
        }
        on(ws, NSWorkspace.didActivateApplicationNotification) { $0.updateFrontmostApp() }
        on(ws, NSWorkspace.willSleepNotification) { c in
            DiagnosticLog.log("system will sleep")
            c.restartTimer?.invalidate()
            c.stopMultitouch()
        }
        on(ws, NSWorkspace.didWakeNotification) { c in
            DiagnosticLog.log("system did wake")
            // The driver re-creates the devices after wake; restart early and
            // again later (MiddleClick waits 10 s).
            c.scheduleRestart(after: 3, reason: "wake")
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                Task { @MainActor in c.restartListeners(reason: "wake (second pass)") }
            }
        }
        on(ws, NSWorkspace.screensDidWakeNotification) { $0.scheduleRestart(after: 2, reason: "screens woke") }
        on(ws, NSWorkspace.sessionDidResignActiveNotification) { c in
            DiagnosticLog.log("user session inactive")
            c.restartTimer?.invalidate()
            c.stopMultitouch()
            c.filter.stop()
            c.filterRunning = false
        }
        on(ws, NSWorkspace.sessionDidBecomeActiveNotification) { $0.restartListeners(reason: "session active") }
        on(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked")) {
            $0.scheduleRestart(after: 1, reason: "screen unlocked")
        }
        on(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) {
            $0.scheduleRestart(after: 2, reason: "display configuration changed")
        }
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
        DiagnosticLog.log("shutdown")
        MTBStop()
        engine.reset(now: now())
        mouse.forceRelease()
        filter.stop()
    }

    // MARK: Actions

    func emergencyRelease() {
        engine.reset(now: now())
        mouse.forceRelease()
        DiagnosticLog.log("manual release")
    }

    func restartTrackpad() {
        restartListeners(reason: "manual")
    }

    func testMiddleClick() {
        guard accessibilityOK else { return }
        mouse.gestureClick()
        DiagnosticLog.log("test middle click posted")
        lastAction = "тестовый средний клик отправлен"
    }

    func copyDiagnostics() {
        let text = diagnosticsText()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func openLog() {
        NSWorkspace.shared.open(DiagnosticLog.url)
    }

    func diagnosticsText() -> String {
        statsLock.lock()
        let s = stats
        statsLock.unlock()
        let info = Bundle.main.infoDictionary
        var lines = [
            "Trackpad Middle Drag \(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?"))",
            "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString), model: \(Self.hardwareModel())",
            "app path: \(Bundle.main.bundlePath)",
            "enabled: \(enabled), fingers: \(fingers), tap: \(tapEnabled), click: \(physicalClickEnabled), drag: \(dragEnabled)",
            "sensitivity: \(sensitivityMM) mm, speed: \(speed), invert: \(invert), pressOnTouch: \(pressOnTouch), tapMax: \(Int(tapMaxDurationMS)) ms",
            "onlyInGame: \(onlyInGame) [\(gameMatch)], frontmost: \(frontmostAppName), allowed: \(frontmostAllowed)",
            "accessibility: \(accessibilityOK), input monitoring: \(inputMonitoringOK)",
            "event tap: \(filterRunning)\(filterError.map { " (\($0))" } ?? "")",
            "devices: \(deviceCount)\(multitouchError.map { " error: \($0)" } ?? "")",
            "frames: \(s.frames), max fingers: \(s.maxFingers), stages: \(s.stages.sorted()), invalid touches: \(s.invalidTouches)",
            "phase: \(phase), fingers now: \(fingerCount), middle button down: \(buttonDown)",
            "conflicts: \(conflicts.map(\.id).joined(separator: ", "))",
            "last action: \(lastAction)",
            "--- log ---",
        ]
        lines += DiagnosticLog.recentLines(60)
        return lines.joined(separator: "\n")
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            DiagnosticLog.log("launch at login change failed: \(error)")
        }
        let actual = SMAppService.mainApp.status == .enabled
        if actual != launchAtLogin { launchAtLogin = actual }
    }

    // MARK: Persistence

    private func save() {
        defaults.set(enabled, forKey: "enabled")
        defaults.set(fingers, forKey: "fingers")
        defaults.set(tapEnabled, forKey: "tapEnabled")
        defaults.set(physicalClickEnabled, forKey: "physicalClickEnabled")
        defaults.set(dragEnabled, forKey: "dragEnabled")
        defaults.set(sensitivityMM, forKey: "sensitivityMM")
        defaults.set(speed, forKey: "speed")
        defaults.set(invert, forKey: "invert")
        defaults.set(pressOnTouch, forKey: "pressOnTouch")
        defaults.set(tapMaxDurationMS, forKey: "tapMaxDurationMS")
        defaults.set(onlyInGame, forKey: "onlyInGame")
        defaults.set(gameMatch, forKey: "gameMatch")
        defaults.set(blockScroll, forKey: "blockScroll")
        defaults.set(blockSystemGestures, forKey: "blockSystemGestures")
    }

    private func now() -> Double { ProcessInfo.processInfo.systemUptime }

    private static func hardwareModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "?" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }
}
