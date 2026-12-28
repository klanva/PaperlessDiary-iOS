import SwiftUI
import DiaryCore
#if canImport(UIKit)
import UIKit
#endif

/// Shareable PNG wrapper backed by a temporary file URL so Telegram, WhatsApp, and iOS Share Sheet
/// receive a razor-sharp full-resolution image of the report card.
struct ReportCardImageShareItem: Identifiable, Sendable {
    let id = UUID()
    let fileURL: URL
}

@MainActor
enum FinalReportCardRenderer {
    static func renderPNGFile(
        card: FinalReportCard,
        selectedColumn: FinalPeriodColumn?,
        studentName: String?,
        groupName: String?,
        highlightMarks: Bool
    ) -> ReportCardImageShareItem? {
#if canImport(UIKit)
        let view = ShareableFinalReportCardView(
            card: card,
            selectedColumn: selectedColumn,
            studentName: studentName,
            groupName: groupName,
            highlightMarks: highlightMarks
        )
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3.0
        guard let uiImage = renderer.uiImage, let data = uiImage.pngData() else {
            return nil
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DiaryReportCards", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("tabel-\(UUID().uuidString.prefix(8)).png")
        do {
            try data.write(to: target, options: .atomic)
            return ReportCardImageShareItem(fileURL: target)
        } catch {
            return nil
        }
#else
        return nil
#endif
    }
}

#if canImport(UIKit)
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif

/// Parent-ready, Apple iOS 26 HIG «Табель успеваемости» for `.finalGrades`:
/// crisp quarter summary hero, aligned left-to-right `I | II | III | IV` grade matrix,
/// zero charts, zero sparklines, and 1-tap PNG sharing.
struct FinalGradesReportView: View {
    let vm: AppViewModel
    let card: FinalReportCard
    let searchText: String
    let onShare: (FinalPeriodColumn?) -> Void

    @State private var selectedColumn: FinalPeriodColumn?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var activeColumn: FinalPeriodColumn? {
        if let selectedColumn, card.columns.contains(selectedColumn) {
            return selectedColumn
        }
        return card.activeSummaryColumn
    }

    private var activeSummary: FinalPeriodSummary? {
        activeColumn.map { card.summary(for: $0) }
    }

    private var selectableColumns: [FinalPeriodColumn] {
        card.columns.filter { col in
            card.rows.contains { $0.cell(for: col) != nil }
        }
    }

