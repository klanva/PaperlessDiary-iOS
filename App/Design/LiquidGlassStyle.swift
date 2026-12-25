import SwiftUI
import DiaryCore

private struct ProfileMorphNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

public extension EnvironmentValues {
    var profileMorphNamespace: Namespace.ID? {
        get { self[ProfileMorphNamespaceKey.self] }
        set { self[ProfileMorphNamespaceKey.self] = newValue }
    }
}

/// System glass for floating controls and navigation. Lesson content uses ordinary
/// grouped backgrounds so reading does not depend on the material behind the text.
public struct GlassControlGroup<Content: View>: View {
    private let spacing: CGFloat
    private let content: () -> Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
#else
        content()
#endif
    }
}

private struct FloatingGlassCapsuleModifier: ViewModifier {
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            let tinted = tint.map { Glass.regular.tint($0) } ?? Glass.regular
            let finalGlass = interactive ? tinted.interactive() : tinted
            content
                .glassEffect(finalGlass, in: .capsule)
                .overlay {
                    if contrast == .increased {
                        Capsule().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                    }
                }
        } else {
            fallback(content)
        }
#else
        fallback(content)
#endif
    }

    @ViewBuilder
    private func fallback(_ content: Content) -> some View {
        if let tint {
            content
                .background(tint.gradient, in: Capsule())
        } else if reduceTransparency {
            content.background(Color(.secondarySystemBackground), in: Capsule())
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

/// Clear Liquid Glass reserved strictly for interactive controls floating over visually rich
/// dark/gradient surfaces (Apple HIG `Materials › Liquid Glass` variant rule, e.g. Apple Wallet card).
private struct FloatingGlassClearCapsuleModifier: ViewModifier {
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            let glass = interactive ? Glass.clear.interactive() : Glass.clear
            content
                .glassEffect(glass, in: .capsule)
                .overlay {
                    if contrast == .increased {
                        Capsule().strokeBorder(Color.white.opacity(0.65), lineWidth: 1)
                    }
                }
        } else if reduceTransparency {
            content
                .background(Color(red: 0.06, green: 0.15, blue: 0.34), in: Capsule())
                .overlay {
                    if contrast == .increased {
                        Capsule().strokeBorder(Color.white.opacity(0.65), lineWidth: 1)
                    }
                }
        } else {
            content
                .background(Color.white.opacity(0.22), in: Capsule())
                .overlay {
                    if contrast == .increased {
                        Capsule().strokeBorder(Color.white.opacity(0.65), lineWidth: 1)
                    }
                }
        }
#else
        content
            .background(Color.white.opacity(0.22), in: Capsule())
            .overlay {
                if contrast == .increased {
                    Capsule().strokeBorder(Color.white.opacity(0.65), lineWidth: 1)
                }
            }
#endif
    }
}

private struct FloatingGlassRoundedModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            let tinted = tint.map { Glass.regular.tint($0) } ?? Glass.regular
            let finalGlass = interactive ? tinted.interactive() : tinted
            content
                .glassEffect(finalGlass, in: .rect(cornerRadius: cornerRadius))
                .overlay {
                    if contrast == .increased {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                    }
                }
        } else {
            fallback(content)
        }
#else
        fallback(content)
#endif
    }

    @ViewBuilder
    private func fallback(_ content: Content) -> some View {
        if let tint {
            content
                .background(tint, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        }
    }
}

private struct AdaptiveGlassButtonModifier: ViewModifier {
    let prominent: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else {
            if prominent {
                content.buttonStyle(.borderedProminent)
            } else {
                content.buttonStyle(.bordered)
            }
        }
#else
        if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
#endif
    }
}

private struct AdaptiveSoftScrollEdgeModifier: ViewModifier {
    let edges: Edge.Set

    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            content
        }
#else
        content
#endif
    }
}

private struct AdaptiveTabBarMinimizeModifier: ViewModifier {
    func body(content: Content) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
#else
        content
#endif
    }
}

private struct ZoomSheetModifier<ID: Hashable>: ViewModifier {
    let sourceID: ID
    let namespace: Namespace.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let namespace, !reduceMotion {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}

public extension View {
    func floatingGlassCapsule(tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(FloatingGlassCapsuleModifier(tint: tint, interactive: interactive))
    }

