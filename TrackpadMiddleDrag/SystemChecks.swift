// SystemChecks.swift
// Permission status and detection of conflicting macOS trackpad gestures.

import AppKit
import ApplicationServices
import CoreGraphics

enum Permissions {
    /// Accessibility: required to post synthetic mouse events (CGEventPost)
    /// and to create the active event tap.
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    /// Input Monitoring: some macOS versions also ask for it for event taps.
    static var inputMonitoringGranted: Bool { CGPreflightListenEventAccess() }

    static func requestAccessibility() {
        // Value of kAXTrustedCheckOptionPrompt (its Swift type differs between SDKs).
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        _ = CGRequestPostEventAccess()
    }

    static func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    static func openTrackpadSettings() {
        if !open("x-apple.systempreferences:com.apple.Trackpad-Settings.extension") {
            open("x-apple.systempreferences:com.apple.preference.trackpad")
        }
    }

    static func openPointerAccessibilitySettings() {
        if !open("x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Pointer") {
            open("x-apple.systempreferences:com.apple.preference.universalaccess")
        }
    }

    @discardableResult
    private static func open(_ string: String) -> Bool {
        guard let url = URL(string: string) else { return false }
        return NSWorkspace.shared.open(url)
    }
}

struct GestureConflict: Identifiable, Equatable {
    let id: String
    let title: String
    let fix: String
}

enum ConflictDetector {
    // Built-in trackpad and Magic Trackpad keep separate preference domains.
    private static let domains = [
        "com.apple.AppleMultitouchTrackpad",
        "com.apple.driver.AppleBluetoothMultitouch.trackpad",
    ]

    private static func intValue(_ key: String) -> Int? {
        for domain in domains {
            if let v = CFPreferencesCopyValue(key as CFString, domain as CFString,
                                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost) {
                if let n = v as? NSNumber { return n.intValue }
            }
        }
        return nil
    }

    /// Best-effort: reads the preference keys macOS uses for trackpad
    /// gestures. Values: 0 = off / moved to another finger count, non-zero = on.
    static func detect(fingers: Int) -> [GestureConflict] {
        var result: [GestureConflict] = []
        func on(_ key: String) -> Bool { (intValue(key) ?? 0) != 0 }
        if fingers == 3 {
            if on("TrackpadThreeFingerDrag") {
                result.append(.init(id: "drag",
                                    title: "Включено «Перетягивание тремя пальцами»",
                                    fix: "Универсальный доступ → Управление указателем → Параметры трекпада: выключите перетягивание или выберите другой способ."))
            }
            if on("TrackpadThreeFingerHorizSwipeGesture") {
                result.append(.init(id: "hswipe",
                                    title: "Смахивание между полноэкранными приложениями тремя пальцами",
                                    fix: "Трекпад → Другие жесты: выберите «четырьмя пальцами» или «Выкл»."))
            }
            if on("TrackpadThreeFingerVertSwipeGesture") {
                result.append(.init(id: "vswipe",
                                    title: "Mission Control / App Exposé тремя пальцами",
                                    fix: "Трекпад → Другие жесты: для Mission Control и App Exposé выберите «четырьмя пальцами» или «Выкл»."))
            }
            if on("TrackpadThreeFingerTapGesture") {
                result.append(.init(id: "tap",
                                    title: "Поиск по касанию тремя пальцами",
                                    fix: "Трекпад → Выбор и нажатие → «Поиск и детекторы данных»: выберите «Нажатие с усилием одним пальцем»."))
            }
        } else if fingers == 4 {
            if on("TrackpadFourFingerHorizSwipeGesture") {
                result.append(.init(id: "hswipe4",
                                    title: "Смахивание между полноэкранными приложениями четырьмя пальцами",
                                    fix: "Трекпад → Другие жесты: выберите «тремя пальцами» или «Выкл»."))
            }
            if on("TrackpadFourFingerVertSwipeGesture") {
                result.append(.init(id: "vswipe4",
                                    title: "Mission Control / App Exposé четырьмя пальцами",
                                    fix: "Трекпад → Другие жесты: выберите «тремя пальцами» или «Выкл»."))
            }
        }
        return result
    }
}
