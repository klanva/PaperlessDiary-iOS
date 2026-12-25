import SwiftUI
import DiaryCore

/// The profile opens a searchable directory. Grades already know the subject and skip this step.
struct SubjectDirectoryView: View {
    let vm: AppViewModel
    @State private var query = ""

    private var subjects: [StudiedSubject] {
        let catalog = vm.studiedSubjects.isEmpty ? vm.rawLessons.compactMap { lesson -> StudiedSubject? in
            guard let id = lesson.subjectId, id > 0, let name = lesson.subjectName else { return nil }
            return StudiedSubject(id: id, name: name)
        } : vm.studiedSubjects
        var seen = Set<Int>()
        return catalog.filter { !$0.name.isEmpty && seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let catalog = subjects
        let key = HomeworkTransferEngine.normalizeName(query)
        let matches = key.isEmpty ? catalog : catalog.filter {
            HomeworkTransferEngine.normalizeName($0.name).contains(key)
        }
        List(matches) { subject in
            NavigationLink {
                SubjectHistoryView(vm: vm, initialSubjectName: subject.name, subjectID: subject.id)
            } label: {
                HStack(spacing: 12) {
                    SubjectIconBadge(subjectName: subject.name).accessibilityHidden(true)
                    Text(subject.name)
                }
                .padding(.vertical, 3)
            }
            .accessibilityIdentifier("history.subject.\(subject.id)")
        }
        .contentMargins(.top, 12, for: .scrollContent)
        .overlay {
            if catalog.isEmpty {
                if vm.isRefreshingAll {
                    ProgressView("Загрузка предметов…")
                } else {
                    ContentUnavailableView {
                        Label("Нет предметов", systemImage: "books.vertical")
                    } actions: {
                        Button("Обновить") { Task { await vm.refreshAll() } }
                    }
                }
            } else if matches.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Поиск предмета")
        .navigationTitle("История уроков")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SubjectHistoryView: View {
    let vm: AppViewModel
    let initialSubjectName: String
    let subjectID: Int?
    @State private var result: LessonHistoryResult?
    @State private var query = ""
    @State private var retry = 0

    private var subject: StudiedSubject {
        if let subjectID, subjectID > 0 {
            return StudiedSubject(id: subjectID, name: initialSubjectName)
        }
        let name = HomeworkTransferEngine.normalizeName(initialSubjectName)
        return vm.studiedSubjects.first { HomeworkTransferEngine.normalizeName($0.name) == name }
            ?? StudiedSubject(id: 0, name: initialSubjectName)
    }

    private struct Request: Equatable {
        let student: StudentProfile?
        let subject: StudiedSubject
        let today: CalendarDay
        let retry: Int
    }

    var body: some View {
        let request = Request(student: vm.selectedStudent, subject: subject, today: vm.today, retry: retry)
        Group {
            if let result {
                content(result)
            } else {
                ProgressView("Загрузка уроков…")
            }
        }
        .navigationTitle(initialSubjectName)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Темы, задания и файлы")
        .task(id: request) {
            guard let student = request.student else { return }
            result = nil
            do {
                let loaded = try await LessonHistoryResult.load(subject: request.subject,
                    student: student, api: vm.api, today: request.today, cached: vm.rawLessons)
                guard !Task.isCancelled, vm.selectedStudent?.educationId == student.educationId else { return }
                result = loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, vm.selectedStudent?.educationId == student.educationId else { return }
                result = LessonHistoryResult(entries: [], savedOnly: true)
            }
        }
    }

    @ViewBuilder private func content(_ result: LessonHistoryResult) -> some View {
        let rows = LessonHistoryEntry.search(query, in: result.entries)
        if result.entries.isEmpty {
            if result.savedOnly {
                ContentUnavailableView {
                    Label("Не удалось загрузить уроки", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("Повторить") { retry += 1 }.adaptiveGlassButton()
                }
            } else {
                ContentUnavailableView("Записей пока нет", systemImage: "book.closed",
                    description: Text("Здесь появятся пройденные темы, задания и оценки."))
            }
        } else {
            List {
                if result.savedOnly {
                    HStack {
                        Text("Только сохранённые уроки").font(.subheadline)
                        Spacer()
                        Button("Обновить") { retry += 1 }.buttonStyle(.borderless)
                    }
                }
                ForEach(rows) { row in
                    SubjectHistoryRow(entry: row, vm: vm)
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 12, for: .scrollContent)
            .overlay {
                if rows.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .adaptiveSoftScrollEdge(.vertical)
        }
    }
}

private struct SubjectHistoryRow: View {
    let entry: LessonHistoryEntry
    let vm: AppViewModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let date = entry.date.year == vm.today.year ? entry.date.ruShortDateTitle : entry.date.ruShortString
        VStack(alignment: .leading, spacing: 7) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 6))
            layout {
                Text(entry.number > 0 ? "\(date) · Урок \(entry.number)" : date)
                    .font(.subheadline).foregroundStyle(.secondary)
                if !entry.marks.isEmpty {
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
                    HStack(spacing: 4) {
                        ForEach(Array(entry.marks.enumerated()), id: \.offset) { _, value in
                            GradeBadgePill(valueText: value, highlight: vm.preferences.highlightMarks)
                        }
                    }
                }
            }
            if !entry.topic.isEmpty {
                Text(entry.topic).font(.body.weight(.semibold)).accessibilityIdentifier("history.topic")
            }
            ForEach(Array(entry.details.enumerated()), id: \.offset) { _, detail in
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(Array(entry.assignments.enumerated()), id: \.offset) { _, task in
                if !task.text.isEmpty {
                    Text(task.text).font(.body)
                }
                TaskResources(urls: task.urls, files: task.files, vm: vm)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button("Копировать", systemImage: "doc.on.doc") { vm.copyHomeworkText(entry.copyText) }
            ShareLink(item: entry.copyText) { Label("Поделиться", systemImage: "square.and.arrow.up") }
        }
    }
}
