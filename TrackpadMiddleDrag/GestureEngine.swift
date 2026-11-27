// GestureEngine.swift
// Platform-independent state machine: raw finger frames in, middle-button
// commands out. Only Foundation is used so this file can be unit tested
// without a trackpad (see Tests/EngineTests/main.swift).
//
// Three ways to get a middle button, like MiddleClick plus dragging:
//   * tap with N fingers           -> middle click (down + up)
//   * physical click with N fingers -> the click is converted to middle (event tap)
//   * move N fingers               -> middle button held while the cursor follows

import Foundation

/// A finger contact in normalized trackpad coordinates (0..1, y grows upward).
struct FingerContact: Equatable {
    var id: Int32
    var x: Double
    var y: Double
}

struct GestureConfig: Equatable {
    /// Master switch combined with permissions and the app filter.
    var active: Bool = true
    /// Number of fingers for all gestures (3 by default, 4 optional).
    var requiredFingers: Int = 3

    // Drag
    var dragEnabled: Bool = true
    /// Distance (mm on the trackpad surface) the finger centroid has to move
    /// before the middle button is pressed. Lower = more sensitive.
    var activationThresholdMM: Double = 2.0
    /// Cursor pixels per millimetre of finger travel.
    var pixelsPerMM: Double = 10.0
    var invert: Bool = false
    /// Press the button as soon as the fingers rest (after settleTime),
    /// without waiting for movement.
    var pressOnTouch: Bool = false

    // Tap
    var tapEnabled: Bool = true
    /// Maximum time from the first finger touching to all fingers lifted.
    var tapMaxDuration: Double = 0.30
    /// Maximum centroid movement for a tap when dragging is disabled.
    var tapMaxMovementMM: Double = 3.0

    // Physical click
    var physicalClickEnabled: Bool = true

    /// Time after the last finger lands during which the centroid is
    /// re-anchored, so uneven finger landing does not count as movement.
    var settleTime: Double = 0.04
    /// If no frames arrive for this long while the button is held, release it.
    var watchdogTimeout: Double = 0.25
}

/// Receives the engine's commands. Called with the engine lock held.
protocol GestureOutput: AnyObject {
    func gestureBeginDrag()
    /// Screen-space delta in pixels (x right, y down).
    func gestureMove(dx: Double, dy: Double)
    func gestureEndDrag()
    /// A complete middle click (down + up) at the current cursor position.
    func gestureClick()
}

enum GesturePhase: Equatable {
    case idle
    /// The required number of fingers is down, waiting for movement.
    case armed
    /// Middle button is held by the drag gesture.
    case dragging
    /// More fingers than required were seen; ignore everything until all
    /// fingers are lifted.
    case blocked
}

enum HardwareClickAction: Equatable {
    /// Let the event through unchanged.
    case pass
    /// Rewrite it into a middle-button event.
    case convertToMiddle
    /// Drop it (the drag gesture already holds the middle button).
    case swallow
}

enum GestureEvent: Equatable {
    case dragBegan, dragEnded, tapClick, hardwareMiddleDown, hardwareMiddleUp
}

struct GestureSnapshot: Equatable {
    var phase: GesturePhase
    var fingerCount: Int
    var lastFrameTime: Double
    var lastDragEndTime: Double
    var hardwareHeld: Bool
}

final class GestureEngine {
    private let lock = NSLock()
    private weak var output: GestureOutput?

    private var config = GestureConfig()

    private var phase: GesturePhase = .idle
    private var ownerDevice: UInt?
    private var fingerIDs: [Int32] = []
    private var armedAt: Double = 0
    private var anchor: (x: Double, y: Double) = (0, 0)   // mm, screen orientation
    private var last: (x: Double, y: Double) = (0, 0)     // mm, screen orientation
    private var lastFrameTime: Double = 0
    private var lastDragEndTime: Double = -1000
    private var fingerCount: Int = 0

