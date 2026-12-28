import SwiftUI
import CoreMotion
import UIKit

struct RetroPalette {
    let background: Color
    let backgroundDeep: Color
    let card: Color
    let cardElevated: Color
    let deck: Color
    let key: Color
    let miniPlayer: Color
    let tunerWell: Color
    let jCardPaper: Color
    let jCardInk: Color
    let ink: Color
    let inkMuted: Color
    let line: Color
    let lineSoft: Color
    let marigold: Color
    let marigoldSoft: Color
    let coral: Color
    let crimson: Color
    let green: Color
    let greenSoft: Color
    let playKey: Color
    let accentInk: Color
    let ledActive: Color
    let ledInactive: Color
    let stripe1: Color
    let stripe2: Color
    let stripe3: Color
    let stripe4: Color
    let wheelBorder: Color
    let ipodScreen: Color
    let ipodPreview: Color

    static let dark = RetroPalette(
        background: Color(hex: 0x211729),
        backgroundDeep: Color(hex: 0x150F1A),
        card: Color(hex: 0x40304B),
        cardElevated: Color(hex: 0x4B3859),
        deck: Color(hex: 0x392945),
        key: Color(hex: 0x503D5E),
        miniPlayer: Color(hex: 0x3B2949),
        tunerWell: Color(hex: 0x4B3859),
        jCardPaper: Color(hex: 0xF3E6CD),
        jCardInk: Color(hex: 0x2D2037),
        ink: Color(hex: 0xFFF0D5),
        inkMuted: Color(hex: 0xBCAFA3),
        line: Color(hex: 0x7E6192),
        lineSoft: Color(hex: 0x554065),
        marigold: Color(hex: 0xAB7536),
        marigoldSoft: Color(hex: 0xC9A070),
        coral: Color(hex: 0xB85C43),
        crimson: Color(hex: 0x9E4432),
        green: Color(hex: 0x7E8F6B),
        greenSoft: Color(hex: 0x7E8F6B).opacity(0.18),
        playKey: Color(hex: 0xAB7536),
        accentInk: Color(hex: 0x201519),
        ledActive: Color(hex: 0xE3BF7A),
        ledInactive: Color(hex: 0x554065),
        stripe1: Color(hex: 0xAB7536),
        stripe2: Color(hex: 0xAB7536),
        stripe3: Color(hex: 0xAB7536),
        stripe4: Color(hex: 0xAB7536),
        wheelBorder: Color(hex: 0x503D5E),
        ipodScreen: Color(hex: 0x40304B),
        ipodPreview: Color(hex: 0x150F1A)
    )

    static let cream = RetroPalette(
        background: Color(hex: 0xF3EADB),
        backgroundDeep: Color(hex: 0xE8DCC8),
        card: Color(hex: 0xFAF5EA),
        cardElevated: Color(hex: 0xFFFDF8),
        deck: Color(hex: 0xE2D6C0),
        key: Color(hex: 0xF7F1E4),
        miniPlayer: Color(hex: 0x2E2334),
        tunerWell: Color(hex: 0xE2D6C0),
        jCardPaper: Color(hex: 0xF8F2E4),
        jCardInk: Color(hex: 0x2D2037),
        ink: Color(hex: 0x2A1F2B),
        inkMuted: Color(hex: 0x6B5B58),
        line: Color(hex: 0xCDBFA8),
        lineSoft: Color(hex: 0xDDD1BD),
        marigold: Color(hex: 0xAB7536),
        marigoldSoft: Color(hex: 0x8F6844),
        coral: Color(hex: 0xA8492F),
        crimson: Color(hex: 0x8E3426),
        green: Color(hex: 0x5E6F4E),
        greenSoft: Color(hex: 0x5E6F4E).opacity(0.18),
        playKey: Color(hex: 0xAB7536),
        accentInk: Color(hex: 0xFFF0D5),
        ledActive: Color(hex: 0xE3BF7A),
        ledInactive: Color(hex: 0xB8AE9E),
        stripe1: Color(hex: 0xAB7536),
        stripe2: Color(hex: 0xAB7536),
        stripe3: Color(hex: 0xAB7536),
        stripe4: Color(hex: 0xAB7536),
        wheelBorder: Color(hex: 0xF7F1E4),
        ipodScreen: Color(hex: 0xFAF5EA),
        ipodPreview: Color(hex: 0xE8DCC8)
    )
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

/// Single crisp warm-ochre hairline.
struct RetroStripeBar: View {
    let palette: RetroPalette

    var body: some View {
        palette.marigold.frame(height: 1.5)
    }
}

// MARK: - Subtle CoreMotion Tilt Sheen for Brushed Metal Chassis

@MainActor
final class ChassisLightObserver: ObservableObject {
    @Published var shiftX: CGFloat = 0
    @Published var shiftY: CGFloat = 0

