import Foundation
import DiaryCore
#if canImport(CoreSpotlight) && canImport(UniformTypeIdentifiers)
import CoreSpotlight
import UniformTypeIdentifiers
#endif

public enum SpotlightIndexer {
    private static let domainIdentifier = "com.andrewbpc.paperlessdiary.content"

    public static func index(sections: [HomeworkDaySection], grades: [SubjectGradesSummary], useWeights: Bool) {
#if canImport(CoreSpotlight) && canImport(UniformTypeIdentifiers)
        var items: [CSSearchableItem] = []
        let today = CalendarDay.today

        let upcomingSections = sections.filter { $0.date >= today && $0.date <= today.addingDays(7) }
        for sec in upcomingSections {
            for card in sec.items where !card.isPlaceholder {
                let rawBody = card.tasks
                    .compactMap { $0.taskName?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && $0 != HomeworkTransferEngine.noDataText }
                    .joined(separator: "; ")
                guard !rawBody.isEmpty else { continue }

                let attrs = CSSearchableItemAttributeSet(contentType: .text)
                attrs.title = "\(card.subject) — ДЗ на \(sec.date.ruShortDateTitle)"
                attrs.contentDescription = rawBody
                attrs.keywords = ["ДЗ", "домашнее задание", card.subject, sec.date.ruWeekdayName]

                let item = CSSearchableItem(
                    uniqueIdentifier: "paperlessdiary://diary?date=\(sec.date.isoString)#\(card.id)",
                    domainIdentifier: domainIdentifier,
                    attributeSet: attrs
                )
                items.append(item)
            }
        }

        for grade in grades.prefix(20) {
            let attrs = CSSearchableItemAttributeSet(contentType: .text)
            let avg = GradeCalculator.formatAverage(grade.displayedAverage(useWeights: useWeights))
            attrs.title = "\(grade.subjectName) · средний балл \(avg)"
            attrs.contentDescription = "Оценок: \(grade.evaluatedMarks.count)"
            attrs.keywords = ["оценки", "балл", grade.subjectName]

            let item = CSSearchableItem(
                uniqueIdentifier: "paperlessdiary://grades#\(grade.subjectName)",
                domainIdentifier: domainIdentifier,
                attributeSet: attrs
            )
            items.append(item)
        }

        let searchableIndex = CSSearchableIndex.default()
        searchableIndex.deleteSearchableItems(withDomainIdentifiers: [domainIdentifier]) { _ in
            guard !items.isEmpty else { return }
            searchableIndex.indexSearchableItems(items, completionHandler: nil)
        }
#endif
    }

    public static func clearIndex() {
#if canImport(CoreSpotlight)
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domainIdentifier], completionHandler: nil)
#endif
    }
}
