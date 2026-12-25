import Foundation
import Observation
import SwiftUI
import DiaryCore
#if canImport(UIKit)
import UIKit
#endif

public enum DiaryTabID: String, CaseIterable, Codable, Identifiable, Sendable {
    case diary = "diary"
    case schedule = "schedule"
    case grades = "grades"
    case food = "food"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .diary: return "Дневник"
        case .schedule: return "Уроки"
        case .grades: return "Оценки"
        case .food: return "Питание"
        }
    }

    public var systemImage: String {
        switch self {
        case .diary: return "book.closed"
        case .schedule: return "clock"
        case .grades: return "chart.bar"
        case .food: return "fork.knife"
        }
    }

    public var canHide: Bool { self != .diary }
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

public enum DiaryAccentTheme: String, CaseIterable, Codable, Identifiable, Sendable {
    case blue = "blue"
    case indigo = "indigo"
    case mint = "mint"
    case orange = "orange"
    case rose = "rose"
    case graphite = "graphite"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blue: return "Синий"
        case .indigo: return "Индиго"
        case .mint: return "Изумруд"
        case .orange: return "Янтарь"
        case .rose: return "Коралл"
        case .graphite: return "Графит"
        }
    }

    /// Foreground shared by the selected date, monogram and filled status controls.
    public var inkOnAccent: Color {
        switch self {
        case .mint, .orange: return .black
        case .blue, .indigo, .rose: return .white
        case .graphite:
#if canImport(UIKit)
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark ? .black : .white
            })
#else
            return .white
#endif
        }
    }

    public var color: Color {
        switch self {
        case .blue: return .blue
        case .indigo: return .indigo
        case .mint: return .mint
        case .orange: return .orange
        case .rose: return .pink
        case .graphite:
#if canImport(UIKit)
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.62, green: 0.68, blue: 0.76, alpha: 1.0)
                    : UIColor(red: 0.30, green: 0.35, blue: 0.42, alpha: 1.0)
            })
#else
            return Color(red: 0.36, green: 0.41, blue: 0.48)
#endif
        }
    }
}

@Observable
@MainActor
public final class DiaryPreferences {
    @ObservationIgnored private let defaults: UserDefaults