    // Touch session: from first finger down to all fingers up.
    private var sessionStart: Double?
    private var sessionSawRequired = false
    private var sessionTooMany = false
    private var sessionDragged = false
    private var sessionMoved = false
    private var sessionHardwareClick = false
    private var lastClickTime: Double = -1000
    private var lastHardwareClickTime: Double = -1000

    // Physical click pairing.
    private var hardwareHeld = false        // converted down sent, waiting for up
    private var swallowNextUp = false

    /// Called (on an arbitrary thread) whenever phase or finger count changes.
    var onChange: ((GestureSnapshot) -> Void)?
    /// Called (on an arbitrary thread) for user-visible actions.
    var onEvent: ((GestureEvent) -> Void)?

    init(output: GestureOutput?) {
        self.output = output
    }

    func setOutput(_ output: GestureOutput?) {
        lock.lock(); defer { lock.unlock() }
        self.output = output
    }

    func update(config newConfig: GestureConfig, now: Double) {
        lock.lock(); defer { lock.unlock() }
        config = newConfig
        if !config.active || !config.dragEnabled {
            endIfDragging(now: now)
            if !config.active && phase != .idle { phase = .idle; ownerDevice = nil; notify() }
        }
    }

    var currentConfig: GestureConfig {
        lock.lock(); defer { lock.unlock() }
        return config
    }

    func snapshot() -> GestureSnapshot {
        lock.lock(); defer { lock.unlock() }
        return makeSnapshot()
    }

    // MARK: - Frames

    /// Feed one frame from one device.
    func process(device: UInt, touches: [FingerContact],
                 surfaceWidthMM: Double, surfaceHeightMM: Double, now: Double) {
        lock.lock(); defer { lock.unlock() }

        // While one device owns a gesture, other devices are ignored.
        if let owner = ownerDevice, owner != device { return }

        lastFrameTime = now
        let previousCount = fingerCount
        let previousPhase = phase
        fingerCount = touches.count
        defer {
            if fingerCount != previousCount || phase != previousPhase { notify() }
        }

        let n = touches.count
        let required = config.requiredFingers

        if n == 0 {
            endIfDragging(now: now)
            finishSession(now: now)
            phase = .idle
            ownerDevice = nil
            fingerIDs = []
            return
        }

        if sessionStart == nil { startSession(now: now) }
        ownerDevice = device

        if !config.active {
            endIfDragging(now: now)
            phase = .idle
            return
        }

        if n > required {
            sessionTooMany = true
            endIfDragging(now: now)
            phase = .blocked
            return
        }
        if phase == .blocked { return }

        if n < required {
            // Lifting a finger ends the drag immediately. The gesture can be
            // re-armed if the user puts the finger back.
            endIfDragging(now: now)
            phase = .idle
            fingerIDs = []
            return
        }

        // Exactly the required number of fingers.
        sessionSawRequired = true
        var cx = 0.0, cy = 0.0
        for t in touches { cx += t.x; cy += t.y }
        cx /= Double(n); cy /= Double(n)
        let point = (x: cx * surfaceWidthMM, y: (1.0 - cy) * surfaceHeightMM)
        let ids = touches.map(\.id).sorted()

        switch phase {
        case .idle, .blocked:
            phase = .armed
            fingerIDs = ids
            armedAt = now
            anchor = point
            last = point

        case .armed:
            if ids != fingerIDs || now - armedAt < config.settleTime {
                // Fingers still landing or a finger was swapped: re-anchor.
                if ids != fingerIDs { armedAt = now }
                fingerIDs = ids
                anchor = point
                last = point
                return
            }
            let dist = hypot(point.x - anchor.x, point.y - anchor.y)
            if dist >= config.tapMaxMovementMM { sessionMoved = true }
            guard config.dragEnabled, !hardwareHeld else { return }
            if config.pressOnTouch || dist >= config.activationThresholdMM {
                phase = .dragging
                sessionDragged = true
                last = point
                output?.gestureBeginDrag()
                onEvent?(.dragBegan)
            }

        case .dragging:
            if ids != fingerIDs {
                // Same count but a different finger set: re-base, no jump.
                fingerIDs = ids
                last = point
                return
            }
            let sign = config.invert ? -1.0 : 1.0
            let dx = (point.x - last.x) * config.pixelsPerMM * sign
            let dy = (point.y - last.y) * config.pixelsPerMM * sign
            last = point
            if dx != 0 || dy != 0 {
                output?.gestureMove(dx: dx, dy: dy)
            }
        }
    }

