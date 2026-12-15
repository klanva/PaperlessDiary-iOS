import WidgetKit
import SwiftUI

@available(iOS 18.0, *)
struct OpenPlannerControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.andrewbpc.paperlessdiary.control.planner") {
            ControlWidgetButton(action: OpenPlannerControlIntent()) {
                Label("Домашние задания", systemImage: "checklist")
            }
        }
        .displayName("Домашние задания")
        .description("Открывает задания на следующий учебный день.")
    }
}

@available(iOS 18.0, *)
struct ToggleLiveLessonControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.andrewbpc.paperlessdiary.control.livelesson") {
            ControlWidgetButton(action: ToggleLiveLessonControlIntent()) {
                Label("Живой урок", systemImage: "timer")
            }
        }
        .displayName("Живой урок")
        .description("Включает или останавливает таймер урока на экране блокировки.")
    }
}