    public var isTransferHwEnabled: Bool {
        didSet { defaults.set(isTransferHwEnabled, forKey: "isTransferHwEnabled") }
    }
    public var isUsedWeight: Bool {
        didSet { defaults.set(isUsedWeight, forKey: "isUsedWeight") }
    }
    public var highlightMarks: Bool {
        didSet { defaults.set(highlightMarks, forKey: "highlightMarks") }
    }
    public var showCopyToast: Bool {
        didSet { defaults.set(showCopyToast, forKey: "showCopyToast") }
    }
    public var hideEmptySubjectsInDiary: Bool {
        didSet { defaults.set(hideEmptySubjectsInDiary, forKey: "hideEmptySubjectsInDiary") }
    }
    public var completedTaskBehavior: CompletedTaskBehavior {
        didSet { defaults.set(completedTaskBehavior.rawValue, forKey: "completedTaskBehavior") }
    }
    private var cutoff: Double
    public var gradeRoundingCutoff: Double {
        get { cutoff }
        set {
            let next = GradeThresholds(cutoff: newValue).cutoff
            guard cutoff != next else { return }
            cutoff = next
            hasUserCustomizedCutoff = true
            defaults.set(cutoff, forKey: "gradeRoundingCutoff")
        }
    }
    public var hasUserCustomizedCutoff: Bool {
        didSet { defaults.set(hasUserCustomizedCutoff, forKey: "hasUserCustomizedCutoffV1") }
    }
    public var hasPromptedCutoffInference: Bool {
        didSet { defaults.set(hasPromptedCutoffInference, forKey: "hasPromptedCutoffInferenceV1") }
    }
    public var workWeights: WorkWeightConfiguration {
        didSet { saveWorkWeights() }
    }
    public var hapticsEnabled: Bool {
        didSet { defaults.set(hapticsEnabled, forKey: "hapticsEnabled") }
    }
    public var hapticsProfile: HapticsProfile {
        didSet { defaults.set(hapticsProfile.rawValue, forKey: "hapticsProfile") }
    }
    public var hapticsStrength: Int {
        didSet { defaults.set(hapticsStrength, forKey: "hapticsStrength") }
    }
    public var hapticsIntensity: Double {
        didSet {
            let clamped = min(1.0, max(0.30, hapticsIntensity))
            defaults.set(clamped, forKey: "hapticsIntensity")
            let mapped = clamped < 0.50 ? 1 : (clamped > 0.85 ? 3 : 2)
            if hapticsStrength != mapped {
                hapticsStrength = mapped
            }
        }
    }
    public var diaryHorizonDays: Int {
        didSet {
            let clamped = min(28, max(7, diaryHorizonDays))
            defaults.set(clamped, forKey: "diaryHorizonDays")
        }
    }
    public var accentTheme: DiaryAccentTheme {
        didSet { defaults.set(accentTheme.rawValue, forKey: "accentTheme") }
    }
    public var biometricLockEnabled: Bool {
        didSet { defaults.set(biometricLockEnabled, forKey: "biometricLockEnabled") }
    }
    public var showLiveLessonAccessory: Bool {
        didSet { defaults.set(showLiveLessonAccessory, forKey: "showLiveLessonAccessory") }
    }
    public var notifyNewGrades: Bool {
        didSet { defaults.set(notifyNewGrades, forKey: "notifyNewGrades") }
    }
    public var notifyGateway: Bool {
        didSet { defaults.set(notifyGateway, forKey: "notifyGateway") }
    }
    public var notifyHomeworkReminder: Bool {
        didSet { defaults.set(notifyHomeworkReminder, forKey: "notifyHomeworkReminder") }
    }
    public var homeworkReminderMinutes: Int {
        didSet {
            let clamped = min(23 * 60 + 30, max(12 * 60, homeworkReminderMinutes))
            homeworkReminderMinutes = clamped
            defaults.set(clamped, forKey: "homeworkReminderMinutes")
        }
    }
    public var notifyLowBalance: Bool {
        didSet { defaults.set(notifyLowBalance, forKey: "notifyLowBalance") }
    }
    public var lowBalanceThresholdRub: Int {
        didSet {
            let clamped = min(1000, max(50, lowBalanceThresholdRub))
            lowBalanceThresholdRub = clamped
            defaults.set(clamped, forKey: "lowBalanceThresholdRub")
        }
    }
    public var barkConfig: BarkConfiguration {
        didSet { saveBarkConfig() }
    }
    public var syncHub: SyncHubConfig {
        didSet { saveSyncHubConfig() }
    }
    public var selectedEducationId: Int {
        didSet { defaults.set(selectedEducationId, forKey: "selectedEducationId") }
    }
    public var visiblePrimaryTabs: [DiaryTabID] {
        didSet {
            let raw = visiblePrimaryTabs.map(\.rawValue)
            defaults.set(raw, forKey: "visiblePrimaryTabsV3")
        }
    }
    public var plannerCompletedMap: [Int: Set<String>] {
        didSet { savePlannerMap() }
    }

