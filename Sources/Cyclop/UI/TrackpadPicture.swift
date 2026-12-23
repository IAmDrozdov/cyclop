import SwiftUI

/// The sliders of the Trackpad tab, each with a part of the picture that shows its value.
enum TrackpadTuning {
    case width, sensitivity, haptics
}

/// The trackpad to scale. A click picks a side or a corner; a finger on the real trackpad shows as a dot.
/// A strip is as wide as Edge Width, its marks are as far apart as the ticks and as long as they are strong.
struct TrackpadPicture: View {
    let settings: TrackpadSettings
    @ObservedObject var preview: TrackpadPreview
    /// The slider under the pointer: what it changes turns blue, with the number in the middle.
    let tuning: TrackpadTuning?
    @Binding var part: TrackpadPane.Part

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let radius: CGFloat = 16
    /// Between the trackpad's rim and the strips, and between a strip and a corner.
    private static let gap: CGFloat = 3
    /// Room for the icon beside a strip.
    private static let icon: CGFloat = 24

    var body: some View {
        GeometryReader { pad in
            let size = pad.size
            // Points in a millimetre, each way: the frame is a MacBook's shape and a Magic Trackpad is taller.
            let scale = CGSize(width: size.width / preview.surface.width, height: size.height / preview.surface.height)
            let cornerSize = CGSize(
                width: EdgeRecognizer.cornerSize * scale.width - Self.gap,
                height: EdgeRecognizer.cornerSize * scale.height - Self.gap)
            ZStack {
                RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                    .fill(Theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Theme.hairline))
                readout
                ZStack {
                    ForEach(TrackpadEdge.allCases, id: \.self) { edge in
                        let vertical = edge.isVertical
                        side(
                            edge, strip: settings.stripWidth * (vertical ? scale.width : scale.height) - Self.gap,
                            length: vertical
                                ? size.height - 2 * (cornerSize.height + 2 * Self.gap)
                                : size.width - 2 * (cornerSize.width + 2 * Self.gap),
                            scale: vertical ? scale.height : scale.width)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge.alignment)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Self.radius - Self.gap, style: .continuous))
                .padding(Self.gap)
                ForEach(TrackpadCorner.allCases, id: \.self) { corner(at: $0, size: cornerSize) }
                    .opacity(tuning == .sensitivity ? 0.3 : 1)
                ForEach(Array(preview.fingers.enumerated()), id: \.offset) { _, finger in
                    Circle()
                        .fill(.white.opacity(tuning == nil ? 0.75 : 0.25))
                        .frame(width: 14, height: 14)
                        .position(x: finger.x * size.width, y: finger.y * size.height)
                }
                .allowsHitTesting(false)
            }
        }
        .animation(Theme.contentAnimation, value: settings)
        .animation(Theme.contentAnimation, value: tuning)
        .animation(Theme.contentAnimation, value: part)
        .animation(Theme.contentAnimation, value: preview.sliding)
    }

    // MARK: - Sides and corners

    /// `scale` is along the side. The travel runs on over the corners, as a slide may, and off the trackpad when it is longer.
    private func side(_ edge: TrackpadEdge, strip: CGFloat, length: CGFloat, scale: CGFloat) -> some View {
        let action = settings.edges[edge] ?? .none
        let isChosen = part == .edge(edge) && tuning == nil
        let isBlue = preview.sliding == edge || (tuning == .width && action != .none)
        let travel = settings.fullTravel * scale
        let marked = tuning == .sensitivity ? max(travel, length) : length
        return Button {
            part = .edge(edge)
        } label: {
            ZStack(alignment: edge.alignment) {
                Color.clear
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(isBlue ? Color.accentColor : isChosen ? .white : Theme.surfaceHover)
                    .overlay {
                        if action.isLevel {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.accentColor)
                                .frame(width: edge.isVertical ? nil : travel, height: edge.isVertical ? travel : nil)
                                .opacity(tuning == .sensitivity ? 1 : 0)
                            StepMarks(
                                spacing: settings.stepTravel * scale,
                                length: max(settings.hapticStrength * (strip - 4), 0.5), isVertical: edge.isVertical
                            )
                            .stroke(markColor(isChosen: isChosen, isBlue: isBlue), style: .init(lineWidth: 1.5, lineCap: .round))
                            .frame(width: edge.isVertical ? nil : marked, height: edge.isVertical ? marked : nil)
                        }
                    }
                    .frame(width: edge.isVertical ? strip : nil, height: edge.isVertical ? nil : strip)
                Image(systemName: action.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(action == .none ? Theme.tertiary : .white)
                    .frame(width: Self.icon, height: Self.icon)
                    .padding(edge.side, strip)
            }
            .frame(
                width: edge.isVertical ? strip + Self.icon : length, height: edge.isVertical ? length : strip + Self.icon)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TrackpadPane.Part.edge(edge).title)
    }

    private func markColor(isChosen: Bool, isBlue: Bool) -> Color {
        if tuning == .haptics { return .accentColor }
        return isChosen && !isBlue ? .black.opacity(0.55) : .white.opacity(0.55)
    }

    private func corner(at corner: TrackpadCorner, size: CGSize) -> some View {
        let action = settings.corners[corner] ?? .none
        let isChosen = part == .corner(corner) && tuning == nil
        return Button {
            part = .corner(corner)
        } label: {
            corner.shape(outer: Self.radius - Self.gap, inner: 4)
                .fill(isChosen ? .white : Theme.surfaceHover)
                .overlay(
                    Image(systemName: action.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isChosen ? .black : action == .none ? Theme.tertiary : .white)
                )
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TrackpadPane.Part.corner(corner).title)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner.alignment)
        .padding(Self.gap)
    }

    // MARK: - The number in the middle

    @ViewBuilder private var readout: some View {
        if let tuning {
            ZStack {
                if tuning == .haptics {
                    Circle()
                        .fill(Color.accentColor.opacity(0.35))
                        .frame(width: 76 * settings.hapticStrength, height: 76 * settings.hapticStrength)
                    if !reduceMotion { ripple }
                }
                VStack(spacing: 0) {
                    Text(value(of: tuning))
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text(caption(of: tuning))
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.secondary)
                }
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    /// One ring for each tick felt under the finger, as wide as the tick is strong.
    private var ripple: some View {
        Circle()
            .stroke(Color.accentColor, lineWidth: 1 + 2 * settings.hapticStrength)
            .frame(width: 140 * settings.hapticStrength, height: 140 * settings.hapticStrength)
            .phaseAnimator([Ripple.rest, .struck, .gone], trigger: settings.hapticStrength) { ring, phase in
                ring
                    .scaleEffect(phase == .gone ? 1 : 0.6)
                    .opacity(phase == .struck ? 0.9 : 0)
            } animation: { phase in
                phase == .gone ? .easeOut(duration: 0.4) : nil
            }
    }

    private enum Ripple { case rest, struck, gone }

    private func value(of tuning: TrackpadTuning) -> String {
        switch tuning {
        case .width: localized("%@ mm", number(settings.stripWidth, digits: 1))
        case .sensitivity: localized("%@ mm", number(settings.fullTravel, digits: 0))
        case .haptics:
            settings.hapticStrength == 0
                ? localized("Off") : settings.hapticStrength.formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: appLanguage)))
        }
    }

    private func caption(of tuning: TrackpadTuning) -> String {
        switch tuning {
        case .width: localized("strip along the edge")
        case .sensitivity: localized("from nothing to full")
        case .haptics: localized("strength of a tick")
        }
    }

    private func number(_ value: Double, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).locale(Locale(identifier: appLanguage)))
    }
}

