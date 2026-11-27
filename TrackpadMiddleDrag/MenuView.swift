// MenuView.swift
// Contents of the menu bar popover.

import SwiftUI

struct MenuView: View {
    @EnvironmentObject var c: AppController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider()

            Toggle("Включено", isOn: $c.enabled)
            Toggle("Управление тремя пальцами", isOn: $c.threeFingerControl)
                .disabled(!c.enabled)

            Divider()

            sliderRow(title: "Чувствительность (порог начала)",
                      value: $c.sensitivityMM, range: 0.3...6, step: 0.1,
                      label: String(format: "%.1f мм", c.sensitivityMM),
                      hint: "Сколько нужно сдвинуть пальцы, прежде чем зажмётся средняя кнопка. Меньше — чувствительнее.")
                .disabled(c.pressOnTouch)
            sliderRow(title: "Скорость перемещения",
                      value: $c.speed, range: 0.25...4, step: 0.05,
                      label: String(format: "×%.2f", c.speed),
                      hint: nil)

            Toggle("Инвертировать направление", isOn: $c.invert)
            Toggle("Зажимать кнопку сразу при касании", isOn: $c.pressOnTouch)

            Divider()

            Toggle("Только когда активна игра", isOn: $c.onlyInGame)
            if c.onlyInGame {
                HStack {
                    Text("Имя приложения:").foregroundStyle(.secondary)
                    TextField("hoi4, Hearts of Iron", text: $c.gameMatch)
                        .textFieldStyle(.roundedBorder)
                }
                .font(.caption)
            }
            Toggle("Блокировать прокрутку во время жеста", isOn: $c.blockScroll)
            Toggle("Блокировать системные жесты (эксперимент.)", isOn: $c.blockSystemGestures)

            Divider()
            diagnostics

            if !c.accessibilityOK || !c.conflicts.isEmpty {
                Divider()
                warnings
            }

            Divider()
            HStack {
                Button("Отпустить кнопку") { c.emergencyRelease() }
                    .help("Принудительно отправить Middle Mouse Up")
                Button("Перезапуск трекпада") { c.restartTrackpad() }
                Spacer()
            }
            HStack {
                Toggle("Запуск при входе", isOn: $c.launchAtLogin)
                Spacer()
                Button("Инструкция") {
                    openWindow(id: "help")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Button("Выход") { NSApp.terminate(nil) }
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(14)
        .frame(width: 360)
        .onAppear {
            c.refreshPermissions()
            c.refreshConflicts()
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text("Trackpad Middle Drag").font(.headline)
                Text(statusText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Диагностика").font(.caption).bold()
            row("Трекпадов найдено", c.deviceCount > 0 ? "\(c.deviceCount)" : "0")
            row("Данные касаний", c.framesReceived ? "поступают" : "ещё не было касаний")
            row("Пальцев на трекпаде", "\(c.fingerCount)")
            row("Средняя кнопка", c.buttonDown ? "ЗАЖАТА" : "отпущена")
            row("Фильтр событий", c.filterRunning ? "работает" : "выключен")
            if c.onlyInGame {
                row("Активное приложение", c.frontmostAppName.isEmpty ? "—" : c.frontmostAppName)
            }
            if let err = c.multitouchError {
                Text("MultitouchSupport: \(err)").font(.caption).foregroundStyle(.red)
            }
        }
    }

    private var warnings: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !c.accessibilityOK {
                Text("Нет разрешения «Универсальный доступ». Без него приложение не может нажимать среднюю кнопку.")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Запросить") { Permissions.requestAccessibility() }
                    Button("Открыть настройки") { Permissions.openAccessibilitySettings() }
                }
            }
            if !c.conflicts.isEmpty {
                Text("Конфликтующие системные жесты:").font(.caption).bold()
                ForEach(c.conflicts) { conflict in
                    VStack(alignment: .leading, spacing: 1) {
                        Text("• " + conflict.title).font(.caption)
                        Text(conflict.fix).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Button("Настройки трекпада") { Permissions.openTrackpadSettings() }
                    Button("Указатель") { Permissions.openPointerAccessibilitySettings() }
                    Button("Проверить") { c.refreshConflicts() }
                }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.caption)
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           step: Double, label: String, hint: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(label).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
            if let hint {
                Text(hint).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var statusColor: Color {
        switch c.status {
        case .disabled: return .gray
        case .needsPermission, .noTrackpad: return .orange
        case .paused: return .yellow
        case .idle: return .green
        case .armed: return .blue
        case .dragging: return .purple
        }
    }

    private var statusText: String {
        switch c.status {
        case .disabled: return "Выключено"
        case .needsPermission: return "Нужно разрешение"
        case .noTrackpad: return "Трекпад не найден"
        case .paused: return "Пауза: активна другая программа"
        case .idle: return "Готово — коснитесь тремя пальцами"
        case .armed: return "Три пальца на трекпаде"
        case .dragging: return "Средняя кнопка зажата, перетаскивание"
        }
    }
}
