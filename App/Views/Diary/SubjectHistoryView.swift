import SwiftUI
import DiaryCore

struct SubjectHistoryView: View {
    let vm: AppViewModel
    var initialSubjectName: String? = nil
    @State private var selectedSubject: StudiedSubject?
    @State private var searchText = ""
    @Namespace private var subjectChipsNamespace

    private var filteredSubjects: [StudiedSubject] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return vm.studiedSubjects }
        return vm.studiedSubjects.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var filteredLessons: [HomeworkLessonDTO] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return vm.subjectHistoryLessons }
        let matchedBySubject = !filteredSubjects.isEmpty
        if matchedBySubject && selectedSubject?.name.localizedCaseInsensitiveContains(q) == true {
            return vm.subjectHistoryLessons
        }
        return vm.subjectHistoryLessons.filter { lesson in
            let topic = lesson.contentName ?? ""
            let desc = lesson.contentDescription ?? ""
            let taskText = (lesson.tasks ?? []).compactMap(\.taskName).joined(separator: " ")
            return topic.localizedCaseInsensitiveContains(q)
                || desc.localizedCaseInsensitiveContains(q)
                || taskText.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if vm.studiedSubjects.isEmpty {
                ContentUnavailableView(
                    "Предметы загружаются",
                    systemImage: "books.vertical",
                    description: Text("Выберите ученика или обновите данные")
                )
            } else {
                ScrollView(.horizontal) {
                    GlassControlGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach(filteredSubjects.isEmpty ? vm.studiedSubjects : filteredSubjects) { subj in
                                let selected = selectedSubject?.id == subj.id
                                Button {
                                    vm.haptics.trigger(.navigation)
                                    withAnimation(.spring(duration: 0.24)) {
                                        selectedSubject = subj
                                    }
                                    Task { await vm.loadSubjectHistory(subject: subj) }
                                } label: {
                                    Text(subj.name)
                                        .font(.subheadline.weight(selected ? .semibold : .regular))
                                        .lineLimit(1)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .foregroundStyle(selected ? .white : .primary)
                                        .background {
                                            if !selected {
                                                Capsule().fill(Color(.secondarySystemGroupedBackground))
                                            }
                                        }
                                        .modifier(ConditionalGlassCapsuleSelection(
                                            isSelected: selected,
                                            id: "selectedHistorySubj",
                                            namespace: subjectChipsNamespace
                                        ))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                    }
                }
                .scrollIndicators(.hidden)

                ScrollView {
                    LazyVStack(spacing: 10) {
                        if vm.isLoadingSubjectHistory {
                            ProgressView("Загружаем историю уроков…")
                                .padding(.top, 40)
                        } else if let error = vm.historyError, let subject = selectedSubject {
                            ContentUnavailableView {
                                Label(error, systemImage: "wifi.exclamationmark")
                            } actions: {
                                Button("Повторить") { Task { await vm.loadSubjectHistory(subject: subject) } }
                                    .adaptiveGlassButton()
                            }
                        } else if !searchText.isEmpty && filteredLessons.isEmpty {
                            ContentUnavailableView.search
                                .padding(.top, 40)
                        } else if filteredLessons.isEmpty {
                            ContentUnavailableView(
                                "Нет записей",
                                systemImage: "doc.text",
                                description: Text("По выбранному предмету уроки не найдены")
                            )
                            .padding(.top, 40)
                        } else {
                            ForEach(Array(filteredLessons.enumerated()), id: \.offset) { _, lesson in
                                SubjectHistoryLessonCard(lesson: lesson, vm: vm)
                                    .padding(.horizontal, 16)
                            }
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
                .adaptiveSoftScrollEdge(.vertical)
            }
        }
        .background(Color(.systemGroupedBackground))
        .searchable(text: $searchText, prompt: "Поиск предмета, темы или ДЗ")
        .onAppear {
            selectInitialSubjectIfNeeded(from: vm.studiedSubjects)
        }
        .onChange(of: vm.studiedSubjects) { _, list in
            selectInitialSubjectIfNeeded(from: list)
        }
    }

    private func selectInitialSubjectIfNeeded(from list: [StudiedSubject]) {
        guard selectedSubject == nil, !list.isEmpty else { return }
        if let wanted = initialSubjectName {
            let norm = HomeworkTransferEngine.normalizeName(wanted)
            if let matched = list.first(where: { HomeworkTransferEngine.normalizeName($0.name) == norm }) {
                selectedSubject = matched
                Task { await vm.loadSubjectHistory(subject: matched) }
                return
            }
        }
        selectedSubject = list[0]
        Task { await vm.loadSubjectHistory(subject: list[0]) }
    }
}

private struct SubjectHistoryLessonCard: View {
    let lesson: HomeworkLessonDTO
    let vm: AppViewModel

    var body: some View {
        let day = CalendarDay.parse(lesson.datetimeFrom)
        let meaningful = HomeworkTransferEngine.extractMeaningfulTasks(lesson.tasks)
        let topic = lesson.contentName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let copyable = buildCopyText(day: day, topic: topic, tasks: meaningful)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text(day.map { "\($0.ruShortDateTitle) · \($0.ruWeekdayShort)" } ?? (lesson.datetimeFrom ?? "Урок"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if let est = lesson.estimates, !est.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(Array(est.enumerated()), id: \.offset) { _, item in
                            let val = item.displayText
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
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contextMenu {
            if !copyable.isEmpty {
                Button {
                    vm.copyHomeworkText(copyable)
                } label: {
                    Label("Копировать", systemImage: "doc.on.doc")
                }
                ShareLink(item: copyable) {
                    Label("Поделиться", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    private func buildCopyText(day: CalendarDay?, topic: String, tasks: [HomeworkTaskDTO]) -> String {
        let taskBody = tasks.compactMap { $0.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != HomeworkTransferEngine.noDataText }
            .joined(separator: "; ")
        let head = [lesson.subjectName, day?.ruShortDateTitle].compactMap { $0 }.joined(separator: " · ")
        return [head, topic, taskBody].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
