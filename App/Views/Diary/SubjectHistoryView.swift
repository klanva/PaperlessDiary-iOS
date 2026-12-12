import SwiftUI
import DiaryCore

struct SubjectHistoryView: View {
    @ObservedObject var vm: AppViewModel
    @State private var selectedSubject: StudiedSubject?

    var body: some View {
        VStack(spacing: 0) {
            if vm.studiedSubjects.isEmpty {
                ContentUnavailableView(
                    "Предметы загружаются",
                    systemImage: "books.vertical",
                    description: Text("Выберите ученика или обновите данные")
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(vm.studiedSubjects) { subj in
                            let selected = selectedSubject?.id == subj.id
                            Button {
                                vm.haptics.trigger(.navigation)
                                selectedSubject = subj
                                Task { await vm.loadSubjectHistory(subject: subj) }
                            } label: {
                                Text(subj.name)
                                    .font(.subheadline.weight(selected ? .semibold : .regular))
                                    .lineLimit(1)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(selected ? .white : .primary)
                                    .background(
                                        Capsule().fill(selected ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                }

                ScrollView {
                    LazyVStack(spacing: 10) {
                        if vm.isLoadingSubjectHistory {
                            ProgressView("Загружаем историю уроков…")
                                .padding(.top, 40)
                        } else if vm.subjectHistoryLessons.isEmpty {
                            ContentUnavailableView(
                                "Нет записей",
                                systemImage: "doc.text",
                                description: Text("По выбранному предмету уроки не найдены")
                            )
                            .padding(.top, 40)
                        } else {
                            ForEach(Array(vm.subjectHistoryLessons.enumerated()), id: \.offset) { _, lesson in
                                SubjectHistoryLessonCard(lesson: lesson, vm: vm)
                                    .padding(.horizontal, 14)
                            }
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                }
            }
        }
        .onAppear {
            if selectedSubject == nil, let first = vm.studiedSubjects.first {
                selectedSubject = first
                Task { await vm.loadSubjectHistory(subject: first) }
            }
        }
        .onChange(of: vm.studiedSubjects) { _, list in
            if selectedSubject == nil, let first = list.first {
                selectedSubject = first
                Task { await vm.loadSubjectHistory(subject: first) }
            }
        }
    }
}

private struct SubjectHistoryLessonCard: View {
    let lesson: HomeworkLessonDTO
    @ObservedObject var vm: AppViewModel

    var body: some View {
        let day = CalendarDay.parse(lesson.datetimeFrom)
        let meaningful = HomeworkTransferEngine.extractMeaningfulTasks(lesson.tasks)
        let topic = lesson.contentName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text(day.map { "\($0.ruShortDateTitle) · \($0.ruWeekdayShort)" } ?? (lesson.datetimeFrom ?? "Урок"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if let est = lesson.estimates, !est.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(Array(est.enumerated()), id: \.offset) { _, item in
                            let val = item.estimateValueCode ?? item.estimateValueName ?? ""
                            if !val.isEmpty {
                                GradeBadgePill(valueText: val, highlight: vm.preferences.highlightMarks)
                            }
                        }
                    }
                }
            }

            if !topic.isEmpty {
                Text(topic)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }

            if let desc = lesson.contentDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                Text(desc)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if !meaningful.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(meaningful.enumerated()), id: \.offset) { _, task in
                        let raw = HomeworkTextFormatter.fixGluedURLs(
                            task.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        )
                        let hasText = !raw.isEmpty && raw != HomeworkTransferEngine.noDataText
                        if hasText {
                            Text(HomeworkTextFormatter.displayText(from: raw))
                                .font(.subheadline)
                                .textSelection(.enabled)
                        }
                        if let files = task.files, !files.isEmpty {
                            FlowWrapStack(spacing: 6) {
                                ForEach(files) { file in
                                    Button {
                                        Task { await vm.openAttachment(file) }
                                    } label: {
                                        Label(file.displayName, systemImage: "paperclip")
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color(.tertiarySystemFill), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
