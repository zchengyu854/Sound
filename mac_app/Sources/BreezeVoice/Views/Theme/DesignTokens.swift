import SwiftUI
import AppKit

// MARK: - Adaptive Palette

enum BreezeColorToken {
    case canvas
    case surface
    case surfaceSubtle
    case accent
    case userBubble
}

enum BreezePalette {
    static let canvas: Color = adaptive(token: .canvas)
    static let surface: Color = adaptive(token: .surface)
    static let surfaceSubtle: Color = adaptive(token: .surfaceSubtle)
    static let hairline: Color = Color.primary.opacity(0.08)
    static let accent: Color = adaptive(token: .accent)
    static let accentSoft: Color = accent.opacity(0.12)
    static let userBubble: Color = adaptive(token: .userBubble)

    static func resolvedHex(for token: BreezeColorToken, appearance: NSAppearance) -> UInt32 {
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        switch token {
        case .canvas: return isDark ? 0x161618 : 0xF6F6F5
        case .surface: return isDark ? 0x202024 : 0xFFFFFF
        case .surfaceSubtle: return isDark ? 0x2A2A30 : 0xEFEFED
        case .accent: return isDark ? 0x6B8BFF : 0x3B5BDB
        case .userBubble: return isDark ? 0x3B5BDB : 0x2F48B8
        }
    }

    private static func adaptive(token: BreezeColorToken) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            nsColor(hex: resolvedHex(for: token, appearance: appearance))
        })
    }

    private static func nsColor(hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}

// MARK: - Persona Avatar

struct PersonaAvatar: View {
    let name: String
    let isCharacter: Bool
    let size: CGFloat

    init(name: String, isCharacter: Bool = true, size: CGFloat = 32) {
        self.name = name
        self.isCharacter = isCharacter
        self.size = size
    }

    private static let gradients: [(Color, Color)] = [
        (Color(red: 0.34, green: 0.47, blue: 0.88), Color(red: 0.25, green: 0.36, blue: 0.76)),
        (Color(red: 0.48, green: 0.42, blue: 0.84), Color(red: 0.36, green: 0.31, blue: 0.72)),
        (Color(red: 0.23, green: 0.58, blue: 0.68), Color(red: 0.17, green: 0.46, blue: 0.57)),
        (Color(red: 0.26, green: 0.60, blue: 0.48), Color(red: 0.19, green: 0.47, blue: 0.38)),
        (Color(red: 0.78, green: 0.46, blue: 0.40), Color(red: 0.65, green: 0.35, blue: 0.31)),
        (Color(red: 0.76, green: 0.55, blue: 0.30), Color(red: 0.63, green: 0.44, blue: 0.22)),
        (Color(red: 0.68, green: 0.42, blue: 0.62), Color(red: 0.54, green: 0.32, blue: 0.50)),
        (Color(red: 0.38, green: 0.52, blue: 0.64), Color(red: 0.28, green: 0.40, blue: 0.52))
    ]

    static var paletteCount: Int { gradients.count }

