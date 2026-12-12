import WidgetKit
import SwiftUI

@main
struct PaperlessDiaryWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NextLessonWidget()
        HomeworkWidget()
#if canImport(ActivityKit)
        LessonLiveActivityWidget()
#endif
        OpenPlannerControlWidget()
        ToggleLiveLessonControlWidget()
    }
}
