import SwiftUI
import UIKit

// MARK: - Appearance Preference

enum AppAppearance: String, CaseIterable, Identifiable {
    case system = "跟随系统"
    case light = "浅色 · 白绿"
    case dark = "深色 · 黑绿"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - Minimalist WeChat × Fomo Design Tokens (White+Green / Black+Green)

enum WQTheme {
    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    /// Signature WeChat / Fomo Green — the ONLY primary brand color.
    static let accent = dynamic(
        light: UIColor(red: 0.027, green: 0.757, blue: 0.376, alpha: 1),   // #07C160
        dark: UIColor(red: 0.098, green: 0.831, blue: 0.431, alpha: 1)     // #19D46E
    )

    static let accentBlue = accent
    static let emerald = accent
    static let teal = dynamic(
        light: UIColor(red: 0.055, green: 0.580, blue: 0.430, alpha: 1),
        dark: UIColor(red: 0.160, green: 0.760, blue: 0.580, alpha: 1)
    )
    static let violet = teal

    /// Semantic accents — used with extreme restraint.
    static let amber = dynamic(
        light: UIColor(red: 0.855, green: 0.553, blue: 0.043, alpha: 1),
        dark: UIColor(red: 0.960, green: 0.686, blue: 0.180, alpha: 1)
    )
    static let coral = dynamic(
        light: UIColor(red: 0.867, green: 0.235, blue: 0.235, alpha: 1),
        dark: UIColor(red: 0.953, green: 0.345, blue: 0.345, alpha: 1)
    )
    static let pink = coral

    /// Pure crisp surfaces: WeChat light gray (#F6F7F7) / True OLED black (#000000)
    static var pageBackground: Color {
        dynamic(
            light: UIColor(red: 0.961, green: 0.965, blue: 0.965, alpha: 1), // #F5F6F6
            dark: UIColor(red: 0.000, green: 0.000, blue: 0.000, alpha: 1)   // #000000
        )
    }

    /// Primary elevated container: Pure white (#FFFFFF) / Sleek carbon (#131514)
    static var cardBackground: Color {
        dynamic(
            light: UIColor.white,
            dark: UIColor(red: 0.078, green: 0.086, blue: 0.082, alpha: 1)   // #141615
        )
    }

    /// Quiet nested surface for inputs, pills, quote strips
    static var surfaceMuted: Color {
        dynamic(
            light: UIColor(red: 0.933, green: 0.941, blue: 0.937, alpha: 1), // #EEF0EF
            dark: UIColor(red: 0.125, green: 0.137, blue: 0.131, alpha: 1)   // #202321
        )
    }

    /// Crisp 0.5pt hairline border / separator
    static var hairline: Color {
        dynamic(
            light: UIColor.black.withAlphaComponent(0.065),
            dark: UIColor.white.withAlphaComponent(0.09)
        )
    }

    /// Secondary & tertiary text tones
    static var textSecondary: Color {
        dynamic(
            light: UIColor(red: 0.455, green: 0.482, blue: 0.467, alpha: 1),
            dark: UIColor(red: 0.545, green: 0.576, blue: 0.561, alpha: 1)
        )
    }

    /// High-contrast foreground on green primary buttons
    static var onAccent: Color {
        dynamic(
            light: UIColor.white,
            dark: UIColor(red: 0.015, green: 0.085, blue: 0.045, alpha: 1)
        )
    }

    static func categoryColor(_ cat: ChatCategory) -> Color {
        switch cat {
        case .work, .group: return accent
        case .direct, .openIM: return teal
        case .official: return amber
        case .unrecognized: return textSecondary
        }
    }
}

// MARK: - Pure Minimal Canvas (No Muddy Gradients)

struct RexBackdrop: View {
    var body: some View {
        WQTheme.pageBackground
            .ignoresSafeArea()
    }
}

// MARK: - Clean Flat Surface Container (No Heavy Drop Shadows)

struct RexCardModifier: ViewModifier {
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background(shape.fill(WQTheme.cardBackground))
            .overlay(shape.strokeBorder(WQTheme.hairline, lineWidth: 0.6))
    }
}

extension View {
    func rexCard(padding: CGFloat = 16, cornerRadius: CGFloat = 16) -> some View {
        modifier(RexCardModifier(padding: padding, cornerRadius: cornerRadius))
    }
}

// MARK: - Subtle Hairline Divider

struct HairlineDivider: View {
    var leadingInset: CGFloat = 0

    var body: some View {
        Rectangle()
            .fill(WQTheme.hairline)
            .frame(height: 0.5)
            .padding(.leading, leadingInset)
    }
}

// MARK: - Topic Heat Bar (Clean Minimal Linear Meter)

struct HeatProgressBar: View {
    let title: String
    let percent: Int
    let countText: String?
    var color: Color = WQTheme.accent

    var body: some View {
        let clamped = max(4, min(100, percent))
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if let countText, !countText.isEmpty {
                    Text(countText)
                        .font(.caption2)
                        .foregroundStyle(WQTheme.textSecondary)
                }
                Text("\(percent)%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(color)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(WQTheme.surfaceMuted)
                    Capsule()
                        .fill(color)
                        .frame(width: max(8, geo.size.width * CGFloat(clamped) / 100.0))
                }
            }
            .frame(height: 5)
        }
    }
}

// MARK: - Wrapping Flow Layout (Word Cloud & Tags)

