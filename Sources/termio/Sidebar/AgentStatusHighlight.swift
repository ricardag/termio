import SwiftUI

/// Makes an agent's state readable at a glance: a color per state, on the sidebar row,
/// the pane header and the pane's edge.
extension SessionStatus {
    var highlightColor: Color? {
        switch self {
        case .idle: nil
        case .working: .blue
        case .needsAttention: .orange
        case .done: .green
        }
    }
}

/// The tint behind a sidebar row. Waiting is the only state that also takes an outline,
/// so it stands apart from the two that ask nothing of the user.
struct AgentStatusRowTint: View {
    let status: SessionStatus

    var body: some View {
        if let color = status.highlightColor {
            Capsule(style: .continuous)
                .fill(color.opacity(status == .needsAttention ? 0.38 : 0.22))
                .overlay {
                    if status == .needsAttention {
                        Capsule(style: .continuous).strokeBorder(color, lineWidth: 1.5)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
        }
    }
}

/// The state spelled out in a pane's header.
struct AgentStatusPill: View {
    let status: SessionStatus

    var body: some View {
        if let color = status.highlightColor {
            Text(label)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(status == .needsAttention ? Color.black : Color.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(color, in: Capsule(style: .continuous))
                .fixedSize()
        }
    }

    private var label: String {
        switch status {
        case .idle: ""
        case .working: localized("Working")
        case .needsAttention: localized("Waiting for you")
        case .done: localized("Done")
        }
    }
}

/// The sidebar's "working" mark: a thick ring with an arc running around it.
///
/// Drawn in a `Canvas` on a periodic timeline for the reason `WorkingIndicator` gives:
/// an animation clock makes the hosting view lay the whole sidebar out on every tick.
struct AgentSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let period = 0.9
    private let lineWidth: CGFloat = 3

    var body: some View {
        if reduceMotion {
            ring(turn: 0)
        } else {
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { context in
                ring(turn: context.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: period) / period)
            }
        }
    }

    private func ring(turn: Double) -> some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            context.stroke(Path(ellipseIn: bounds), with: .color(.blue.opacity(0.35)), lineWidth: lineWidth)
            var arc = Path()
            arc.addArc(
                center: CGPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2,
                startAngle: .degrees(turn * 360), endAngle: .degrees(turn * 360 + 110), clockwise: false)
            context.stroke(arc, with: .color(.primary), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        }
        .frame(width: 16, height: 16)
    }
}

/// The "waiting for you" mark: an orange "!" that swells while a halo spreads from it.
/// A `Canvas` on a periodic timeline, like `AgentSpinner`.
struct PulsingAttentionMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let period = 1.2

    var body: some View {
        if reduceMotion {
            mark(turn: 0)
        } else {
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { context in
                mark(turn: context.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: period) / period)
            }
        }
    }

    private func mark(turn: Double) -> some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func circle(radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                       width: radius * 2, height: radius * 2))
            }
            context.fill(circle(radius: 7 + 4 * turn), with: .color(.orange.opacity(0.6 * (1 - turn))))
            context.fill(circle(radius: 7 + 1.2 * sin(turn * 2 * .pi)), with: .color(.orange))
            context.draw(
                Text(verbatim: "!").font(.system(size: 11, weight: .heavy)).foregroundStyle(.black),
                at: center)
        }
        .frame(width: 22, height: 22)
    }
}