    /// Call periodically (e.g. 20 Hz). Releases the button if frames stopped
    /// arriving (device disconnected, system sleep, driver hiccup).
    func tick(now: Double) {
        lock.lock(); defer { lock.unlock() }
        guard phase == .dragging || phase == .armed || sessionStart != nil else { return }
        if now - lastFrameTime > config.watchdogTimeout {
            endIfDragging(now: now)
            resetSession()
            phase = .idle
            ownerDevice = nil
            fingerIDs = []
            fingerCount = 0
            notify()
        }
    }

    /// Unconditionally ends any gesture (disable, sleep, quit).
    func reset(now: Double) {
        lock.lock(); defer { lock.unlock() }
        endIfDragging(now: now)
        resetSession()
        phase = .idle
        ownerDevice = nil
        fingerIDs = []
        fingerCount = 0
        notify()
    }

    // MARK: - Physical clicks (called from the event tap)

    /// A physical left/right button press arrived.
    func hardwareButtonDown(now: Double) -> HardwareClickAction {
        lock.lock(); defer { lock.unlock() }
        guard config.active, config.physicalClickEnabled,
              fingerCount == config.requiredFingers else { return .pass }
        sessionHardwareClick = true
        lastHardwareClickTime = now
        if phase == .dragging {
            swallowNextUp = true
            return .swallow
        }
        hardwareHeld = true
        notify()
        onEvent?(.hardwareMiddleDown)
        return .convertToMiddle
    }

    /// A physical left/right button release arrived.
    func hardwareButtonUp(now: Double) -> HardwareClickAction {
        lock.lock(); defer { lock.unlock() }
        if hardwareHeld {
            hardwareHeld = false
            notify()
            onEvent?(.hardwareMiddleUp)
            return .convertToMiddle
        }
        if swallowNextUp {
            swallowNextUp = false
            return .swallow
        }
        return .pass
    }

    // MARK: - Private (lock held)

    private func startSession(now: Double) {
        sessionStart = now
        sessionSawRequired = false
        sessionTooMany = false
        sessionDragged = false
        sessionMoved = false
        sessionHardwareClick = false
    }

    private func resetSession() {
        sessionStart = nil
    }

    /// All fingers lifted: decide whether it was a tap.
    private func finishSession(now: Double) {
        defer { resetSession() }
        guard let start = sessionStart,
              config.active, config.tapEnabled,
              sessionSawRequired, !sessionTooMany, !sessionDragged, !sessionMoved,
              !sessionHardwareClick, !hardwareHeld,
              now - start <= config.tapMaxDuration,
              now - lastHardwareClickTime > config.tapMaxDuration * 0.75,
              now - lastClickTime > config.tapMaxDuration * 0.3 else { return }
        lastClickTime = now
        output?.gestureClick()
        onEvent?(.tapClick)
    }

    private func endIfDragging(now: Double) {
        if phase == .dragging {
            phase = .idle
            lastDragEndTime = now
            output?.gestureEndDrag()
            onEvent?(.dragEnded)
        }
    }

    private func makeSnapshot() -> GestureSnapshot {
        GestureSnapshot(phase: phase, fingerCount: fingerCount,
                        lastFrameTime: lastFrameTime, lastDragEndTime: lastDragEndTime,
                        hardwareHeld: hardwareHeld)
    }

    private func notify() {
        onChange?(makeSnapshot())
    }
}
