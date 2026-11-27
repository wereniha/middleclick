// GestureEngine.swift
// Platform-independent state machine: raw finger frames in, middle-button
// drag commands out. Only Foundation is used so this file can be unit tested
// without a trackpad (see Tests/GestureEngineTests.swift).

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
    var requiredFingers: Int = 3
    /// Distance (mm on the trackpad surface) the 3-finger centroid has to move
    /// before the middle button is pressed. Lower = more sensitive.
    var activationThresholdMM: Double = 1.5
    /// Cursor pixels per millimetre of finger travel.
    var pixelsPerMM: Double = 10.0
    var invert: Bool = false
    /// Press the button as soon as three fingers rest (after settleTime),
    /// without waiting for movement.
    var pressOnTouch: Bool = false
    /// Time after the third finger lands during which the centroid is
    /// re-anchored, so uneven finger landing does not count as movement.
    var settleTime: Double = 0.04
    /// If no frames arrive for this long while the button is held, release it.
    var watchdogTimeout: Double = 0.25
}

/// Receives the engine's commands. Implemented by MouseEmulator on macOS and by
/// a recorder in tests. Called with the engine lock held, on the caller's thread.
protocol GestureOutput: AnyObject {
    func gestureBeginDrag()
    /// Screen-space delta in pixels (x right, y down).
    func gestureMove(dx: Double, dy: Double)
    func gestureEndDrag()
}

enum GesturePhase: Equatable {
    case idle
    /// Three fingers are down, waiting for movement past the threshold.
    case armed
    /// Middle button is held.
    case dragging
    /// More fingers than required were seen; ignore everything until all
    /// fingers are lifted (prevents a 4-finger system gesture from turning
    /// into a drag when one finger lifts early).
    case blocked
}

struct GestureSnapshot: Equatable {
    var phase: GesturePhase
    var fingerCount: Int
    var lastFrameTime: Double
    var lastDragEndTime: Double
}

final class GestureEngine {
    private let lock = NSLock()
    private weak var output: GestureOutput?

    private var config = GestureConfig()

    private var phase: GesturePhase = .idle
    private var ownerDevice: UInt?          // device that owns the current gesture
    private var fingerIDs: [Int32] = []
    private var armedAt: Double = 0
    private var anchor: (x: Double, y: Double) = (0, 0)   // mm, screen orientation
    private var last: (x: Double, y: Double) = (0, 0)     // mm, screen orientation
    private var lastFrameTime: Double = 0
    private var lastDragEndTime: Double = -1000
    private var fingerCount: Int = 0

    /// Called (on an arbitrary thread) whenever phase or finger count changes.
    var onChange: ((GestureSnapshot) -> Void)?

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
        if !config.active {
            endIfDragging(now: now)
            if phase != .idle { phase = .idle; ownerDevice = nil; notify() }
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

        if !config.active {
            endIfDragging(now: now)
            phase = .idle
            ownerDevice = nil
            return
        }

        if n == 0 {
            endIfDragging(now: now)
            phase = .idle
            ownerDevice = nil
            fingerIDs = []
            return
        }

        if phase == .blocked { return }

        if n > config.requiredFingers {
            endIfDragging(now: now)
            phase = .blocked
            ownerDevice = device
            return
        }

        if n < config.requiredFingers {
            // Lifting fingers ends the drag immediately. The gesture can be
            // re-armed if the user puts the third finger back.
            endIfDragging(now: now)
            phase = .idle
            ownerDevice = device
            fingerIDs = []
            return
        }

        // Exactly the required number of fingers.
        var cx = 0.0, cy = 0.0
        for t in touches {
            cx += t.x
            cy += t.y
        }
        cx /= Double(n); cy /= Double(n)
        // Convert to millimetres with screen orientation (y down).
        let point = (x: cx * surfaceWidthMM, y: (1.0 - cy) * surfaceHeightMM)
        let ids = touches.map(\.id).sorted()

        switch phase {
        case .idle, .blocked:
            phase = .armed
            ownerDevice = device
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
            if config.pressOnTouch || dist >= config.activationThresholdMM {
                phase = .dragging
                last = point
                output?.gestureBeginDrag()
            }

        case .dragging:
            if ids != fingerIDs {
                // Same count but a different finger set (very fast swap).
                // Re-base to avoid a jump, keep the button held.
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
        guard phase == .dragging || phase == .armed else { return }
        if now - lastFrameTime > config.watchdogTimeout {
            endIfDragging(now: now)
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
        phase = .idle
        ownerDevice = nil
        fingerIDs = []
        fingerCount = 0
        notify()
    }

    // MARK: - Private (lock held)

    private func endIfDragging(now: Double) {
        if phase == .dragging {
            phase = .idle
            lastDragEndTime = now
            output?.gestureEndDrag()
        }
    }

    private func makeSnapshot() -> GestureSnapshot {
        GestureSnapshot(phase: phase, fingerCount: fingerCount,
                        lastFrameTime: lastFrameTime, lastDragEndTime: lastDragEndTime)
    }

    private func notify() {
        onChange?(makeSnapshot())
    }
}
