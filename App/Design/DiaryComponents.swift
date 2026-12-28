import SwiftUI
import DiaryCore
import QuickLook

struct GradeThresholdPicker: View {
    @Binding var cutoff: Double

    var body: some View {
        Picker("Порог оценки «5»", selection: $cutoff) {
            ForEach(GradeThresholds.choices, id: \.self) { value in
                Text(GradeCalculator.formatAverage(4 + value)).tag(value)
            }
        }
    }
}

struct GradeBadgePill: View {
    let valueText: String
    let highlight: Bool

    private var semanticColor: Color {
        guard highlight else { return .accentColor }
        let trimmed = valueText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let numeric = Int(trimmed) {
            return GradeColorPalette.color(forGrade: numeric)
        }
        if let first = trimmed.first, let numeric = Int(String(first)), (1...5).contains(numeric),
           trimmed.count <= 2, (trimmed.hasSuffix("+") || trimmed.hasSuffix("-") || trimmed.hasSuffix("−")) {
            return GradeColorPalette.color(forGrade: numeric)
        }
        let low = trimmed.lowercased().replacingOccurrences(of: "ё", with: "е")
        if low.contains("незач") || low == "н/а" || low.contains("неат") {
            return .red
        }
        if low.contains("зач") {
            return GradeColorPalette.color(forGrade: 5)
        }
        if low.contains("замечан") || low == "н" || low.contains("пропуск") || low.contains("опозд") {
            return .orange
        }
        return .secondary
    }

    var body: some View {
        let trimmed = valueText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isWord = trimmed.count > 2
        let color = semanticColor
        Text(trimmed)
            .font(isWord ? .caption.weight(.semibold) : .subheadline.bold().monospacedDigit())
            .lineLimit(1)
            .foregroundStyle(color)
            .frame(minWidth: isWord ? 36 : 24, minHeight: 26)
            .padding(.horizontal, isWord ? 8 : 3)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: isWord ? 13 : 8, style: .continuous))
            .accessibilityLabel("Оценка \(trimmed)")
    }
}

/// Measure and place chips with the same width proposal on compact devices.
struct FlowWrapStack: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + spacing }
        return CGSize(width: width, height: arrange(subviews, width: width, origin: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(subviews, width: bounds.width, origin: bounds.origin)
    }

    private func arrange(_ views: Subviews, width: CGFloat, origin: CGPoint?) -> CGFloat {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in views {
            let size = view.sizeThatFits(.init(width: width, height: nil))
            if x > 0 && x + size.width > width {
                y += row + spacing
                row = 0
                x = 0
            }
            if let origin {
                view.place(at: CGPoint(x: origin.x + x, y: origin.y + y), proposal: ProposedViewSize(size))
            }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return y + row
    }
}

struct TaskResources: View {
    let urls: [URL]
    let files: [AttachmentFileDTO]
    let vm: AppViewModel

    var body: some View {
        if !urls.isEmpty || !files.isEmpty {
            FlowWrapStack(spacing: 6) {
                ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                    let host = url.host ?? "Ссылка"
                    let multiple = urls.filter { $0.host == url.host }.count > 1
                    Link(destination: url) {
                        chip(multiple ? "\(host) · \(index + 1)" : host, icon: "arrow.up.right")
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(url.absoluteString)
                }
                ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                    AttachmentButton(file: file, vm: vm)
                }
            }
        }
    }

    private func chip(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 11)
            .frame(minHeight: 32)
            .background(Color.accentColor.opacity(0.1), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

/// Present Quick Look in the same presentation context as the tapped file, including inside a sheet.
struct AttachmentButton: View {
    let file: AttachmentFileDTO
    let vm: AppViewModel
    @State private var isLoading = false
    @State private var preview: URL?
    @State private var failure: String?

    var body: some View {
        Button { isLoading = true } label: {
            HStack(spacing: 6) {
                if isLoading { ProgressView().controlSize(.small) }
                else { Image(systemName: "paperclip") }
                Text(file.displayName).lineLimit(1).truncationMode(.middle)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 11).frame(minHeight: 32)
            .background(Color.accentColor.opacity(0.1), in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(file.displayName)
        .accessibilityHint("Открыть вложение")
        .buttonStyle(.plain)
        .disabled(isLoading || vm.isDownloadingAttachment)
        .task(id: isLoading) {
            guard isLoading else { return }
            defer { isLoading = false }
            do { preview = try await vm.downloadAttachment(file) }
            catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                vm.haptics.trigger(.warning)
                failure = error.localizedDescription
            }
        }
        .quickLookPreview($preview)
        .onChange(of: preview) { previous, current in
            if let previous, current == nil { try? FileManager.default.removeItem(at: previous.deletingLastPathComponent()) }
        }
        .alert("Не удалось открыть вложение", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("Повторить") { isLoading = true }
            Button("Отмена", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }
}

/// Use one recovery action. Keep usable cached rows visible while offline and
/// avoid presenting a blank schedule as an actual day off.
struct DiaryLoadStatus<Content: View>: View {
    let vm: AppViewModel
    let day: CalendarDay
    let week: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let dates = week ? day.week.filter { vm.selectableDates.contains($0) } : [day]
        let availability = vm.calendar?.coverage.availability(for: dates, in: vm.calendar) ?? .missing
        if availability == .missing {
            if vm.globalBannerError != nil {
                ContentUnavailableView("Нет сохранённых данных", systemImage: "calendar")
            } else if vm.isWaitingForDiary {
                ProgressView("Загружаем дневник…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Нет данных на эту дату", systemImage: "wifi.exclamationmark")
                } description: {
                    if let message = vm.diaryError { Text(message) }
                } actions: {
                    retry.adaptiveGlassButton(prominent: true)
                    if vm.diaryError != nil && !vm.isSyncHubActive {
                        Button("Настроить сервер (для VPN)") {
                            vm.haptics.trigger(.tap)
                            vm.openSyncHubSettings()
                        }
                        .adaptiveGlassButton()
                    }
                }
            }
        } else {
            if vm.globalBannerError == nil && (vm.diaryError != nil || (availability == .partial && !vm.isWaitingForDiary)) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Label(availability == .partial ? "Данные загружены частично" : "Показаны сохранённые данные",
                          systemImage: "wifi.exclamationmark")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    retry.buttonStyle(.bordered)
                }
                .font(.footnote).padding(.horizontal, 16).padding(.vertical, 4)
            }
            content()
        }
    }

    private var retry: some View {
        Button("Повторить") {
            Task {
                let first = week ? day.weekStart : day
                let last = week ? first.addingDays(6) : day
                if vm.selectedStudent != nil && (first < vm.diaryRangeStart || last > vm.diaryRangeEnd) {
                    await vm.ensureWeek(day)
                } else {
                    await vm.refreshAll()
                }
            }
        }
        .accessibilityIdentifier("diary.retry")
        .disabled(vm.isWaitingForDiary)
    }
}