    private let manager = CMMotionManager()
    private var isRunning = false

    func start() {
        guard !isRunning, manager.isDeviceMotionAvailable else { return }
        isRunning = true
        manager.deviceMotionUpdateInterval = 1.0 / 24.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            let clampedRoll = max(-0.6, min(0.6, motion.attitude.roll))
            let clampedPitch = max(-0.6, min(0.6, motion.attitude.pitch - 0.5))
            Task { @MainActor [weak self] in
                self?.shiftX = CGFloat(clampedRoll) * 20
                self?.shiftY = CGFloat(clampedPitch) * 16
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        manager.stopDeviceMotionUpdates()
        isRunning = false
    }
}

/// Seamless horizontal brushed-metal chassis with subtle static fine grain and optional subconscious tilt light.
struct BrushedChassisBackground: View {
    let palette: RetroPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var motion = ChassisLightObserver()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.background, palette.backgroundDeep],
                startPoint: .top,
                endPoint: .bottom
            )

            // Seamless static horizontal brushed-metal grain
            Canvas { context, size in
                let step: CGFloat = 2.0
                var y: CGFloat = 0
                var idx = 0
                while y < size.height {
                    let isLight = (idx % 3 == 0)
                    let color: Color = isLight ? palette.ink.opacity(0.06) : Color.black.opacity(0.035)
                    context.fill(
                        Path(CGRect(x: 0, y: y, width: size.width, height: 0.75)),
                        with: .color(color)
                    )
                    y += step
                    idx += 1
                }
            }
            .allowsHitTesting(false)

            // Warm ochre directional sheen.
            RadialGradient(
                colors: [
                    palette.marigold.opacity(0.055),
                    palette.marigold.opacity(0.015),
                    Color.clear
                ],
                center: .top,
                startRadius: 20,
                endRadius: 340
            )
            .offset(
                x: reduceMotion ? 0 : motion.shiftX,
                y: reduceMotion ? 0 : motion.shiftY
            )
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .onAppear {
            if !reduceMotion && scenePhase == .active {
                motion.start()
            }
        }
        .onDisappear {
            motion.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && !reduceMotion {
                motion.start()
            } else {
                motion.stop()
            }
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced {
                motion.stop()
            } else if scenePhase == .active {
                motion.start()
            }
        }
    }
}

// MARK: - Vintage Indicator Lamp (Single Restrained Illuminated Detail)

struct VintageIndicatorLamp: View {
    let isLit: Bool
    let palette: RetroPalette
    var size: CGFloat = 5

    var body: some View {
        Circle()
            .fill(isLit ? palette.ledActive : palette.ledInactive)
            .frame(width: size, height: size)
            .overlay(
                Circle()
                    .strokeBorder(Color.black.opacity(0.45), lineWidth: 0.75)
            )
            .shadow(color: isLit ? palette.ledActive.opacity(0.55) : .clear, radius: 4)
            .animation(.easeInOut(duration: 0.2), value: isLit)
    }
}

// MARK: - Flat, Subdued Molded Cassette-Deck Keycap Button Style

struct MoldedKeycapButtonStyle: ButtonStyle {
    let fill: Color
    let border: Color
    var cornerRadius: CGFloat = 8
    var width: CGFloat? = nil
    var height: CGFloat? = nil
    var hapticStyle: UIImpactFeedbackGenerator.FeedbackStyle = .light

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .frame(width: width, height: height)
            .background(
                ZStack {
                    // Crisp 3pt molded bottom lip that collapses when pressed
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                        .offset(y: pressed ? 0 : 3)

                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(fill)
                        .overlay(
                            // Fine 8% top specular hairline (no radial gloss or spherical sheen)
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(pressed ? 0.04 : 0.11),
                                            border.opacity(0.45),
                                            Color.black.opacity(0.22)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 1
                                )
                        )
                }
            )
            .offset(y: pressed ? 1.5 : 0)
            .shadow(color: Color.black.opacity(pressed ? 0.10 : 0.34), radius: pressed ? 1 : 4)
            .animation(.easeOut(duration: 0.12), value: pressed)
            .onChange(of: pressed) { _, isDown in
                if isDown {
                    let generator = UIImpactFeedbackGenerator(style: hapticStyle)
                    generator.impactOccurred()
                }
            }
    }
}

// MARK: - Warm Waveform Bars Scrubber

struct MechanicalTapeScrubber: View {
    let currentTime: Double
    let duration: Double
    let palette: RetroPalette
    var seed: String = ""
    var podcastPrecision = false
    let onSeek: (Double) -> Void

