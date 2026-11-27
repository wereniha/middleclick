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
    /// gestures. Values: 0 = off / moved to four fingers, non-zero = three fingers.
    static func detect() -> [GestureConflict] {
        var result: [GestureConflict] = []
        if (intValue("TrackpadThreeFingerDrag") ?? 0) != 0 {
            result.append(.init(id: "drag",
                                title: "Включено «Перетягивание тремя пальцами»",
                                fix: "Универсальный доступ → Управление указателем → Параметры трекпада: выключите перетягивание или выберите другой способ."))
        }
        if (intValue("TrackpadThreeFingerHorizSwipeGesture") ?? 0) != 0 {
            result.append(.init(id: "hswipe",
                                title: "Смахивание между полноэкранными приложениями тремя пальцами",
                                fix: "Трекпад → Другие жесты: выберите «четырьмя пальцами» или «Выкл»."))
        }
        if (intValue("TrackpadThreeFingerVertSwipeGesture") ?? 0) != 0 {
            result.append(.init(id: "vswipe",
                                title: "Mission Control / Exposé тремя пальцами",
                                fix: "Трекпад → Другие жесты: для Mission Control и Exposé выберите «четырьмя пальцами» или «Выкл»."))
        }
        if (intValue("TrackpadThreeFingerTapGesture") ?? 0) != 0 {
            result.append(.init(id: "tap",
                                title: "Поиск по касанию тремя пальцами",
                                fix: "Трекпад → Выбор и нажатие → «Поиск и детекторы данных»: выберите «Нажатие с усилием одним пальцем»."))
        }
        return result
    }
}