struct WrapFlowLayout: Layout {
    var spacing: CGFloat = 7
    var lineSpacing: CGFloat = 7

    private struct LayoutResult {
        var size: CGSize
        var frames: [CGRect]
    }

    private func compute(width: CGFloat, subviews: Subviews) -> LayoutResult {
        let limit = (width.isFinite && width > 0) ? width : CGFloat.greatestFiniteMagnitude
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        var frames: [CGRect] = []
        frames.reserveCapacity(subviews.count)

        for sub in subviews {
            let subSize = sub.sizeThatFits(ProposedViewSize(width: limit == .greatestFiniteMagnitude ? nil : limit, height: nil))
            if x > 0 && x + subSize.width > limit {
                maxRowWidth = max(maxRowWidth, x - spacing)
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: subSize))
            x += subSize.width + spacing
            rowHeight = max(rowHeight, subSize.height)
        }
        if x > 0 {
            maxRowWidth = max(maxRowWidth, x - spacing)
        }
        let finalWidth = (width.isFinite && width > 0) ? width : maxRowWidth
        let finalHeight = subviews.isEmpty ? 0 : (y + rowHeight)
        return LayoutResult(size: CGSize(width: finalWidth, height: finalHeight), frames: frames)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposedW = proposal.width ?? .infinity
        return compute(width: proposedW, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = compute(width: bounds.width, subviews: subviews)
        for (idx, sub) in subviews.enumerated() where idx < result.frames.count {
            let f = result.frames[idx]
            sub.place(
                at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY),
                proposal: ProposedViewSize(f.size)
            )
        }
    }
}

// MARK: - Restrained Micro-Badge & Clean Monogram Avatar

struct RexBadge: View {
    let text: String
    var icon: String? = nil
    var color: Color = WQTheme.accent

    var body: some View {
        HStack(spacing: 3) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(color.opacity(0.11))
        .foregroundStyle(color)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

struct ChatAvatarView: View {
    let name: String
    let category: ChatCategory
    let isGroup: Bool
    var isUnrecognized: Bool = false
    var size: CGFloat = 42

    private var smartGlyph: String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.letters.contains(scalar) && !isBracketOrPunctuation(scalar) {
                return String(scalar).uppercased()
            }
        }
        for scalar in trimmed.unicodeScalars where CharacterSet.decimalDigits.contains(scalar) {
            return String(scalar)
        }
        return trimmed.first.map { String($0) }
    }

    private func isBracketOrPunctuation(_ s: UnicodeScalar) -> Bool {
        let skip: Set<UnicodeScalar> = ["【", "】", "[", "]", "「", "」", "『", "』", "(", ")", "（", "）", "《", "》", "<", ">", "#", "@", "★", "☆", "·", "-", "_"]
        return skip.contains(s) || CharacterSet.punctuationCharacters.contains(s) || CharacterSet.symbols.contains(s)
    }

    var body: some View {
        let tint: Color = isUnrecognized ? WQTheme.textSecondary : (isGroup ? WQTheme.accent : WQTheme.teal)
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(tint.opacity(isUnrecognized ? 0.10 : 0.12))
            .frame(width: size, height: size)
            .overlay {
                if isUnrecognized {
                    Image(systemName: "questionmark")
                        .font(.system(size: size * 0.36, weight: .semibold))
                        .foregroundStyle(tint)
                } else if let g = smartGlyph {
                    Text(g)
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
    }
}

// MARK: - Clean Native Block Markdown Renderer

struct MarkdownBlocksView: View {
    let markdown: String

    private struct Item: Identifiable {
        enum Kind { case h(Int), bullet, quote, p }
        let id: Int
        let kind: Kind
        let text: String
    }

    private var items: [Item] {
        var result: [Item] = []
        let lines = markdown.components(separatedBy: .newlines)
        for (idx, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line == "---" { continue }
            if line.hasPrefix("### ") {
                result.append(Item(id: idx, kind: .h(3), text: String(line.dropFirst(4))))
            } else if line.hasPrefix("## ") {
                result.append(Item(id: idx, kind: .h(2), text: String(line.dropFirst(3))))
            } else if line.hasPrefix("# ") {
                result.append(Item(id: idx, kind: .h(1), text: String(line.dropFirst(2))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                result.append(Item(id: idx, kind: .bullet, text: String(line.dropFirst(2))))
            } else if line.hasPrefix("> ") || line.hasPrefix(">") {
                let q = line.hasPrefix("> ") ? String(line.dropFirst(2)) : String(line.dropFirst(1))
                result.append(Item(id: idx, kind: .quote, text: q.trimmingCharacters(in: .whitespaces)))
            } else {
                result.append(Item(id: idx, kind: .p, text: line))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(items) { item in
                switch item.kind {
                case .h(let level):
                    Text(inlineMarkdown(item.text))
                        .font(level <= 2 ? .headline : .subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.top, level <= 2 ? 6 : 2)

                case .bullet:
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(WQTheme.accent)
                            .frame(width: 4.5, height: 4.5)
                            .padding(.top, 7.5)
                        Text(inlineMarkdown(item.text))
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                case .quote:
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(WQTheme.accent.opacity(0.65))
                            .frame(width: 2.5)
                        Text(inlineMarkdown(item.text))
                            .font(.caption)
                            .foregroundStyle(WQTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(WQTheme.surfaceMuted)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                case .p:
                    Text(inlineMarkdown(item.text))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func inlineMarkdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}
