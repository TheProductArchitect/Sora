// Wilma's orb, after LocalMind's: a breathing core and halo, with two counter-rotating arcs while thinking.
import SwiftUI

enum OrbState { case idle, listening, thinking, error }

struct Orb: View {
    let state: OrbState
    var size: CGFloat = 32
    var level: CGFloat = 0          // microphone loudness, 0...1
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let active = state == .thinking || state == .listening
            let period = active ? 1.6 : 6.0
            let breathe = reduceMotion ? 0 : (sin(t * 2 * .pi / period) + 1) / 2
            let voice = state == .listening ? level : 0
            let color = state == .error ? Color.red : tint
            let core = size * ((active ? 0.42 : 0.32) + voice * 0.3)
            ZStack {
                Circle().fill(RadialGradient(colors: [color.opacity(active ? 0.42 : 0.14), color.opacity(active ? 0.14 : 0.04), .clear],
                                             center: .center, startRadius: 0, endRadius: size / 2))
                    .scaleEffect(1 + (active ? 0.08 : 0.03) * breathe + voice * 0.35)
                Circle().fill(RadialGradient(colors: [color, color.opacity(active ? 0.85 : 0.5), color.opacity(0.15)],
                                             center: .center, startRadius: 0, endRadius: core / 2))
                    .frame(width: core, height: core)
                    .shadow(color: color.opacity(active ? 0.7 : 0.2), radius: active ? size * 0.16 : 2)
                    .scaleEffect(1 + (active ? 0.08 : 0.03) * breathe)
                if state == .thinking {
                    Circle().trim(from: 0, to: 0.45).stroke(color.opacity(0.85), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                        .frame(width: size * 0.78, height: size * 0.78).rotationEffect(.degrees(reduceMotion ? 0 : t / 1.8 * 360))
                    Circle().trim(from: 0, to: 0.35).stroke(color.opacity(0.6), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                        .frame(width: size * 0.62, height: size * 0.62).rotationEffect(.degrees(reduceMotion ? 180 : 180 - t / 2.4 * 360))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
