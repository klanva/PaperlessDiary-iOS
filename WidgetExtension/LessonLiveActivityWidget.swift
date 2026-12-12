import WidgetKit
import SwiftUI

#if canImport(ActivityKit)
import ActivityKit

struct LessonLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LessonLiveActivityAttributes.self) { context in
            // Lock Screen & StandBy Live Activity Banner
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text("\(context.state.lessonNumber)")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(context.state.isBreak ? Color.orange : Color.accentColor, in: Circle())

                    VStack(alignment: .leading, spacing: 1) {
                        Text(context.state.isBreak ? "Скоро урок" : "Идёт урок")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(context.state.subjectName)
                            .font(.headline)
                            .lineLimit(1)
                    }

                    Spacer()

                    if context.state.endTime > context.state.startTime {
                        Text(timerInterval: context.state.startTime...context.state.endTime, countsDown: true)
                            .font(.title3.monospacedDigit().bold())
                            .foregroundStyle(context.state.isBreak ? .orange : .green)
                    }
                }

                if context.state.endTime > context.state.startTime {
                    ProgressView(
                        timerInterval: context.state.startTime...context.state.endTime,
                        countsDown: false
                    ) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .tint(context.state.isBreak ? .orange : .green)
                }

                HStack {
                    if let next = context.state.nextSubjectName, !next.isEmpty, !context.state.isBreak {
                        Text("Дальше: \(next)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("\(context.attributes.studentName) · \(context.attributes.dayTitle)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("ДЗ: \(context.state.remainingHomeworkCount)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .activityBackgroundTint(.black.opacity(0.68))
            .activitySystemActionForegroundColor(.white)
            .widgetURL(URL(string: "paperlessdiary://schedule"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(context.state.lessonNumber) урок", systemImage: "book.closed.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.endTime > context.state.startTime {
                        Text(timerInterval: context.state.startTime...context.state.endTime, countsDown: true)
                            .font(.subheadline.monospacedDigit().bold())
                            .foregroundStyle(context.state.isBreak ? .orange : .green)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.subjectName)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        if context.state.endTime > context.state.startTime {
                            ProgressView(
                                timerInterval: context.state.startTime...context.state.endTime,
                                countsDown: false
                            ) {
                                EmptyView()
                            } currentValueLabel: {
                                EmptyView()
                            }
                            .tint(context.state.isBreak ? .orange : .green)
                        }
                        if let next = context.state.nextSubjectName, !next.isEmpty, !context.state.isBreak {
                            Text("Дальше: \(next) · ДЗ на завтра: \(context.state.remainingHomeworkCount)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            } compactLeading: {
                Text("\(context.state.lessonNumber)")
                    .font(.caption2.bold())
                    .foregroundStyle(context.state.isBreak ? .orange : .green)
            } compactTrailing: {
                if context.state.endTime > context.state.startTime {
                    Text(timerInterval: context.state.startTime...context.state.endTime, countsDown: true)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .frame(width: 44)
                }
            } minimal: {
                Text("\(context.state.lessonNumber)")
                    .font(.caption2.bold())
                    .foregroundStyle(context.state.isBreak ? .orange : .green)
            }
            .widgetURL(URL(string: "paperlessdiary://schedule"))
        }
    }
}
#endif