    func floatingGlassClearCapsule(interactive: Bool = true) -> some View {
        modifier(FloatingGlassClearCapsuleModifier(interactive: interactive))
    }

    func floatingGlassRounded(cornerRadius: CGFloat = 14, tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(FloatingGlassRoundedModifier(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }

    func adaptiveGlassButton(prominent: Bool = false) -> some View {
        modifier(AdaptiveGlassButtonModifier(prominent: prominent))
    }

    func adaptiveSoftScrollEdge(_ edges: Edge.Set = .vertical) -> some View {
        modifier(AdaptiveSoftScrollEdgeModifier(edges: edges))
    }

    func adaptiveTabBarMinimize() -> some View {
        modifier(AdaptiveTabBarMinimizeModifier())
    }

    @ViewBuilder
    func adaptiveLessonBottomAccessory<Accessory: View>(
        isEnabled: Bool,
        @ViewBuilder accessory: @escaping () -> Accessory
    ) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.1, *) {
            self.tabViewBottomAccessory(isEnabled: isEnabled, content: accessory)
        } else if #available(iOS 26.0, *) {
            if isEnabled {
                self.tabViewBottomAccessory(content: accessory)
            } else {
                self
            }
        } else {
            self
        }
#else
        self
#endif
    }

    @ViewBuilder
    func adaptiveSheetChrome(detents: Set<PresentationDetent> = [.large]) -> some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            // Native iOS 26/27 floating concentric Liquid Glass sheet (no forced cornerRadius override)
            self
                .presentationDetents(detents)
                .presentationDragIndicator(.visible)
        } else {
            self
                .presentationDetents(detents)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
#else
        self
            .presentationDetents(detents)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
#endif
    }

    @ViewBuilder
    func adaptiveZoomTransitionSource<ID: Hashable>(_ id: ID, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            self.matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func adaptiveZoomSheetTransition<ID: Hashable>(sourceID: ID, in namespace: Namespace.ID?) -> some View {
        modifier(ZoomSheetModifier(sourceID: sourceID, namespace: namespace))
    }
}

/// Native iOS 26 Liquid Glass slider with magnetic tick marks and live magnifying glass thumb.
public struct AdaptiveTickSlider: View {
    public let title: String
    @Binding public var value: Double
    public let range: ClosedRange<Double>
    public let step: Double
    public let ticks: [Double]
    public let minIcon: String?
    public let maxIcon: String?
    public let onTickChange: (() -> Void)?

    public init(
        title: String,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double,
        ticks: [Double],
        minIcon: String? = nil,
        maxIcon: String? = nil,
        onTickChange: (() -> Void)? = nil
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.step = step
        self.ticks = ticks
        self.minIcon = minIcon
        self.maxIcon = maxIcon
        self.onTickChange = onTickChange
    }

    private var steppedBinding: Binding<Double> {
        Binding(
            get: { min(range.upperBound, max(range.lowerBound, value)) },
            set: { raw in
                let clamped = min(range.upperBound, max(range.lowerBound, raw))
                // Keep the exact upper endpoint when the balance includes kopecks.
                let next: Double
                if step > 0 && clamped < range.upperBound {
                    let snapped = range.lowerBound + ((clamped - range.lowerBound) / step).rounded() * step
                    let clean = (snapped * 100).rounded() / 100
                    next = min(range.upperBound, max(range.lowerBound, clean))
                } else {
                    next = clamped
                }
                guard abs(value - next) > max(step, 1) * 1e-8 else { return }
                value = next
                onTickChange?()
            }
        )
    }

    public var body: some View { sliderControl }