    public var gradeThresholds: GradeThresholds {
        GradeThresholds(cutoff: gradeRoundingCutoff)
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

        let storedCutoff = defaults.object(forKey: "gradeRoundingCutoff") as? Double
        self.cutoff = GradeThresholds(cutoff: storedCutoff ?? GradeThresholds.defaultCutoff).cutoff
        self.hasUserCustomizedCutoff = defaults.object(forKey: "hasUserCustomizedCutoffV1") as? Bool ?? (storedCutoff != nil)
        self.hasPromptedCutoffInference = defaults.object(forKey: "hasPromptedCutoffInferenceV1") as? Bool ?? false
        if let weightData = defaults.data(forKey: "workWeightConfigurationV1"),
           let decodedWeights = try? JSONDecoder().decode(WorkWeightConfiguration.self, from: weightData) {
            self.workWeights = decodedWeights
        } else {
            self.workWeights = .standard
        }

        self.hapticsEnabled = defaults.object(forKey: "hapticsEnabled") as? Bool ?? true
        let rawProfile = defaults.string(forKey: "hapticsProfile") ?? HapticsProfile.crisp.rawValue
        self.hapticsProfile = HapticsProfile(rawValue: rawProfile) ?? .crisp

        let savedStrength = defaults.integer(forKey: "hapticsStrength")
        let validStrength = (1...3).contains(savedStrength) ? savedStrength : 2
        self.hapticsStrength = validStrength

        if let storedIntensity = defaults.object(forKey: "hapticsIntensity") as? Double {
            self.hapticsIntensity = min(1.0, max(0.30, storedIntensity))
        } else {
            self.hapticsIntensity = validStrength == 1 ? 0.45 : (validStrength == 3 ? 1.0 : 0.75)
        }

        let storedHorizon = defaults.integer(forKey: "diaryHorizonDays")
        self.diaryHorizonDays = (7...28).contains(storedHorizon) ? storedHorizon : 14

        let rawAccent = defaults.string(forKey: "accentTheme") ?? DiaryAccentTheme.blue.rawValue
        self.accentTheme = DiaryAccentTheme(rawValue: rawAccent) ?? .blue

        self.biometricLockEnabled = defaults.object(forKey: "biometricLockEnabled") as? Bool ?? false
        self.showLiveLessonAccessory = defaults.object(forKey: "showLiveLessonAccessory") as? Bool ?? true
        self.notifyNewGrades = defaults.object(forKey: "notifyNewGrades") as? Bool ?? true
        self.notifyGateway = defaults.object(forKey: "notifyGateway") as? Bool ?? true
        self.notifyHomeworkReminder = defaults.object(forKey: "notifyHomeworkReminder") as? Bool ?? true
        let storedReminder = defaults.object(forKey: "homeworkReminderMinutes") as? Int
        self.homeworkReminderMinutes = storedReminder.map { min(23 * 60 + 30, max(12 * 60, $0)) } ?? (19 * 60 + 30)
        self.notifyLowBalance = defaults.object(forKey: "notifyLowBalance") as? Bool ?? true
        let storedThreshold = defaults.object(forKey: "lowBalanceThresholdRub") as? Int
        self.lowBalanceThresholdRub = storedThreshold.map { min(1000, max(50, $0)) } ?? 200
        if let barkData = defaults.data(forKey: "barkConfigurationV1"),
           let decodedBark = try? JSONDecoder().decode(BarkConfiguration.self, from: barkData) {
            self.barkConfig = decodedBark
        } else {
            self.barkConfig = BarkConfiguration()
        }
        if let syncData = defaults.data(forKey: "syncHubConfigurationV1"),
           let decodedSync = try? JSONDecoder().decode(SyncHubConfig.self, from: syncData) {
            self.syncHub = decodedSync
        } else {
            self.syncHub = SyncHubConfig()
        }
        self.selectedEducationId = defaults.integer(forKey: "selectedEducationId")

        if let rawTabs = defaults.stringArray(forKey: "visiblePrimaryTabsV3") ?? defaults.stringArray(forKey: "visiblePrimaryTabsV2") {
            let parsed = rawTabs.compactMap(DiaryTabID.init(rawValue:))
            var ordered = parsed.contains(.diary) ? parsed : ([.diary] + parsed)
            if ordered.isEmpty { ordered = DiaryTabID.allCases }
            self.visiblePrimaryTabs = ordered
        } else {
            self.visiblePrimaryTabs = DiaryTabID.allCases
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

    public func setTasksCompleted(_ keys: [String], completed: Bool, educationId: Int) {
        var set = plannerCompletedMap[educationId] ?? []
        for k in keys {
            if completed {
                set.insert(k)
            } else {
                set.remove(k)
            }
        }
        plannerCompletedMap[educationId] = set
    }

    public func isTabVisible(_ tab: DiaryTabID) -> Bool {
        tab == .diary || visiblePrimaryTabs.contains(tab)
    }

    public func setTabVisible(_ tab: DiaryTabID, visible: Bool) {
        guard tab.canHide else { return }
        if visible {
            if !visiblePrimaryTabs.contains(tab) {
                let desired = Set(visiblePrimaryTabs + [tab])
                visiblePrimaryTabs = DiaryTabID.allCases.filter { desired.contains($0) }
            }
        } else {
            visiblePrimaryTabs.removeAll { $0 == tab }
        }
    }

    @discardableResult
    public func applyPastedBarkDestination(_ raw: String) -> Bool {
        let parsed = BarkConfiguration.parsePastedDestination(raw)
        var next = barkConfig
        var changed = false
        if let server = parsed.serverURL, !server.isEmpty {
            next.serverURL = server
            changed = true
        }
        if !parsed.deviceKey.isEmpty {
            next.deviceKey = parsed.deviceKey
            next.isEnabled = true
            changed = true
        }
        if changed {
            barkConfig = next
        }
        return changed
    }

    private func saveWorkWeights() {
        if let data = try? JSONEncoder().encode(workWeights) {
            defaults.set(data, forKey: "workWeightConfigurationV1")
        }
    }

    private func saveSyncHubConfig() {
        if let data = try? JSONEncoder().encode(syncHub) {
            defaults.set(data, forKey: "syncHubConfigurationV1")
        }
    }

    private func saveBarkConfig() {
        if let data = try? JSONEncoder().encode(barkConfig) {
            defaults.set(data, forKey: "barkConfigurationV1")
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
