import SwiftUI
import AppKit

enum HUDPhase {
    case recording
    case processing
}

final class HUDState: ObservableObject {
    @Published var phase: HUDPhase = .recording
    @Published var appIcon: NSImage?
}

/// Compact pill showing:
///   [active app icon]  [live waveform | spinner]
///
/// The icon tells the user where the transcription will be inserted.
/// The waveform moves with their voice so they can see that audio is being
/// captured — even with a stub transcriber, if the bars dance when they
/// speak, the mic path is working.
struct HUDView: View {
    @ObservedObject var state: HUDState
    @ObservedObject var recorder: AudioRecorder

    private let iconSize: CGFloat = 26

    var body: some View {
        HStack(spacing: 10) {
            iconView
                .frame(width: iconSize, height: iconSize)

            ZStack {
                WaveformBars(level: recorder.level, active: state.phase == .recording)
                    .frame(height: 20)
                    .opacity(state.phase == .processing ? 0 : 1)

                if state.phase == .processing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                        .colorScheme(.dark)
                }
            }
            .frame(width: 52)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(height: 38)
        // Translucent black: blur behind + dark tint on top.
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                Color.black.opacity(0.55)
            }
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
        )
        .clipShape(Capsule(style: .continuous))
        .animation(.easeInOut(duration: 0.18), value: state.phase)
    }

    @ViewBuilder
    private var iconView: some View {
        if let icon = state.appIcon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "mic.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.white.opacity(0.9))
                .padding(4)
                .background(Circle().fill(Color.black.opacity(0.45)))
        }
    }
}

// MARK: - NSVisualEffectView bridge

struct VisualEffectBlur: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = .active
        v.isEmphasized = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
