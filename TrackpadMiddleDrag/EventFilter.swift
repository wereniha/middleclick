// EventFilter.swift
// Optional active CGEventTap. It does not read finger data (CGEvent has no
// public multitouch fields); it only removes side effects while the
// three-finger gesture is in progress:
//   * scroll-wheel events (in HOI4 the wheel zooms the map; two fingers that
//     land before the third would otherwise zoom),
//   * hardware cursor movement that would fight with our synthetic drag,
//   * optionally, system gesture events (experimental).

import CoreGraphics
import Foundation

struct FilterPolicy {
    var blockScroll = true
    var blockSystemGestures = false
}

final class EventFilter {
    /// Provides the current gesture state. Must be fast and thread-safe.
    var stateProvider: (() -> GestureSnapshot)?
    var policy = FilterPolicy()

    /// Seconds after a drag ends during which scrolling is still dropped
    /// (fingers rarely lift at the same instant; momentum scrolling).
    var scrollGraceAfterDrag: Double = 0.35

    private var tap: CFMachPort?
    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private(set) var isRunning = false

    // Raw NSEvent types that are not exposed as CGEventType cases.
    private static let gestureTypes: [UInt32] = [
        18, // rotate
        19, // beginGesture
        20, // endGesture
        29, // gesture
        30, // magnify
        31, // swipe
        32, // smartMagnify
        33, // quickLook
    ]

    /// Returns false if the tap could not be created (usually missing
    /// Accessibility permission).
    @discardableResult
    func start() -> Bool {
        if isRunning { return true }

        var mask: CGEventMask = 0
        mask |= CGEventMask(1) << CGEventType.scrollWheel.rawValue
        mask |= CGEventMask(1) << CGEventType.mouseMoved.rawValue
        for t in Self.gestureTypes { mask |= CGEventMask(1) << CGEventMask(t) }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                          place: .headInsertEventTap,
                                          options: .defaultTap,
                                          eventsOfInterest: mask,
                                          callback: eventFilterCallback,
                                          userInfo: refcon) else {
            return false
        }
        self.tap = tap

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            let rl = CFRunLoopGetCurrent()
            self?.runLoop = rl
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "TrackpadMiddleDrag.EventFilter"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        self.thread = thread
        isRunning = true
        return true
    }

    func stop() {
        guard isRunning else { return }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let runLoop { CFRunLoopStop(runLoop) }
        tap = nil
        runLoop = nil
        thread = nil
        isRunning = false
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }
        guard let state = stateProvider?() else { return Unmanaged.passUnretained(event) }

        let now = ProcessInfo.processInfo.systemUptime
        // armed/dragging only happen while the engine is active (enabled,
        // permissions granted, allowed app in front).
        let gestureInProgress = state.phase == .armed || state.phase == .dragging

        switch type {
        case .scrollWheel:
            guard policy.blockScroll else { break }
            if gestureInProgress || now - state.lastDragEndTime < scrollGraceAfterDrag {
                return nil
            }
            // Drop momentum (inertia) scrolling that started during the drag.
            let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
            if momentum != 0 && now - state.lastDragEndTime < 1.5 { return nil }

        case .mouseMoved:
            if state.phase == .dragging { return nil }

        default:
            if policy.blockSystemGestures && gestureInProgress { return nil }
        }
        return Unmanaged.passUnretained(event)
    }
}

private func eventFilterCallback(proxy: CGEventTapProxy,
                                 type: CGEventType,
                                 event: CGEvent,
                                 refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let filter = Unmanaged<EventFilter>.fromOpaque(refcon).takeUnretainedValue()
    return filter.handle(type: type, event: event)
}
