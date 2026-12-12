import Foundation
import DiaryCore

public enum DiaryTabID: String, CaseIterable, Codable, Identifiable, Sendable {
    case diary = "diary"
    case grades = "grades"
    case schedule = "schedule"
    case food = "food"
    case more = "more"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .diary: return "Дневник"
        case .grades: return "Оценки"
        case .schedule: return "Уроки"
        case .food: return "Питание"
        case .more: return "Ещё"
        }
    }

    public var systemImage: String {
        switch self {
        case .diary: return "book.closed"
        case .grades: return "chart.bar.xaxis"
        case .schedule: return "calendar"
        case .food: return "fork.knife"
        case .more: return "ellipsis.circle"
        }
    }

    public var canHide: Bool { self != .more }
}

public enum HapticsProfile: String, CaseIterable, Codable, Identifiable, Sendable {
    case crisp = "crisp"
    case gentle = "gentle"
    case system = "system"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .crisp: return "Чёткий"
        case .gentle: return "Мягкий"
        case .system: return "Системный"
        }
    }
}

@MainActor
public final class DiaryPreferences: ObservableObject {
    private let defaults: UserDefaults

    @Published public var isTransferHwEnabled: Bool {
        didSet { defaults.set(isTransferHwEnabled, forKey: "isTransferHwEnabled") }
    }
    @Published public var isUsedWeight: Bool {
        didSet { defaults.set(isUsedWeight, forKey: "isUsedWeight") }
    }
    @Published public var highlightMarks: Bool {
        didSet { defaults.set(highlightMarks, forKey: "highlightMarks") }
    }
    @Published public var showCopyToast: Bool {
        didSet { defaults.set(showCopyToast, forKey: "showCopyToast") }
    }
    @Published public var hideEmptySubjectsInDiary: Bool {
        didSet { defaults.set(hideEmptySubjectsInDiary, forKey: "hideEmptySubjectsInDiary") }
    }
    @Published public var completedTaskBehavior: CompletedTaskBehavior {
        didSet { defaults.set(completedTaskBehavior.rawValue, forKey: "completedTaskBehavior") }
    }
    @Published public var hapticsEnabled: Bool {
        didSet { defaults.set(hapticsEnabled, forKey: "hapticsEnabled") }
    }
    @Published public var hapticsProfile: HapticsProfile {
        didSet { defaults.set(hapticsProfile.rawValue, forKey: "hapticsProfile") }
    }
    @Published public var hapticsStrength: Int {
        didSet { defaults.set(hapticsStrength, forKey: "hapticsStrength") }
    }
    @Published public var biometricLockEnabled: Bool {
        didSet { defaults.set(biometricLockEnabled, forKey: "biometricLockEnabled") }
    }
    @Published public var showLiveLessonAccessory: Bool {
        didSet { defaults.set(showLiveLessonAccessory, forKey: "showLiveLessonAccessory") }
    }
    @Published public var selectedEducationId: Int {
        didSet { defaults.set(selectedEducationId, forKey: "selectedEducationId") }
    }
    @Published public var visiblePrimaryTabs: [DiaryTabID] {
        didSet {
            let raw = visiblePrimaryTabs.map(\.rawValue)
            defaults.set(raw, forKey: "visiblePrimaryTabs")
        }
    }
    @Published public var plannerCompletedMap: [Int: Set<String>] {
        didSet { savePlannerMap() }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isTransferHwEnabled = defaults.object(forKey: "isTransferHwEnabled") as? Bool ?? true
        self.isUsedWeight = defaults.object(forKey: "isUsedWeight") as? Bool ?? true
        self.highlightMarks = defaults.object(forKey: "highlightMarks") as? Bool ?? true
        self.showCopyToast = defaults.object(forKey: "showCopyToast") as? Bool ?? true
        self.hideEmptySubjectsInDiary = defaults.object(forKey: "hideEmptySubjectsInDiary") as? Bool ?? false
        let rawBehavior = defaults.string(forKey: "completedTaskBehavior") ?? CompletedTaskBehavior.strike.rawValue
        self.completedTaskBehavior = CompletedTaskBehavior(rawValue: rawBehavior) ?? .strike
        self.hapticsEnabled = defaults.object(forKey: "hapticsEnabled") as? Bool ?? true
        let rawProfile = defaults.string(forKey: "hapticsProfile") ?? HapticsProfile.crisp.rawValue
        self.hapticsProfile = HapticsProfile(rawValue: rawProfile) ?? .crisp
        let strength = defaults.integer(forKey: "hapticsStrength")
        self.hapticsStrength = (1...3).contains(strength) ? strength : 2
        self.biometricLockEnabled = defaults.object(forKey: "biometricLockEnabled") as? Bool ?? false
        self.showLiveLessonAccessory = defaults.object(forKey: "showLiveLessonAccessory") as? Bool ?? true
        self.selectedEducationId = defaults.integer(forKey: "selectedEducationId")

        if let rawTabs = defaults.stringArray(forKey: "visiblePrimaryTabs") {
            let parsed = rawTabs.compactMap(DiaryTabID.init(rawValue:)).filter(\.canHide)
            self.visiblePrimaryTabs = parsed.isEmpty ? [.diary, .grades, .schedule, .food] : parsed
        } else {
            self.visiblePrimaryTabs = [.diary, .grades, .schedule, .food]
        }

        if let data = defaults.data(forKey: "plannerCompletedMap"),
           let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) {
            var map: [Int: Set<String>] = [:]
            for (k, v) in decoded {
                if let edu = Int(k) { map[edu] = Set(v) }
            }
            self.plannerCompletedMap = map
        } else {
            self.plannerCompletedMap = [:]
        }
    }

    public func completedKeys(for educationId: Int) -> Set<String> {
        plannerCompletedMap[educationId] ?? []
    }

    public func toggleTaskCompleted(_ key: String, educationId: Int) {
        var set = plannerCompletedMap[educationId] ?? []
        if set.contains(key) {
            set.remove(key)
        } else {
            set.insert(key)
        }
        plannerCompletedMap[educationId] = set
    }

    public func isTabVisible(_ tab: DiaryTabID) -> Bool {
        tab == .more || visiblePrimaryTabs.contains(tab)
    }

    public func setTabVisible(_ tab: DiaryTabID, visible: Bool) {
        guard tab.canHide else { return }
        if visible {
            if !visiblePrimaryTabs.contains(tab) {
                visiblePrimaryTabs.append(tab)
            }
        } else {
            visiblePrimaryTabs.removeAll { $0 == tab }
        }
    }

    private func savePlannerMap() {
        var enc: [String: [String]] = [:]
        for (k, v) in plannerCompletedMap {
            enc[String(k)] = Array(v)
        }
        if let data = try? JSONEncoder().encode(enc) {
            defaults.set(data, forKey: "plannerCompletedMap")
        }
    }
}