    private var filteredRows: [FinalReportRow] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return card.rows }
        return card.rows.filter { $0.subjectName.localizedCaseInsensitiveContains(q) }
    }

    private var groupSuffix: String {
        let g = vm.selectedStudent?.groupName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return g.isEmpty ? "" : " · \(g)"
    }

    var body: some View {
        let rows = filteredRows
        if !searchText.isEmpty && rows.isEmpty {
            ContentUnavailableView.search(text: searchText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                if let error = vm.marksError {
                    Label(error, systemImage: "wifi.exclamationmark")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if searchText.isEmpty, let summary = activeSummary {
                    Section {
                        heroSummaryCard(summary: summary)
                    }
                }

                Section {
                    if !typeSize.isAccessibilitySize {
                        matrixHeaderRow
                    }

                    ForEach(rows) { row in
                        NavigationLink(value: GradeDestination.subject(row.subjectName)) {
                            FinalReportMatrixRow(
                                row: row,
                                columns: card.columns,
                                activeColumn: activeColumn,
                                highlightMarks: vm.preferences.highlightMarks
                            )
                        }
                        .accessibilityIdentifier("grades.subject.\(row.subjectName)")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(14)
            .contentMargins(.top, 8, for: .scrollContent)
            .adaptiveSoftScrollEdge(.vertical)
            .refreshable {
                await vm.selectGradeMode(.finalGrades)
            }
        }
    }

    private func heroSummaryCard(summary: FinalPeriodSummary) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))

        return VStack(alignment: .leading, spacing: 12) {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Табель успеваемости")
                            .font(.headline)
                        if let badge = summary.statusBadge {
                            let badgeColor: Color = badge == "Отличник"
                                ? GradeColorPalette.color(forGrade: 5)
                                : GradeColorPalette.color(forGrade: 4)
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(badgeColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(badgeColor.opacity(0.14), in: Capsule())
                                .fixedSize()
                        }
                    }

                    Text("\(summary.column.fullTitle)\(groupSuffix) · \(card.rows.count) \(Self.russianSubjectsNoun(card.rows.count))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let avg = summary.average {
                    VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                        Text(GradeCalculator.formatAverage(avg))
                            .font(.system(.title, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(GradeColorPalette.color(for: avg, thresholds: vm.preferences.gradeThresholds))

                        if summary.improvedCount > 0 {
                            Label("+\(summary.improvedCount)", systemImage: "arrow.up")
                                .font(.caption2.monospacedDigit().bold())
                                .foregroundStyle(GradeColorPalette.color(forGrade: 5))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(GradeColorPalette.color(forGrade: 5).opacity(0.14), in: Capsule())
                                .accessibilityLabel("Улучшилось предметов: \(summary.improvedCount)")
                        }
                    }
                }
            }

            if selectableColumns.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(selectableColumns) { col in
                            let isSelected = col == activeColumn
                            Button {
                                vm.haptics.trigger(.navigation)
                                selectedColumn = col
                            } label: {
                                Text(col.fullTitle)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        isSelected ? Color.accentColor.opacity(0.14) : Color(.tertiarySystemGroupedBackground),
                                        in: Capsule()
                                    )
                                    .frame(minHeight: 32)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }

            Divider()

            FlowWrapStack(spacing: 12) {
                if summary.count5 > 0 {
                    gradeCountDot(grade: 5, count: summary.count5, label: Self.russianCountWord(summary.count5, one: "пятёрка", few: "пятёрки", many: "пятёрок"))
                }
                if summary.count4 > 0 {
                    gradeCountDot(grade: 4, count: summary.count4, label: Self.russianCountWord(summary.count4, one: "четвёрка", few: "четвёрки", many: "четвёрок"))
                }
                if summary.count3 > 0 {
                    gradeCountDot(grade: 3, count: summary.count3, label: Self.russianCountWord(summary.count3, one: "тройка", few: "тройки", many: "троек"))
                }
                if summary.count2 > 0 {
                    gradeCountDot(grade: 2, count: summary.count2, label: Self.russianCountWord(summary.count2, one: "двойка", few: "двойки", many: "двоек"))
                }
            }

            Button {
                vm.haptics.trigger(.tap)
                onShare(activeColumn)
            } label: {
                Label("Поделиться табелем", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .adaptiveGlassButton(prominent: false)
            .accessibilityIdentifier("grades.shareReportCard")
        }
        .padding(.vertical, 4)
    }

    private func gradeCountDot(grade: Int, count: Int, label: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(GradeColorPalette.color(forGrade: grade))
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text("\(count)")
                .font(.subheadline.monospacedDigit().bold())
                .foregroundStyle(.primary)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var matrixHeaderRow: some View {
        HStack(spacing: 6) {
            Text("ПРЕДМЕТ")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                ForEach(card.columns) { col in
                    let isActive = col == activeColumn
                    Text(col.shortTitle)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: 30, alignment: .center)
                }
            }
            // Reserve space matching NavigationLink chevron so headers line up over tiles.
            Color.clear.frame(width: 14, height: 1)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .accessibilityHidden(true)
    }

    fileprivate static func russianSubjectsNoun(_ count: Int) -> String {
        russianCountWord(count, one: "предмет", few: "предмета", many: "предметов")
    }

    fileprivate static func russianCountWord(_ count: Int, one: String, few: String, many: String) -> String {
        let mod100 = count % 100
        let mod10 = count % 10
        if (11...14).contains(mod100) { return many }
        switch mod10 {
        case 1: return one
        case 2, 3, 4: return few
        default: return many
        }
    }
}

/// Strictly aligned matrix row (`30×28pt` rounded tiles per column) staying crisp even at 375pt width.
private struct FinalReportMatrixRow: View {
    let row: FinalReportRow
    let columns: [FinalPeriodColumn]
    let activeColumn: FinalPeriodColumn?
    let highlightMarks: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    private var subjectColor: Color {
        SubjectVisuals.visual(for: row.subjectName).color
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                Text(row.subjectName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                FlowWrapStack(spacing: 6) {
                    ForEach(columns) { col in
                        if let cell = row.cell(for: col) {
                            HStack(spacing: 4) {
                                Text(col.shortTitle)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                FinalGradeTile(
                                    cell: cell,
                                    highlightMarks: highlightMarks,
                                    showGrowthDot: col == row.latestColumn && (row.trendDelta ?? 0) > 0
                                )
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        } else {
            HStack(alignment: .center, spacing: 6) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(subjectColor)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)

                    Text(row.subjectName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    ForEach(columns) { col in
                        let cell = row.cell(for: col)
                        let showGrowth = col == row.latestColumn && (row.trendDelta ?? 0) > 0
                        FinalGradeTile(
                            cell: cell,
                            highlightMarks: highlightMarks,
                            showGrowthDot: showGrowth
                        )
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }
}

struct FinalGradeTile: View {
    let cell: FinalReportCell?
    let highlightMarks: Bool
    var showGrowthDot: Bool = false

    private var tileColor: Color {
        guard let cell else { return .secondary }
        guard highlightMarks else { return .accentColor }
        if let num = cell.numericValue {
            return GradeColorPalette.color(forGrade: num)
        }
        let low = cell.displayText.lowercased().replacingOccurrences(of: "ё", with: "е")
        if low.contains("незач") || low == "н/а" { return .red }
        if low.contains("зач") { return GradeColorPalette.color(forGrade: 5) }
        return .secondary
    }

    var body: some View {
        if let cell {
            let isText = cell.numericValue == nil
            let shortLabel = isText && cell.displayText.count > 4
                ? String(cell.displayText.prefix(3)) + "."
                : cell.displayText
            let color = tileColor
            ZStack(alignment: .topTrailing) {
                Text(shortLabel)
                    .font(isText ? .caption2.weight(.bold) : .system(.subheadline, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(color)
                    .frame(width: 30, height: 28)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        if showGrowthDot {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(GradeColorPalette.color(forGrade: 5).opacity(0.45), lineWidth: 1)
                        }
                    }

                if showGrowthDot {
                    Circle()
                        .fill(GradeColorPalette.color(forGrade: 5))
                        .frame(width: 5, height: 5)
                        .offset(x: 1, y: -1)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("\(cell.column.fullTitle): \(cell.displayText)")
        } else {
            Text("—")
                .font(.caption.weight(.medium))
                .foregroundStyle(.tertiary)
                .frame(width: 30, height: 28)
                .accessibilityHidden(true)
        }
    }
}

/// Self-contained light-mode, print-quality Apple card rendered via `ImageRenderer` (`scale = 3.0`)
/// so the user can share one crisp image into the parent chat with a single tap.
struct ShareableFinalReportCardView: View {
    let card: FinalReportCard
    let selectedColumn: FinalPeriodColumn?
    let studentName: String?
    let groupName: String?
    let highlightMarks: Bool

    private var activeColumn: FinalPeriodColumn? {
        selectedColumn ?? card.activeSummaryColumn
    }

    private var activeSummary: FinalPeriodSummary? {
        activeColumn.map { card.summary(for: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Табель успеваемости")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.black)

                    let subtitleParts = [
                        activeSummary?.column.fullTitle,
                        studentName?.trimmingCharacters(in: .whitespacesAndNewlines),
                        groupName?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty }
                    if !subtitleParts.isEmpty {
                        Text(subtitleParts.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(Color(white: 0.38))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let summary = activeSummary, let avg = summary.average {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(GradeCalculator.formatAverage(avg))
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(GradeColorPalette.color(for: avg, thresholds: GradeThresholds()))

                        if let badge = summary.statusBadge {
                            let c: Color = badge == "Отличник"
                                ? GradeColorPalette.color(forGrade: 5)
                                : GradeColorPalette.color(forGrade: 4)
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(c)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(c.opacity(0.14), in: Capsule())
                        }
                    }
                }
            }

            // Quarter counts pill bar
            if let summary = activeSummary {
                HStack(spacing: 12) {
                    if summary.count5 > 0 {
                        summaryPill(grade: 5, text: "\(summary.count5) \(FinalGradesReportView.russianCountWord(summary.count5, one: "пятёрка", few: "пятёрки", many: "пятёрок"))")
                    }
                    if summary.count4 > 0 {
                        summaryPill(grade: 4, text: "\(summary.count4) \(FinalGradesReportView.russianCountWord(summary.count4, one: "четвёрка", few: "четвёрки", many: "четвёрок"))")
                    }
                    if summary.count3 > 0 {
                        summaryPill(grade: 3, text: "\(summary.count3) \(FinalGradesReportView.russianCountWord(summary.count3, one: "тройка", few: "тройки", many: "троек"))")
                    }
                    if summary.count2 > 0 {
                        summaryPill(grade: 2, text: "\(summary.count2) \(FinalGradesReportView.russianCountWord(summary.count2, one: "двойка", few: "двойки", many: "двоек"))")
                    }
                    Spacer(minLength: 0)
                    if summary.improvedCount > 0 {
                        Text("+\(summary.improvedCount) ↑")
                            .font(.caption.monospacedDigit().bold())
                            .foregroundStyle(GradeColorPalette.color(forGrade: 5))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // Table header + rows
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text("ПРЕДМЕТ")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color(white: 0.45))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 6) {
                        ForEach(card.columns) { col in
                            let isActive = col == activeColumn
                            Text(col.shortTitle)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(isActive ? Color.blue : Color(white: 0.45))
                                .frame(width: 30, alignment: .center)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                Divider()

                ForEach(Array(card.rows.enumerated()), id: \.element.id) { idx, row in
                    HStack(alignment: .center, spacing: 6) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(SubjectVisuals.visual(for: row.subjectName).color)
                                .frame(width: 6, height: 6)
                            Text(row.subjectName)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Color.black)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 6) {
                            ForEach(card.columns) { col in
                                let cell = row.cell(for: col)
                                let showGrowth = col == row.latestColumn && (row.trendDelta ?? 0) > 0
                                FinalGradeTile(
                                    cell: cell,
                                    highlightMarks: highlightMarks,
                                    showGrowthDot: showGrowth
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(idx.isMultiple(of: 2) ? Color.white : Color(white: 0.985))

                    if idx < card.rows.count - 1 {
                        Divider().padding(.leading, 25)
                    }
                }
            }
            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(white: 0.88), lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(18)
        .frame(width: 390)
        .background(Color(white: 0.97))
        .environment(\.colorScheme, .light)
    }

    private func summaryPill(grade: Int, text: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(GradeColorPalette.color(forGrade: grade))
                .frame(width: 7, height: 7)
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.black)
        }
    }
}
