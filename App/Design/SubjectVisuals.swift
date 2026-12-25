import SwiftUI

/// Unified Apple-style semantic icon & tint palette for Russian school subjects.
/// Uses adaptive system colors so icons maintain high contrast in Light, Dark, and Increase Contrast modes.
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
        let low = subjectName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if low.contains("алгебр") || low.contains("математ") || low.contains("вероятн") || low.contains("статист") {
            return SubjectVisual(symbol: "function", color: .blue)
        }
        if low.contains("геометр") || low.contains("черчен") {
            return SubjectVisual(symbol: "triangle.fill", color: .indigo)
        }
        if low.contains("физик") || low.contains("астроном") {
            return SubjectVisual(symbol: "atom", color: .purple)
        }
        if low.contains("хими") {
            return SubjectVisual(symbol: "flask.fill", color: .teal)
        }
        if low.contains("биолог") || low.contains("эколог") || low.contains("природ") {
            return SubjectVisual(symbol: "leaf.fill", color: .green)
        }
        if low.contains("информат") || low.contains("программ") || low.contains("робот") {
            return SubjectVisual(symbol: "chevron.left.forwardslash.chevron.right", color: .cyan)
        }
        if low.contains("русск") || low.contains("родной язык") {
            return SubjectVisual(symbol: "textformat.abc", color: .red)
        }
        if low.contains("литератур") || low.contains("чтен") {
            return SubjectVisual(symbol: "book.closed.fill", color: .pink)
        }
        if low.contains("англ") || low.contains("немец") || low.contains("франц") || low.contains("испан") || low.contains("китай") || low.contains("иностран") {
            return SubjectVisual(symbol: "character.bubble.fill", color: .blue)
        }
        if low.contains("истор") {
            return SubjectVisual(symbol: "building.columns.fill", color: .brown)
        }
        if low.contains("географ") {
            return SubjectVisual(symbol: "globe.europe.africa.fill", color: .teal)
        }
        if low.contains("обществ") || low.contains("прав") || low.contains("эконом") {
            return SubjectVisual(symbol: "person.3.fill", color: .indigo)
        }
        if low.contains("физкульт") || low.contains("физическая культура") || low.contains("спорт") {
            return SubjectVisual(symbol: "figure.run", color: .orange)
        }
        if low.contains("обж") || low.contains("обзр") || low.contains("безопасн") {
            return SubjectVisual(symbol: "shield.checkered", color: .red)
        }
        if low == "изо" || low.contains("изобразит") || low.contains("искусств") || low.contains("мхк") || low.contains("рисован") {
            return SubjectVisual(symbol: "paintbrush.fill", color: .pink)
        }
        if low.contains("музык") {
            return SubjectVisual(symbol: "music.note", color: .purple)
        }
        if low.contains("технолог") || low.contains("труд") {
            return SubjectVisual(symbol: "wrench.and.screwdriver.fill", color: .secondary)
        }
        if low.contains("проект") || low.contains("разговор") {
            return SubjectVisual(symbol: "lightbulb.fill", color: .orange)
        }

        // Deterministic pleasant adaptive tint for custom/elective subjects
        let palette: [Color] = [.blue, .indigo, .teal, .orange]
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
