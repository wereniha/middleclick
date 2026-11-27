// Tests/EngineTests/main.swift
// Plain executable test for GestureEngine (no XCTest needed, runs in CI):
//   swiftc -O TrackpadMiddleDrag/GestureEngine.swift Tests/EngineTests/main.swift -o engine-tests
//   ./engine-tests

import Foundation

final class Recorder: GestureOutput {
    var events: [String] = []
    var downs = 0, ups = 0
    var totalDX = 0.0, totalDY = 0.0
    func gestureBeginDrag() { downs += 1; events.append("down") }
    func gestureMove(dx: Double, dy: Double) { totalDX += dx; totalDY += dy; events.append("move") }
    func gestureEndDrag() { ups += 1; events.append("up") }
    var isDown: Bool { downs > ups }
}

var failures = 0
var checks = 0
func expect(_ cond: @autoclosure () -> Bool, _ msg: String, line: Int = #line) {
    checks += 1
    if !cond() { failures += 1; print("FAIL (line \(line)): \(msg)") }
}
func near(_ a: Double, _ b: Double, _ eps: Double = 1e-6) -> Bool { abs(a - b) < eps }

// Trackpad 100 x 50 mm makes the numbers easy: 0.01 normalized x = 1 mm.
let W = 100.0, H = 50.0

final class Harness {
    let rec = Recorder()
    let engine: GestureEngine
    var t = 0.0
    init(_ configure: (inout GestureConfig) -> Void = { _ in }) {
        engine = GestureEngine(output: nil)
        engine.setOutput(rec)
        var c = GestureConfig()
        c.activationThresholdMM = 2.0
        c.pixelsPerMM = 10.0
        c.settleTime = 0.04
        configure(&c)
        engine.update(config: c, now: 0)
    }
    /// n fingers centred at (x, y) normalized, ids starting at idBase.
    func frame(_ n: Int, x: Double = 0.5, y: Double = 0.5, idBase: Int32 = 1,
               device: UInt = 1, dt: Double = 0.01) {
        t += dt
        let touches = (0..<n).map { i in
            FingerContact(id: idBase + Int32(i), x: x + Double(i) * 0.05 - Double(n - 1) * 0.025, y: y)
        }
        engine.process(device: device, touches: touches, surfaceWidthMM: W, surfaceHeightMM: H, now: t)
    }
    var phase: GesturePhase { engine.snapshot().phase }
}

// 1. Fingers landing one by one without movement: no button press.
do {
    let h = Harness()
    h.frame(1); h.frame(2); h.frame(3); h.frame(3); h.frame(3); h.frame(3); h.frame(3); h.frame(3)
    expect(h.rec.downs == 0, "no press without movement")
    expect(h.phase == .armed, "armed with three fingers")
    h.frame(0)
    expect(h.phase == .idle && h.rec.ups == 0, "idle after lift, no stray up")
}

// 2. Movement past the threshold presses once; moves follow; lift releases once.
do {
    let h = Harness()
    for _ in 0..<6 { h.frame(3, x: 0.5) }              // settle (60 ms)
    h.frame(3, x: 0.51)                                 // 1 mm: below threshold
    expect(h.rec.downs == 0, "below threshold no press")
    h.frame(3, x: 0.53)                                 // 3 mm from anchor: press
    expect(h.rec.downs == 1 && h.phase == .dragging, "press after threshold")
    h.frame(3, x: 0.54)                                 // +1 mm -> +10 px
    h.frame(3, x: 0.54, y: 0.48)                        // y down on pad = +1 mm screen down -> +10 px
    expect(near(h.rec.totalDX, 10), "dx 10 px, got \(h.rec.totalDX)")
    expect(near(h.rec.totalDY, 10), "dy 10 px (screen y down), got \(h.rec.totalDY)")
    h.frame(2, x: 0.54)                                 // one finger lifted
    expect(h.rec.ups == 1 && !h.rec.isDown, "release when a finger lifts")
    h.frame(1); h.frame(0)
    expect(h.rec.ups == 1, "exactly one up")
}

// 3. Four fingers: never press, and lifting back to three stays blocked.
do {
    let h = Harness()
    h.frame(4); h.frame(4, x: 0.6); h.frame(3, x: 0.7); h.frame(3, x: 0.8); h.frame(3, x: 0.9)
    expect(h.rec.downs == 0 && h.phase == .blocked, "4-finger gesture blocked, got \(h.phase)")
    h.frame(0)
    expect(h.phase == .idle, "unblocked after full lift")
}

// 4. Fourth finger during a drag releases immediately.
do {
    let h = Harness()
    for _ in 0..<6 { h.frame(3) }
    h.frame(3, x: 0.6)
    expect(h.rec.isDown, "dragging")
    h.frame(4, x: 0.6)
    expect(!h.rec.isDown && h.phase == .blocked, "released and blocked on 4th finger")
}

