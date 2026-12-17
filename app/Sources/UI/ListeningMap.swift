import SwiftUI

/// The listener seen from above, front at the top: the head turns as head tracking follows it, and each
/// speaker lights with what its channel plays. Ear-level speakers sit on the outer ring, height speakers on
/// the inner one, and the subwoofer swells around the head.
struct ListeningMap: View {
    @ObservedObject var model: Model
    @ObservedObject var live: LiveState

    /// Below this meter fraction a speaker counts as silent.
    private static let audible = 0.05

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        .frame(height: 150)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: description))
    }

    /// Meter fraction of each speaker, in `SurroundChannel.allCases` order; all zero while the app is off.
    private var fractions: [Double] {
        let levels = live.speakerLevels
        return SurroundChannel.allCases.indices.map { index in
            guard model.enabled, index < levels.count else { return 0 }
            return LevelBar.fraction(levels[index].level)
        }
    }

    private var description: String {
        let playing = zip(SurroundChannel.allCases, fractions).filter { $0.1 >= Self.audible }.map(\.0.title)
        return playing.isEmpty
            ? String(localized: "map.silent")
            : String(localized: "map.playing \(ListFormatter.localizedString(byJoining: playing))")
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer = min(size.width, size.height) / 2 - 10
        let inner = outer * 0.55
        let accent = model.enabled ? Color.accentColor : Color.secondary
        let rings = GraphicsContext.Shading.style(.quaternary)
        context.stroke(Self.circle(center, outer), with: rings, lineWidth: 1)
        context.stroke(Self.circle(center, inner), with: rings, style: StrokeStyle(lineWidth: 1, dash: [2, 4]))

        let fractions = fractions
        for (index, channel) in SurroundChannel.allCases.enumerated() where channel != .subwoofer {
            let radius = channel.isHeight ? inner : outer
            let angle = channel.azimuth * .pi / 180
            let point = CGPoint(x: center.x + sin(angle) * radius, y: center.y - cos(angle) * radius)
            drawSpeaker(in: &context, at: point, fraction: fractions[index], small: channel.isHeight,
                        muted: model.mutedSpeakers.contains(index), accent: accent)
        }

        let bass = fractions[SurroundChannel.allCases.firstIndex(of: .subwoofer)!]
        if bass >= Self.audible {
            context.stroke(Self.circle(center, 16 + bass * 10), with: .color(accent.opacity(bass * 0.6)), lineWidth: 2)
        }
        drawHead(in: &context, at: center, accent: accent)
    }

    private func drawSpeaker(in context: inout GraphicsContext, at point: CGPoint, fraction: Double, small: Bool,
                             muted: Bool, accent: Color) {
        let base: CGFloat = small ? 3 : 4
        if muted || fraction < Self.audible {
            context.stroke(Self.circle(point, base), with: .style(.tertiary), lineWidth: 1)
            if muted {
                var slash = Path()
                slash.move(to: CGPoint(x: point.x - base - 2, y: point.y + base + 2))
                slash.addLine(to: CGPoint(x: point.x + base + 2, y: point.y - base - 2))
                context.stroke(slash, with: .style(.secondary), lineWidth: 1)
            }
            return
        }
        let radius = base + fraction * (small ? 3 : 5)
        // The halo shows loudness at a glance where the dot's size alone differs by a few points.
        context.drawLayer { halo in
            halo.addFilter(.blur(radius: 4))
            halo.fill(Self.circle(point, radius + 3), with: .color(accent.opacity(fraction * 0.5)))
        }
        context.fill(Self.circle(point, radius), with: .color(accent.opacity(0.35 + fraction * 0.65)))
        if small {
            // A ring marks height speakers apart from ear-level ones, as the view is flat.
            context.stroke(Self.circle(point, radius + 2), with: .color(accent.opacity(0.6)), lineWidth: 1)
        }
    }

    /// A head with a nose that points where the listener faces.
    private func drawHead(in context: inout GraphicsContext, at center: CGPoint, accent: Color) {
        let turn = model.enabled && model.tracking ? live.yaw * model.turnGain : 0
        var head = context
        head.translateBy(x: center.x, y: center.y)
        head.rotate(by: .degrees(turn))
        let skull: CGFloat = 11
        var nose = Path()
        nose.move(to: CGPoint(x: -4, y: -skull + 1))
        nose.addLine(to: CGPoint(x: 0, y: -skull - 5))
        nose.addLine(to: CGPoint(x: 4, y: -skull + 1))
        nose.closeSubpath()
        for side: CGFloat in [-1, 1] {
            head.fill(Path(ellipseIn: CGRect(x: side * skull - 2.5, y: -4, width: 5, height: 8)), with: .style(.secondary))
        }
        head.fill(nose, with: .style(.secondary))
        head.fill(Self.circle(.zero, skull), with: .style(.secondary))
        head.stroke(Self.circle(.zero, skull), with: .color(accent.opacity(0.8)), lineWidth: 1.5)
    }

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}
