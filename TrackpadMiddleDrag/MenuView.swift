// MenuView.swift
// Contents of the menu bar popover.

import SwiftUI

struct MenuView: View {
    @EnvironmentObject var c: AppController
    @Environment(\.openWindow) private var openWindow
    @State private var showAdvanced = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            Divider()

            Toggle("Включено", isOn: $c.enabled)

            HStack {
                Text("Пальцев")
                Spacer()
                Picker("", selection: $c.fingers) {
                    Text("3").tag(3)
                    Text("4").tag(4)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 110)
            }

            Toggle("Касание → средний клик", isOn: $c.tapEnabled)
            Toggle("Нажатие → средний клик", isOn: $c.physicalClickEnabled)
            Toggle("Движение → перетаскивание средней кнопкой", isOn: $c.dragEnabled)

            if c.dragEnabled {
                sliderRow(title: "Порог начала перетаскивания",
                          value: $c.sensitivityMM, range: 0.5...6, step: 0.1,
                          label: String(format: "%.1f мм", c.sensitivityMM))
                    .disabled(c.pressOnTouch)
                sliderRow(title: "Скорость перемещения",
                          value: $c.speed, range: 0.25...4, step: 0.05,
                          label: String(format: "×%.2f", c.speed))
            }

            DisclosureGroup("Дополнительно", isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 8) {
                    if c.tapEnabled {
                        sliderRow(title: "Макс. длительность касания",
                                  value: $c.tapMaxDurationMS, range: 100...600, step: 10,
                                  label: "\(Int(c.tapMaxDurationMS)) мс")
                    }
                    Toggle("Инвертировать направление", isOn: $c.invert)
                    Toggle("Зажимать кнопку сразу при касании", isOn: $c.pressOnTouch)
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
                    Toggle("Блокировать системные жесты (эксперимент)", isOn: $c.blockSystemGestures)
                }
                .padding(.top, 4)
            }

            Divider()
            diagnostics

            if !c.accessibilityOK || !c.conflicts.isEmpty || c.filterError != nil {
                Divider()
                warnings
            }

            Divider()
            HStack {
                Button("Тест клика") { c.testMiddleClick() }
                    .help("Отправить средний клик в точку под курсором")
                Button("Отпустить кнопку") { c.emergencyRelease() }
                    .help("Принудительно отправить Middle Mouse Up")
                Button("Перезапуск") { c.restartTrackpad() }
                    .help("Заново подключиться к трекпадам")
            }
            HStack {
                Button(copied ? "Скопировано" : "Скопировать диагностику") {
                    c.copyDiagnostics()
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                }
                Button("Журнал") { c.openLog() }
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
        .frame(width: 370)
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
            row("Трекпадов найдено", "\(c.deviceCount)")
            row("Кадров касаний получено", c.framesReceived == 0 ? "0 (коснитесь трекпада)" : "\(c.framesReceived)")
            row("Пальцев на трекпаде", "\(c.fingerCount)")
            row("Средняя кнопка", c.buttonDown ? "ЗАЖАТА" : "отпущена")
            row("Перехват нажатий", c.filterRunning ? "работает" : "выключен")
            row("Последнее действие", c.lastAction)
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
                Text("Нет разрешения «Универсальный доступ». Без него приложение не может отправлять среднюю кнопку. Если переключатель в настройках уже включён — удалите приложение из списка кнопкой «−» и добавьте снова.")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Запросить") { Permissions.requestAccessibility() }
                    Button("Открыть настройки") { Permissions.openAccessibilitySettings() }
                }
            }
            if c.accessibilityOK, let err = c.filterError {
                Text("Перехват нажатий: \(err). Дайте разрешение «Мониторинг ввода» и нажмите «Перезапуск».")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Открыть «Мониторинг ввода»") { Permissions.openInputMonitoringSettings() }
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
        HStack(alignment: .top) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .font(.caption)
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           step: Double, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(label).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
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
        case .needsPermission: return "Нужно разрешение «Универсальный доступ»"
        case .noTrackpad: return "Трекпад не найден"
        case .paused: return "Пауза: активна другая программа"
        case .idle: return "Готово"
        case .armed: return "\(c.fingers) пальца на трекпаде"
        case .dragging: return "Средняя кнопка зажата"
        }
    }
}