/// The ticks of a slide as marks across a strip, laid out from its middle.
private struct StepMarks: Shape {
    var spacing: CGFloat
    var length: CGFloat
    let isVertical: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(spacing, length) }
        set { (spacing, length) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard spacing > 1 else { return path }
        let reach = (isVertical ? rect.height : rect.width) / 2 - 4
        let count = max(Int(reach / spacing), 0)
        for step in -count...count {
            let along = CGFloat(step) * spacing
            if isVertical {
                path.move(to: CGPoint(x: rect.midX - length / 2, y: rect.midY + along))
                path.addLine(to: CGPoint(x: rect.midX + length / 2, y: rect.midY + along))
            } else {
                path.move(to: CGPoint(x: rect.midX + along, y: rect.midY - length / 2))
                path.addLine(to: CGPoint(x: rect.midX + along, y: rect.midY + length / 2))
            }
        }
        return path
    }
}

private extension EdgeAction {
    /// Slides between nothing and full, so sensitivity and the steps apply to it.
    var isLevel: Bool { self != .none && self != .tracks }
}

private extension TrackpadEdge {
    var alignment: Alignment {
        switch self {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }

    var side: Edge.Set {
        switch self {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }
}

private extension TrackpadCorner {
    var alignment: Alignment {
        switch self {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        }
    }

    /// Rounded with the trackpad on the outside, like a strip on the inside.
    func shape(outer: CGFloat, inner: CGFloat) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: self == .topLeft ? outer : inner, bottomLeadingRadius: self == .bottomLeft ? outer : inner,
            bottomTrailingRadius: self == .bottomRight ? outer : inner, topTrailingRadius: self == .topRight ? outer : inner,
            style: .continuous)
    }
}
