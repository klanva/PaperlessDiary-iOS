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

struct ConditionalGlassCapsuleSelection: ViewModifier {
    let isSelected: Bool
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if isSelected {
            content.floatingGlassCapsule(tint: Color.accentColor).adaptiveGlassID(id, in: namespace)
        } else { content }
    }
}

struct GradeBadgePill: View {
    let valueText: String
    let highlight: Bool

    var body: some View {
        let color = highlight ? Int(valueText).map { GradeColorPalette.color(forGrade: $0) } ?? .secondary : Color.accentColor
        Text(valueText)
            .font(.subheadline.bold().monospacedDigit())
            .foregroundStyle(color)
            .frame(minWidth: 24, minHeight: 26)
            .padding(.horizontal, 3)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel("Оценка \(valueText)")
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
                ForEach(Array(urls.enumerated()), id: \.element.absoluteString) { index, url in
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

struct DiaryLoadStatus: View {
    let vm: AppViewModel
    let day: CalendarDay

    var body: some View {
        if let error = vm.diaryError {
            HStack(spacing: 10) {
                Label(error, systemImage: "wifi.exclamationmark").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Повторить") {
                    Task {
                        if vm.calendar?.days[day] == nil, day < vm.diaryRangeStart || day > vm.diaryRangeEnd {
                            await vm.ensureWeek(day)
                        } else { await vm.refreshAll() }
                    }
                }
                .buttonStyle(.bordered)
            }
            .font(.footnote).padding(.horizontal, 16).padding(.vertical, 4)
        } else if vm.calendar?.days[day] == nil && (vm.isLoadingDiary || vm.isRefreshingAll) {
            ProgressView("Загружаем дневник…").padding()
        }
    }
}
