// HelpView.swift
// Built-in instructions window.

import SwiftUI

struct HelpView: View {
    @EnvironmentObject var c: AppController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section("1. Разрешение «Универсальный доступ» (обязательно)") {
                    Text("Нужно, чтобы приложение могло отправлять события средней кнопки мыши в игру.")
                    step("Системные настройки → Конфиденциальность и безопасность → Универсальный доступ.")
                    step("Включите TrackpadMiddleDrag. Если его нет в списке — нажмите «+» и выберите приложение.")
                    step("После пересборки приложения переключатель нужно выключить и включить снова (подпись меняется).")
                    status("Сейчас", c.accessibilityOK ? "разрешено" : "не разрешено", ok: c.accessibilityOK)
                    HStack {
                        Button("Запросить") { Permissions.requestAccessibility() }
                        Button("Открыть настройки") { Permissions.openAccessibilitySettings() }
                    }
                }

                section("2. «Мониторинг ввода» (только если фильтр событий не запускается)") {
                    Text("Фильтр событий убирает прокрутку (зум карты) во время жеста. На некоторых версиях macOS ему нужно это разрешение.")
                    status("Сейчас", c.inputMonitoringOK ? "разрешено" : "не разрешено", ok: c.inputMonitoringOK)
                    HStack {
                        Button("Запросить") { Permissions.requestInputMonitoring() }
                        Button("Открыть настройки") { Permissions.openInputMonitoringSettings() }
                    }
                }

                section("3. Освободите жесты тремя пальцами в macOS") {
                    Text("macOS не даёт программно отключить свои жесты для одного приложения, поэтому их нужно перенести на четыре пальца:")
                    step("Трекпад → Другие жесты → «Смахивание между полноэкранными приложениями»: четырьмя пальцами.")
                    step("Трекпад → Другие жесты → Mission Control и App Exposé: четырьмя пальцами или выкл.")
                    step("Трекпад → Выбор и нажатие → «Поиск и детекторы данных»: нажатие с усилием одним пальцем.")
                    step("Универсальный доступ → Управление указателем → Параметры трекпада → перетягивание тремя пальцами: выключить.")
                    if c.conflicts.isEmpty {
                        status("Проверка", "конфликтов не найдено", ok: true)
                    } else {
                        status("Проверка", "найдено конфликтов: \(c.conflicts.count)", ok: false)
                    }
                    HStack {
                        Button("Настройки трекпада") { Permissions.openTrackpadSettings() }
                        Button("Управление указателем") { Permissions.openPointerAccessibilitySettings() }
                        Button("Проверить снова") { c.refreshConflicts() }
                    }
                }

                section("4. Как пользоваться") {
                    step("Касание тремя пальцами (коротко коснуться и убрать) — средний клик, как в MiddleClick.")
                    step("Нажатие трекпада тремя пальцами (физический щелчок) — средний клик.")
                    step("Три пальца на трекпаде и движение — средняя кнопка зажимается, курсор идёт за пальцами. Убрали пальцы (достаточно одного) — кнопка отпускается.")
                    step("В меню можно выбрать 4 пальца вместо 3 и отключить любой из трёх способов.")
                    step("Если кнопка всё же «залипла» — пункт «Отпустить кнопку» в меню.")
                }

                section("Если не работает") {
                    step("Откройте меню: «Трекпадов найдено» должно быть 1 или больше, а «Кадров касаний получено» — расти, когда вы касаетесь трекпада.")
                    step("Кнопка «Тест клика» отправляет средний клик под курсор: наведите на ссылку в Safari — она должна открыться в новой вкладке.")
                    step("«Скопировать диагностику» кладёт в буфер обмена отчёт — его можно отправить разработчику.")
                }

                section("5. Проверка в Hearts of Iron IV") {
                    step("Запустите HOI4, загрузите любую кампанию или обучение.")
                    step("В меню приложения включите «Только когда активна игра» (необязательно).")
                    step("Тремя пальцами потяните по трекпаду: карта должна сдвигаться так же, как при перетаскивании средней кнопкой мыши.")
                    step("Коснитесь тремя пальцами — должен сработать средний клик (то, что в HOI4 назначено на среднюю кнопку).")
                    step("Проверьте оконный режим и полноэкранный режим (настройки графики HOI4).")
                    step("Поднимите пальцы: карта должна остановиться сразу, без продолжения движения.")
                    step("Двумя пальцами — обычный зум/прокрутка игры; это приложение их не трогает, кроме момента жеста.")
                }
            }
            .padding(20)
        }
        .frame(width: 560, height: 640)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content()
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func step(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func status(_ title: String, _ value: String, ok: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(ok ? Color.green : Color.orange).frame(width: 8, height: 8)
            Text("\(title): \(value)").font(.callout)
        }
    }
}
