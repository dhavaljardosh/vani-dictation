import SwiftUI

/// Animated bars whose amplitude is gated by live audio level.
///
/// - Inactive (HUD hidden / processing): bars sit at minimum height, dimmed.
/// - Active but silent: bars show a tiny "breathing" idle motion so the user
///   can tell the app is listening.
/// - Active with voice: amplitude scales up with the mic level; each bar has
///   its own phase for an organic feel.
struct WaveformBars: View {
    let level: Float
    let active: Bool

    private let barCount = 5
    private let minHeight: CGFloat = 3
    private let maxAdditional: CGFloat = 16

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<barCount, id: \.self) { i in
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 2.5, height: height(for: i, at: t))
                }
            }
            .opacity(active ? 1.0 : 0.35)
        }
    }

    private func height(for index: Int, at time: TimeInterval) -> CGFloat {
        guard active else { return minHeight }

        let phase = Double(index) * 0.85
        let speed = 7.0 + Double(index) * 0.6
        let wave = (sin(time * speed + phase) + 1) / 2   // 0…1

        // Even at zero volume, keep a small idle pulse so the user knows
        // the app is actively listening.
        let idleFloor: Float = 0.12
        let effective = max(idleFloor, level)
        let amplitude = CGFloat(min(1, effective)) * wave
        return minHeight + amplitude * maxAdditional
    }
}