// 5. Watchdog: frames stop while dragging -> release.
do {
    let h = Harness()
    for _ in 0..<6 { h.frame(3) }
    h.frame(3, x: 0.6)
    expect(h.rec.isDown, "dragging before watchdog")
    h.engine.tick(now: h.t + 0.1)
    expect(h.rec.isDown, "still down within timeout")
    h.engine.tick(now: h.t + 0.5)
    expect(!h.rec.isDown && h.phase == .idle, "watchdog released")
}

// 6. Disabling while dragging releases.
do {
    let h = Harness()
    for _ in 0..<6 { h.frame(3) }
    h.frame(3, x: 0.6)
    var c = h.engine.currentConfig
    c.active = false
    h.engine.update(config: c, now: h.t)
    expect(!h.rec.isDown, "release on disable")
    h.frame(3, x: 0.7); h.frame(3, x: 0.8)
    expect(h.rec.downs == 1, "no press while disabled")
}

// 7. Jitter while fingers land (inside settle time) is not movement.
do {
    let h = Harness()
    h.frame(3, x: 0.50, dt: 0.005)
    h.frame(3, x: 0.56, dt: 0.005)   // big jump at 10 ms: re-anchor
    h.frame(3, x: 0.50, dt: 0.005)   // back at 15 ms: re-anchor
    h.frame(3, x: 0.50, dt: 0.04)    // settled
    h.frame(3, x: 0.51)
    expect(h.rec.downs == 0, "settle jitter ignored")
}

// 8. Invert.
do {
    let h = Harness { $0.invert = true }
    for _ in 0..<6 { h.frame(3) }
    h.frame(3, x: 0.53)
    h.frame(3, x: 0.55)
    expect(near(h.rec.totalDX, -20), "inverted dx, got \(h.rec.totalDX)")
}

// 9. A second device is ignored while the first owns the gesture.
do {
    let h = Harness()
    for _ in 0..<6 { h.frame(3) }
    h.frame(3, x: 0.6)
    h.frame(0, device: 2)            // other trackpad reports no fingers
    expect(h.rec.isDown, "other device cannot end the drag")
    h.frame(0, device: 1)
    expect(!h.rec.isDown, "owner device ends the drag")
}

// 10. Press on touch.
do {
    let h = Harness { $0.pressOnTouch = true }
    h.frame(3); h.frame(3)
    expect(h.rec.downs == 0, "waits for settle time")
    for _ in 0..<5 { h.frame(3) }
    expect(h.rec.downs == 1, "pressed without movement")
    h.frame(0)
    expect(h.rec.ups == 1, "released")
}

// 11. Finger swap with the same count during drag: no jump.
do {
    let h = Harness()
    for _ in 0..<6 { h.frame(3) }
    h.frame(3, x: 0.53)
    let before = h.rec.totalDX
    h.frame(3, x: 0.80, idBase: 10)  // different finger ids, centroid jumps
    expect(near(h.rec.totalDX, before), "no jump on finger swap")
    h.frame(3, x: 0.81, idBase: 10)
    expect(near(h.rec.totalDX, before + 10), "continues after swap")
}

// 12. Re-grip: drag, lift to two, put third finger back, drag again.
do {
    let h = Harness()
    for _ in 0..<6 { h.frame(3) }
    h.frame(3, x: 0.6)
    h.frame(2, x: 0.6)
    for _ in 0..<6 { h.frame(3, x: 0.6) }
    h.frame(3, x: 0.7)
    h.frame(0)
    expect(h.rec.downs == 2 && h.rec.ups == 2, "two balanced drags")
}

// 13. Randomised stress: down/up always balanced, never ends pressed.
do {
    var rng = SystemRandomNumberGenerator()
    for _ in 0..<500 {
        let h = Harness { $0.pressOnTouch = Bool.random(using: &rng) }
        for _ in 0..<200 {
            let r = Int.random(in: 0..<10, using: &rng)
            switch r {
            case 0: h.engine.tick(now: h.t + Double.random(in: 0...1, using: &rng))
            case 1: h.frame(Int.random(in: 0...5, using: &rng), device: UInt.random(in: 1...2, using: &rng))
            default: h.frame(3, x: Double.random(in: 0.2...0.8, using: &rng),
                             y: Double.random(in: 0.2...0.8, using: &rng))
            }
            let d = h.rec.downs - h.rec.ups
            if d < 0 || d > 1 { expect(false, "unbalanced down/up: \(h.rec.events.suffix(10))"); break }
        }
        h.engine.reset(now: h.t)
        expect(h.rec.downs == h.rec.ups, "balanced after reset")
    }
}

print("\(checks - failures)/\(checks) checks passed")
exit(failures == 0 ? 0 : 1)