    static func monogram(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "声" }
        return String(first).uppercased()
    }

    static func paletteIndex(for name: String) -> Int {
        var hash: UInt64 = 14695981039346656037
        for byte in name.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return Int(hash % UInt64(Self.gradients.count))
    }

    private var monogram: String {
        Self.monogram(for: name)
    }

    private var gradientPair: (Color, Color) {
        Self.gradients[Self.paletteIndex(for: name)]
    }

    var body: some View {
        let colors = gradientPair
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(
                    LinearGradient(
                        colors: isCharacter
                            ? [colors.0, colors.1]
                            : [colors.0.opacity(0.76), colors.1.opacity(0.84)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    Text(monogram)
                        .font(.system(size: max(9, size * 0.43), weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.96))
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            isCharacter ? Color.white.opacity(0.18) : Color.primary.opacity(0.16),
                            style: isCharacter
                                ? StrokeStyle(lineWidth: 0.75)
                                : StrokeStyle(lineWidth: 1, dash: [2.5, 2])
                        )
                )
                .frame(width: size, height: size)

            if !isCharacter && size >= 26 {
                let badgeSize = max(11, size * 0.38)
                ZStack {
                    Circle()
                        .fill(BreezePalette.surface)
                    Circle()
                        .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
                    Image(systemName: "waveform")
                        .font(.system(size: badgeSize * 0.54, weight: .semibold))
                        .foregroundStyle(BreezePalette.accent)
                }
                .frame(width: badgeSize, height: badgeSize)
                .offset(x: 1.5, y: 1.5)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Surface Card

struct SurfaceCard<Content: View>: View {
    private let padding: CGFloat
    private let cornerRadius: CGFloat
    private let content: Content

    init(
        padding: CGFloat = 16,
        cornerRadius: CGFloat = 14,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(BreezePalette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(BreezePalette.hairline, lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
    }
}

// MARK: - Keycap Badge

struct KeycapBadge: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(BreezePalette.surfaceSubtle)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 0.5, x: 0, y: 0.75)
    }
}

// MARK: - Pill Badge

struct PillBadge: View {
    let text: String
    let tint: Color

    init(_ text: String, tint: Color = BreezePalette.accent) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.11), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(tint.opacity(0.16), lineWidth: 0.5)
            )
    }
}

// MARK: - Compact Audio Pill

struct CompactAudioPill: View {
    let isPlaying: Bool
    let duration: Double?
    let action: () -> Void

    @ViewState private var isHovered = false
    @ViewState private var wavePulse = false

    private static let idleHeights: [CGFloat] = [5, 10, 7, 11, 6]
    private static let activeHeights: [CGFloat] = [10, 5, 12, 6, 9]

    init(isPlaying: Bool, duration: Double?, action: @escaping () -> Void) {
        self.isPlaying = isPlaying
        self.duration = duration
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isPlaying ? BreezePalette.accent : Color.primary.opacity(0.8))
                    .frame(width: 12, height: 12)

                HStack(spacing: 2) {
                    ForEach(0..<Self.idleHeights.count, id: \.self) { index in
                        Capsule()
                            .fill(isPlaying ? BreezePalette.accent : Color.primary.opacity(0.32))
                            .frame(
                                width: 2,
                                height: barHeight(at: index)
                            )
                            .animation(
                                isPlaying
                                    ? .easeInOut(duration: 0.36 + Double(index) * 0.06).repeatForever(autoreverses: true)
                                    : .easeOut(duration: 0.18),
                                value: wavePulse
                            )
                    }
                }
                .frame(height: 12)

                if let formatted = formattedDuration {
                    Text(formatted)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(isPlaying ? BreezePalette.accent : .secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(
                        isPlaying
                            ? BreezePalette.accentSoft
                            : (isHovered ? BreezePalette.surfaceSubtle : BreezePalette.surfaceSubtle.opacity(0.75))
                    )
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isPlaying ? BreezePalette.accent.opacity(0.28) : BreezePalette.hairline,
                        lineWidth: 0.5
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .onAppear {
            wavePulse = isPlaying
        }
        .onChange(of: isPlaying) { _, playing in
            wavePulse = playing
        }
        .help(isPlaying ? "停止播放语音" : "播放语音")
    }

    private func barHeight(at index: Int) -> CGFloat {
        if isPlaying && wavePulse {
            return Self.activeHeights[index]
        }
        return Self.idleHeights[index]
    }

    static func formatDuration(_ duration: Double?) -> String? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        if duration >= 60 {
            let mins = Int(duration) / 60
            let secs = Int(duration) % 60
            return String(format: "%d:%02d", mins, secs)
        }
        return String(format: "%.1fs", duration)
    }

    private var formattedDuration: String? {
        Self.formatDuration(duration)
    }
}
