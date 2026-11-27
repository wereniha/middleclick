// MouseEmulator.swift
// Posts synthetic middle-button events with Core Graphics.

import CoreGraphics
import Foundation

/// Value written into kCGEventSourceUserData of every event we post, so our
/// own event tap can recognise and pass them through.
let syntheticEventMarker: Int64 = 0x4D_44_52_47 // "MDRG"

final class MouseEmulator: GestureOutput {
    private let source: CGEventSource?
    // gesture* calls come from the multitouch thread (under the engine lock),
    // forceRelease from the main thread.
    private let lock = NSRecursiveLock()
    private(set) var isButtonDown = false
    private var position: CGPoint = .zero
    private var remainderX: Double = 0
    private var remainderY: Double = 0

    /// Called after the button state changes (on the posting thread).
    var onButtonStateChange: ((Bool) -> Void)?

    init() {
        source = CGEventSource(stateID: .hidSystemState)
        // Do not suppress the user's real input after each synthetic event.
        source?.localEventsSuppressionInterval = 0
    }

    // MARK: GestureOutput

    func gestureBeginDrag() {
        lock.lock(); defer { lock.unlock() }
        position = currentCursorLocation()
        remainderX = 0
        remainderY = 0
        post(type: .otherMouseDown, at: position, dx: 0, dy: 0)
        isButtonDown = true
        onButtonStateChange?(true)
    }

    func gestureMove(dx: Double, dy: Double) {
        lock.lock(); defer { lock.unlock() }
        guard isButtonDown else { return }
        // Integer deltas for games that read relative motion; keep the
        // fractional part so slow movement is not lost.
        let totalX = dx + remainderX
        let totalY = dy + remainderY
        let ix = totalX.rounded(.towardZero)
        let iy = totalY.rounded(.towardZero)
        remainderX = totalX - ix
        remainderY = totalY - iy

        let target = CGPoint(x: position.x + dx, y: position.y + dy)
        position = clampToDisplays(target, from: position)
        post(type: .otherMouseDragged, at: position, dx: Int64(ix), dy: Int64(iy))
    }

    func gestureEndDrag() {
        lock.lock(); defer { lock.unlock() }
        guard isButtonDown else { return }
        post(type: .otherMouseUp, at: position, dx: 0, dy: 0)
        isButtonDown = false
        onButtonStateChange?(false)
    }

    func gestureClick() {
        lock.lock(); defer { lock.unlock() }
        guard !isButtonDown else { return }
        let p = currentCursorLocation()
        post(type: .otherMouseDown, at: p, dx: 0, dy: 0)
        post(type: .otherMouseUp, at: p, dx: 0, dy: 0)
    }

    /// Emergency release: posts Middle Up even if we think it is not pressed.
    /// Posting an extra "up" is harmless.
    func forceRelease() {
        lock.lock(); defer { lock.unlock() }
        post(type: .otherMouseUp, at: currentCursorLocation(), dx: 0, dy: 0)
        if isButtonDown {
            isButtonDown = false
            onButtonStateChange?(false)
        }
    }

    // MARK: Private

    private func post(type: CGEventType, at point: CGPoint, dx: Int64, dy: Int64) {
        guard let event = CGEvent(mouseEventSource: source,
                                  mouseType: type,
                                  mouseCursorPosition: point,
                                  mouseButton: .center) else { return }
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(CGMouseButton.center.rawValue))
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.setIntegerValueField(.mouseEventDeltaX, value: dx)
        event.setIntegerValueField(.mouseEventDeltaY, value: dy)
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        event.post(tap: .cghidEventTap)
    }

    private func currentCursorLocation() -> CGPoint {
        CGEvent(source: nil)?.location ?? position
    }

    /// Keeps the cursor on an existing display (multi-monitor aware).
    private func clampToDisplays(_ p: CGPoint, from old: CGPoint) -> CGPoint {
        if displayContains(p) { return p }
        // Clamp inside the display the cursor is currently on.
        var bounds = CGDisplayBounds(CGMainDisplayID())
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        if CGGetDisplaysWithPoint(old, 1, &id, &count) == .success, count > 0 {
            bounds = CGDisplayBounds(id)
        }
        return CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX - 1),
                       y: min(max(p.y, bounds.minY), bounds.maxY - 1))
    }

    private func displayContains(_ p: CGPoint) -> Bool {
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        return CGGetDisplaysWithPoint(p, 1, &id, &count) == .success && count > 0
    }
}
