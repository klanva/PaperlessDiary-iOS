import SwiftUI

/// Unified Apple-style semantic icon & tint palette for Russian school subjects.
/// Used consistently across Diary, Planner, Grades, Subject Detail, Schedule, and History
/// so the user recognizes any subject in <200ms by shape and color.
public struct SubjectVisual: Sendable {
    public let symbol: String
    public let color: Color

    public init(symbol: String, color: Color) {
        self.symbol = symbol
        self.color = color
    }
}

public enum SubjectVisuals {
    public static func visual(for subjectName: String) -> SubjectVisual {
        let low = subjectName.lowercased()

        if low.contains("алгебр") || low.contains("математ") || low.contains("вероятн") || low.contains("статист") {
            return SubjectVisual(symbol: "function", color: Color(red: 0.16, green: 0.48, blue: 0.94))
        }
        if low.contains("геометр") || low.contains("черчен") {
            return SubjectVisual(symbol: "triangle.fill", color: Color(red: 0.34, green: 0.38, blue: 0.88))
        }
        if low.contains("физик") || low.contains("астроном") {
            return SubjectVisual(symbol: "atom", color: Color(red: 0.54, green: 0.32, blue: 0.88))
        }
        if low.contains("хими") {
            return SubjectVisual(symbol: "flask.fill", color: Color(red: 0.08, green: 0.66, blue: 0.56))
        }
        if low.contains("биолог") || low.contains("эколог") || low.contains("природ") {
            return SubjectVisual(symbol: "leaf.fill", color: Color(red: 0.16, green: 0.68, blue: 0.36))
        }
        if low.contains("информат") || low.contains("программ") || low.contains("робот") {
            return SubjectVisual(symbol: "chevron.left.forwardslash.chevron.right", color: Color(red: 0.08, green: 0.58, blue: 0.82))
        }
        if low.contains("русск") || low.contains("родной язык") {
            return SubjectVisual(symbol: "textformat.abc", color: Color(red: 0.90, green: 0.32, blue: 0.34))
        }
        if low.contains("литератур") || low.contains("чтен") {
            return SubjectVisual(symbol: "book.closed.fill", color: Color(red: 0.86, green: 0.30, blue: 0.54))
        }
        if low.contains("англ") || low.contains("немец") || low.contains("франц") || low.contains("испан") || low.contains("китай") || low.contains("иностран") {
            return SubjectVisual(symbol: "character.bubble.fill", color: Color(red: 0.20, green: 0.56, blue: 0.92))
        }
        if low.contains("истор") {
            return SubjectVisual(symbol: "building.columns.fill", color: Color(red: 0.84, green: 0.54, blue: 0.14))
        }
        if low.contains("географ") {
            return SubjectVisual(symbol: "globe.europe.africa.fill", color: Color(red: 0.12, green: 0.64, blue: 0.64))
        }
        if low.contains("обществ") || low.contains("прав") || low.contains("эконом") {
            return SubjectVisual(symbol: "person.3.fill", color: Color(red: 0.36, green: 0.42, blue: 0.82))
        }
        if low.contains("физкульт") || low.contains("физическая культура") || low.contains("спорт") {
            return SubjectVisual(symbol: "figure.run", color: Color(red: 0.94, green: 0.48, blue: 0.14))
        }
        if low.contains("обж") || low.contains("обзр") || low.contains("безопасн") {
            return SubjectVisual(symbol: "shield.checkered", color: Color(red: 0.84, green: 0.24, blue: 0.24))
        }
        if low.contains("изо") || low.contains("искусств") || low.contains("мхк") || low.contains("рисован") {
            return SubjectVisual(symbol: "paintbrush.fill", color: Color(red: 0.88, green: 0.36, blue: 0.66))
        }
        if low.contains("музык") {
            return SubjectVisual(symbol: "music.note", color: Color(red: 0.72, green: 0.34, blue: 0.86))
        }
        if low.contains("технолог") || low.contains("труд") {
            return SubjectVisual(symbol: "wrench.and.screwdriver.fill", color: Color(red: 0.52, green: 0.56, blue: 0.62))
        }
        if low.contains("проект") || low.contains("разговор") {
            return SubjectVisual(symbol: "lightbulb.fill", color: Color(red: 0.92, green: 0.66, blue: 0.12))
        }

        // Deterministic pleasant tint for custom/elective subjects
        let palette: [Color] = [
            Color(red: 0.20, green: 0.52, blue: 0.88),
            Color(red: 0.46, green: 0.36, blue: 0.86),
            Color(red: 0.14, green: 0.64, blue: 0.52),
            Color(red: 0.86, green: 0.48, blue: 0.18)
        ]
        let hash = abs(low.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) })
        return SubjectVisual(symbol: "book.pages.fill", color: palette[hash % palette.count])
    }
}

/// Compact Apple-style subject badge (icon on subtle tinted rounded square).
struct SubjectIconBadge: View {
    let subjectName: String
    var size: CGFloat = 32

    var body: some View {
        let vis = SubjectVisuals.visual(for: subjectName)
        Image(systemName: vis.symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(vis.color)
            .frame(width: size, height: size)
            .background(vis.color.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.30, style: .continuous))
    }
}