    @ViewBuilder
    private var sliderControl: some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let minIcon, let maxIcon, ticksMatchSteps {
                // A uniform scale lets iOS handle detents and VoiceOver increments directly.
                Slider(value: steppedBinding, in: range, step: step) {
                    Text(title)
                } minimumValueLabel: {
                    Image(systemName: minIcon).foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Image(systemName: maxIcon).foregroundStyle(.secondary)
                } tick: { mark in
                    SliderTick(mark)
                }
            } else if ticksMatchSteps {
                Slider(value: steppedBinding, in: range, step: step) {
                    Text(title)
                } tick: { mark in
                    SliderTick(mark)
                }
            } else if let minIcon, let maxIcon {
                Slider(value: steppedBinding, in: range) {
                    Text(title)
                } minimumValueLabel: {
                    Image(systemName: minIcon)
                        .foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Image(systemName: maxIcon)
                        .foregroundStyle(.secondary)
                } ticks: {
                    SliderTickContentForEach(ticks, id: \.self) { tick in
                        SliderTick(tick)
                    }
                }
            } else {
                Slider(value: steppedBinding, in: range) {
                    Text(title)
                } ticks: {
                    SliderTickContentForEach(ticks, id: \.self) { tick in
                        SliderTick(tick)
                    }
                }
            }
        } else {
            legacySlider
        }
#else
        legacySlider
#endif
    }

    private var ticksMatchSteps: Bool {
        guard step > 0, ticks.first == range.lowerBound, ticks.last == range.upperBound else { return false }
        return ticks.enumerated().allSatisfy { index, mark in
            abs(range.lowerBound + Double(index) * step - mark) < step * 1e-6
        }
    }

    @ViewBuilder
    private var legacySlider: some View {
        if let minIcon, let maxIcon {
            Slider(value: steppedBinding, in: range) {
                Text(title)
            } minimumValueLabel: {
                Image(systemName: minIcon)
                    .foregroundStyle(.secondary)
            } maximumValueLabel: {
                Image(systemName: maxIcon)
                    .foregroundStyle(.secondary)
            }
        } else if ticksMatchSteps {
            Slider(value: steppedBinding, in: range, step: step) {
                Text(title)
            }
        } else {
            Slider(value: steppedBinding, in: range) {
                Text(title)
            }
        }
    }
}

/// Persistent floating lesson status bar seated cleanly above/inline with the Liquid Glass TabView on iOS 26+.
public struct LiveLessonAccessoryView: View {
    public let live: LiveLessonState
    public let onTap: () -> Void

    public init(live: LiveLessonState, onTap: @escaping () -> Void) {
        self.live = live
        self.onTap = onTap
    }

    public var body: some View {
#if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            LiveLessonAccessoryPlacementBridge(live: live, onTap: onTap)
        } else {
            LiveLessonAccessoryContent(live: live, isInlinePlacement: false, onTap: onTap)
        }
#else
        LiveLessonAccessoryContent(live: live, isInlinePlacement: false, onTap: onTap)
#endif
    }
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
private struct LiveLessonAccessoryPlacementBridge: View {
    let live: LiveLessonState
    let onTap: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        LiveLessonAccessoryContent(
            live: live,
            isInlinePlacement: placement == .inline,
            onTap: onTap
        )
    }
}
#endif

private struct LiveLessonAccessoryContent: View {
    let live: LiveLessonState
    let isInlinePlacement: Bool
    let onTap: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var counterWidth: CGFloat = 66

    var body: some View {
        if let lesson = live.lesson, let start = live.startDate, let end = live.endDate {
            let title = live.phase == .inProgress ? "До звонка" : "До начала"
            Button(action: onTap) {
                HStack(spacing: 10) {
                    Image(systemName: live.phase == .inProgress ? "bell" : "clock")
                        .font(.subheadline.weight(.medium))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if !isInlinePlacement && !typeSize.isAccessibilitySize {
                            if live.phase == .upcoming {
                                Text(lesson.subjectName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            } else if let next = live.nextLesson {
                                Text("Далее · \(next.subjectName) в \(next.startTimeLabel)")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    if end > start {
                        Text(timerInterval: start...end, countsDown: true)
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .frame(width: counterWidth, alignment: .trailing)
                            .foregroundStyle(live.phase == .inProgress ? GradeColorPalette.color(forGrade: 5) : Color.accentColor)
                            .layoutPriority(1)
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityHint("Открыть расписание")
            .buttonStyle(.plain)
            .accessibilityIdentifier("lesson.accessory")
        }
    }
}