    @State private var isScrubbing = false
    @State private var dragTime: Double = 0
    @State private var anchorTime: Double = 0
    @State private var anchorX: CGFloat = 0
    @State private var activeTier: ScrubTier = .hiSpeed

    private enum ScrubTier: Equatable {
        case hiSpeed, halfSpeed, quarterSpeed, fine

        var multiplier: CGFloat {
            switch self {
            case .hiSpeed: return 1.0
            case .halfSpeed: return 0.5
            case .quarterSpeed: return 0.25
            case .fine: return 0.05
            }
        }

        var label: String {
            switch self {
            case .hiSpeed: return "Hi-Speed Scrubbing"
            case .halfSpeed: return "Half-Speed Scrubbing"
            case .quarterSpeed: return "Quarter-Speed Scrubbing"
            case .fine: return "Fine Scrubbing"
            }
        }

        static func from(verticalDistance: CGFloat) -> ScrubTier {
            if verticalDistance >= 130 { return .fine }
            if verticalDistance >= 80 { return .quarterSpeed }
            if verticalDistance >= 36 { return .halfSpeed }
            return .hiSpeed
        }
    }

    private let barCount = 42

    private var safeDuration: Double { duration.isFinite ? max(1, duration) : 1 }
    private var displayedTime: Double { isScrubbing ? dragTime : currentTime }
    private var progress: Double {
        guard displayedTime.isFinite else { return 0 }
        return min(1, max(0, displayedTime / safeDuration))
    }
    private var activeIdx: Int { min(barCount - 1, max(0, Int(floor(progress * Double(barCount))))) }
    private var seedHash: UInt64 {
        seed.unicodeScalars.reduce(UInt64(1469598103934665603)) { hash, scalar in
            (hash ^ UInt64(scalar.value)) &* 1099511628211
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let barWidth = max(1, (width - CGFloat(barCount - 1) * 2) / CGFloat(barCount))

                HStack(alignment: .center, spacing: 2) {
                    ForEach(0..<barCount, id: \.self) { index in
                        let isPlayhead = index == activeIdx
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(barColor(at: index))
                            .frame(width: barWidth, height: barHeight(at: index, emphasized: isPlayhead && isScrubbing))
                            .shadow(
                                color: isPlayhead ? palette.ledActive.opacity(0.6) : .clear,
                                radius: isPlayhead ? (isScrubbing ? 6 : 3) : 0
                            )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .overlay(alignment: .top) {
                    if isScrubbing {
                        VStack(spacing: 2) {
                            Text(activeTier.label)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(palette.ledActive)
                            Text("Slide finger up for finer scrubbing")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.card.opacity(0.95), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
                        .fixedSize()
                        .offset(y: -48)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isScrubbing {
                                let initialProgress = progress
                                isScrubbing = true
                                activeTier = .hiSpeed
                                anchorX = value.startLocation.x
                                let directFrac = min(1, max(0, value.startLocation.x / width))
                                // Grabbing the illuminated bar on a long episode must not skip minutes.
                                let nearHead = abs(value.startLocation.x - CGFloat(initialProgress) * width) <= 12
                                anchorTime = podcastPrecision && nearHead ? currentTime : Double(directFrac) * safeDuration
                                dragTime = anchorTime
                                UISelectionFeedbackGenerator().selectionChanged()
                            } else {
                                let verticalDist = abs(value.location.y - 19)
                                let newTier = ScrubTier.from(verticalDistance: verticalDist)
                                if newTier != activeTier {
                                    // Re-anchor so changing precision tier never makes the playhead jump
                                    anchorX = value.location.x
                                    anchorTime = dragTime
                                    activeTier = newTier
                                    UISelectionFeedbackGenerator().selectionChanged()
                                }
                                let gain = podcastPrecision && activeTier == .fine
                                    ? min(activeTier.multiplier, CGFloat(60 / safeDuration)) : activeTier.multiplier
                                let deltaFrac = ((value.location.x - anchorX) / width) * gain
                                dragTime = min(safeDuration, max(0, anchorTime + Double(deltaFrac) * safeDuration))
                            }
                        }
                        .onEnded { _ in
                            let target = dragTime
                            isScrubbing = false
                            activeTier = .hiSpeed
                            onSeek(target)
                        }
                )
            }
            .frame(height: 38)
            .zIndex(isScrubbing ? 20 : 0)

            HStack {
                Text(formatTime(displayedTime))
                    .foregroundStyle(isScrubbing ? palette.ledActive : palette.inkMuted)
                Spacer()
                Text("-\(formatTime(max(0, safeDuration - displayedTime)))")
                    .foregroundStyle(palette.inkMuted)
            }
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .animation(.easeOut(duration: 0.12), value: isScrubbing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(formatTime(displayedTime)) of \(formatTime(safeDuration))")
        .accessibilityAdjustableAction { direction in
            let step: Double = 10
            switch direction {
            case .increment: onSeek(min(safeDuration, currentTime + step))
            case .decrement: onSeek(max(0, currentTime - step))
            @unknown default: break
            }
        }
    }

    private func formatTime(_ secs: Double) -> String {
        guard secs.isFinite && secs >= 0 else { return "0:00" }
        let total = Int(secs)
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let rem = total % 60
        if safeDuration >= 3600 {
            return String(format: "%d:%02d:%02d", hours, mins, rem)
        }
        return String(format: "%d:%02d", total / 60, rem)
    }

    private func barHeight(at index: Int, emphasized: Bool) -> CGFloat {
        let phase = Double(index) * 0.47 + Double(seedHash % 997) * 0.001
        let envelope = 0.56 + 0.28 * sin(Double(index) * 0.19 + Double(seedHash % 173) * 0.01)
        let noise = Double((seedHash &+ UInt64(index) &* 2_654_435_761) % 1_000) / 999
        let wave = (sin(phase) + 1) / 2
        let normalized = 0.22 + 0.78 * min(1, max(0, envelope * (0.68 * wave + 0.32 * noise)))
        return min(32, CGFloat(normalized) * 32 * (emphasized ? 1.12 : 1))
    }

    private func barColor(at index: Int) -> Color {
        if index == activeIdx { return palette.ledActive }
        return index < activeIdx ? palette.marigold : palette.lineSoft
    }
}

// MARK: - Printed Cassette J-Card Frame

struct CassetteJCardView<OverlayContent: View>: View {
    let song: Song
    let palette: RetroPalette
    let showOverlay: Bool
    @ViewBuilder let overlayContent: () -> OverlayContent

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // Album artwork inset on aged ivory paper mat
                CoverArtView(coverArtId: song.coverArt, size: 248, cornerRadius: 8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(palette.jCardInk.opacity(0.12), lineWidth: 0.75)
                    )
                    .padding(.top, 8)
                    .padding(.horizontal, 8)

                // Subtle folded-paper crease line
                Rectangle()
                    .fill(palette.jCardInk.opacity(0.12))
                    .frame(height: 0.75)
                    .padding(.top, 8)
                    .padding(.horizontal, 8)

                // Printed monospaced J-Card footer with real song metadata
                HStack(spacing: 8) {
                    Text(sideLabel)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(palette.jCardInk.opacity(0.75))

                    Spacer()

                    if let year = song.year, year > 0 {
                        Text(String(year))
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.jCardInk.opacity(0.6))
                    }

                    Text("STEREO")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(palette.jCardInk.opacity(0.75))

                    palette.marigold
                        .frame(width: 24, height: 3)
                        .clipShape(RoundedRectangle(cornerRadius: 1.5, style: .continuous))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
            .background(
                ZStack {
                    palette.jCardPaper
                    // Fine static paper grain
                    Canvas { context, size in
                        var x: CGFloat = 4
                        while x < size.width {
                            var y: CGFloat = 4
                            while y < size.height {
                                let seed = Int(x * 13 + y * 29) % 7
                                if seed == 0 {
                                    context.fill(
                                        Path(CGRect(x: x, y: y, width: 1, height: 1)),
                                        with: .color(palette.jCardInk.opacity(0.045))
                                    )
                                }
                                y += 7
                            }
                            x += 7
                        }
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.line.opacity(0.55), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.32), radius: 8, y: 4)
            .blur(radius: showOverlay ? 10 : 0)
            .scaleEffect(showOverlay ? 0.98 : 1.0)
            .animation(.easeInOut(duration: 0.22), value: showOverlay)

            if showOverlay {
                overlayContent()
                    .frame(width: 264, height: 288)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .frame(width: 264)
    }

    private var sideLabel: String {
        if let track = song.track, track > 0 {
            return String(format: "SIDE A · TRK %02d", track)
        }
        return "SIDE A"
    }
}

struct LiquidGlassPill: ViewModifier {
    let palette: RetroPalette
    let isDark: Bool
    var cornerRadius: CGFloat = 8

    func body(content: Content) -> some View {
        let radius = min(max(cornerRadius, 0), 8)
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(palette.card.opacity(isDark ? 0.94 : 0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(palette.line.opacity(0.75), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(isDark ? 0.24 : 0.10), radius: 8, x: 0, y: 4)
    }
}

extension View {
    func liquidGlass(palette: RetroPalette, isDark: Bool, cornerRadius: CGFloat = 8) -> some View {
        modifier(LiquidGlassPill(palette: palette, isDark: isDark, cornerRadius: cornerRadius))
    }
}
