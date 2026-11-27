// TrackpadMiddleDragApp.swift
// Menu bar application entry point.

import AppKit
import SwiftUI

@MainActor
enum Shared {
    static let controller = AppController()
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Create the controller at launch, not when the menu is first opened.
        _ = Shared.controller
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Never leave the virtual middle button pressed.
        Shared.controller.shutdown()
    }
}

@main
struct TrackpadMiddleDragApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var controller = Shared.controller

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(controller)
        } label: {
            Image(systemName: controller.menuBarSymbol)
        }
        .menuBarExtraStyle(.window)

        Window("Инструкция — Trackpad Middle Drag", id: "help") {
            HelpView()
                .environmentObject(controller)
        }
        .windowResizability(.contentSize)
    }
}
