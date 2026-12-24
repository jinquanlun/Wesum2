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

// MARK: - Minimalist WeChat × Fomo Design Tokens (White+Green / OLED Black+Green)

enum WQTheme {
    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    /// Signature WeChat / Fomo Green — primary brand color.
    static let accent = dynamic(
        light: UIColor(red: 0.027, green: 0.757, blue: 0.376, alpha: 1),   // #07C160
        dark: UIColor(red: 0.098, green: 0.831, blue: 0.431, alpha: 1)     // #19D46E
    )

    static let accentBlue = accent
    static let emerald = accent
    static let teal = dynamic(
        light: UIColor(red: 0.055, green: 0.580, blue: 0.480, alpha: 1),
        dark: UIColor(red: 0.160, green: 0.760, blue: 0.640, alpha: 1)
    )
    static let indigo = dynamic(
        light: UIColor(red: 0.255, green: 0.424, blue: 0.780, alpha: 1),
        dark: UIColor(red: 0.430, green: 0.600, blue: 0.940, alpha: 1)
    )
    static let terracotta = dynamic(
        light: UIColor(red: 0.780, green: 0.390, blue: 0.270, alpha: 1),
        dark: UIColor(red: 0.910, green: 0.540, blue: 0.420, alpha: 1)
    )
    static let slate = dynamic(
        light: UIColor(red: 0.340, green: 0.460, blue: 0.440, alpha: 1),
        dark: UIColor(red: 0.520, green: 0.650, blue: 0.620, alpha: 1)
    )
    static let violet = teal

    /// Semantic accents — used with restraint.
    static let amber = dynamic(
        light: UIColor(red: 0.855, green: 0.553, blue: 0.043, alpha: 1),
        dark: UIColor(red: 0.960, green: 0.686, blue: 0.180, alpha: 1)
    )
    static let coral = dynamic(
        light: UIColor(red: 0.867, green: 0.235, blue: 0.235, alpha: 1),
        dark: UIColor(red: 0.953, green: 0.345, blue: 0.345, alpha: 1)
    )
    static let pink = coral

    /// L0 Canvas: Crisp WeChat light gray (#F5F6F6) / True OLED black (#000000)
    static var pageBackground: Color {
        dynamic(
            light: UIColor(red: 0.961, green: 0.965, blue: 0.965, alpha: 1),
            dark: UIColor(red: 0.000, green: 0.000, blue: 0.000, alpha: 1)
        )
    }

    /// L1 Primary elevated container: Pure white (#FFFFFF) / Sleek carbon (#141615)
    static var cardBackground: Color {
        dynamic(
            light: UIColor.white,
            dark: UIColor(red: 0.078, green: 0.086, blue: 0.082, alpha: 1)
        )
    }

    /// L2 Quiet nested surface for inputs, pills, quote strips
    static var surfaceMuted: Color {
        dynamic(
            light: UIColor(red: 0.933, green: 0.941, blue: 0.937, alpha: 1),
            dark: UIColor(red: 0.125, green: 0.137, blue: 0.131, alpha: 1)
        )
    }

    /// L2 Subtle emerald callout tint
    static var accentSoft: Color {
        dynamic(
            light: UIColor(red: 0.027, green: 0.757, blue: 0.376, alpha: 0.09),
            dark: UIColor(red: 0.098, green: 0.831, blue: 0.431, alpha: 0.14)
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
            light: UIColor(red: 0.435, green: 0.465, blue: 0.450, alpha: 1),
            dark: UIColor(red: 0.565, green: 0.596, blue: 0.580, alpha: 1)
        )
    }

    /// High-contrast foreground on green primary buttons
    static var onAccent: Color {
        dynamic(
            light: UIColor.white,
            dark: UIColor(red: 0.015, green: 0.085, blue: 0.045, alpha: 1)
        )
    }

    /// Deterministic 6-color natural palette for fast visual scanning (Norman: knowledge in the world)
    static let avatarPalette: [Color] = [accent, teal, indigo, amber, terracotta, slate]

    static func avatarColor(for seed: String, isUnrecognized: Bool = false) -> Color {
        if isUnrecognized { return textSecondary }
        var hash: UInt64 = 5381
        for b in seed.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(b)
        }
        return avatarPalette[Int(hash % UInt64(avatarPalette.count))]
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

// MARK: - Typography Scale

enum WQFont {
    static let display = Font.system(size: 24, weight: .bold, design: .rounded)
    static let headline = Font.system(size: 18, weight: .bold)
    static let title = Font.system(size: 16, weight: .semibold)
    static let body = Font.system(size: 15, weight: .regular)
    static let meta = Font.system(size: 12.5, weight: .medium)
    static let micro = Font.system(size: 11.5, weight: .regular)
}

// MARK: - Pure Minimal Canvas

struct RexBackdrop: View {
    var body: some View {
        WQTheme.pageBackground
            .ignoresSafeArea()
    }
}

// MARK: - Clean Flat Surface Container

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

// MARK: - Shared Settings Gear Button (with Setup Attention Dot)

struct SettingsGearButton: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Button {
            model.openSettings()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "gearshape")
                    .font(.system(size: 16, weight: .medium))
                if model.needsSetupAttention {
                    Circle()
                        .fill(WQTheme.amber)
                        .frame(width: 7, height: 7)
                        .offset(x: 2, y: -2)
                }
            }
        }
        .accessibilityLabel("设置")
    }
}

// MARK: - Non-Blocking Active Analysis Floating Pill (Book 2 Ch.7)

struct ActiveAnalysisPill: View {
    let job: AnalysisJobState
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .tint(WQTheme.accent)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(job.isPreparing ? "准备中" : "AI 提炼 \(job.completed)/\(job.total)")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                        if !job.currentChatName.isEmpty && !job.isPreparing {
                            Text("· \(job.currentChatName)")
                                .font(.system(size: 12.5))
                                .foregroundStyle(WQTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    Text(job.statusText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(WQTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button(action: onCancel) {
                    Text("停止")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(WQTheme.coral)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(WQTheme.coral.opacity(0.11))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(WQTheme.surfaceMuted)
                    Capsule()
                        .fill(WQTheme.accent)
                        .frame(width: max(18, geo.size.width * (job.isPreparing ? 0.18 : job.fraction)))
                        .animation(.snappy(duration: 0.35), value: job.fraction)
                }
            }
            .frame(height: 3.5)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(WQTheme.accent.opacity(0.28), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }
}

// MARK: - Global Floating Toast with Undo (Book 1 Ch.5)

struct FloatingToastView: View {
    let item: ToastItem
    let onUndo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(item.isError ? WQTheme.coral : WQTheme.accent)

            Text(item.message)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer(minLength: 4)

            if let undoTitle = item.undoTitle {
                Button(action: onUndo) {
                    Text(undoTitle)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(WQTheme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(WQTheme.accent.opacity(0.14))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(WQTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(item.isError ? WQTheme.coral.opacity(0.35) : WQTheme.hairline, lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
    }
}

// MARK: - Topic Heat Bar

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
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if let countText, !countText.isEmpty {
                    Text(countText)
                        .font(WQFont.micro)
                        .foregroundStyle(WQTheme.textSecondary)
                }
                Text("\(percent)%")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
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
            .frame(height: 5.5)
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

// MARK: - Restrained Micro-Badge & Color-Coded Monogram Avatar

struct RexBadge: View {
    let text: String
    var icon: String? = nil
    var color: Color = WQTheme.accent

    var body: some View {
        HStack(spacing: 3) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(color.opacity(0.12))
        .foregroundStyle(color)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

struct ChatAvatarView: View {
    let name: String
    let category: ChatCategory
    let isGroup: Bool
    var isUnrecognized: Bool = false
    var seed: String? = nil
    var size: CGFloat = 42

    private var realAvatar: UIImage? {
        guard let seed else { return nil }
        return AvatarStore.shared.image(forChatID: seed)
    }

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
        let tint = WQTheme.avatarColor(for: seed ?? name, isUnrecognized: isUnrecognized)
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)

        if let realAvatar {
            Image(uiImage: realAvatar)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(shape)
                .overlay(shape.strokeBorder(WQTheme.hairline, lineWidth: 0.6))
        } else {
            ZStack(alignment: .bottomTrailing) {
                shape
                    .fill(tint.opacity(isUnrecognized ? 0.10 : 0.14))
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

                if isGroup && size >= 36 && !isUnrecognized {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: max(7.5, size * 0.19), weight: .bold))
                        .foregroundStyle(tint)
                        .padding(2.5)
                        .background(WQTheme.cardBackground)
                        .clipShape(Circle())
                        .offset(x: 2, y: 2)
                }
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
                        .font(level <= 2 ? WQFont.title : .system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.top, level <= 2 ? 6 : 2)

                case .bullet:
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(WQTheme.accent)
                            .frame(width: 5, height: 5)
                            .padding(.top, 7.5)
                        Text(inlineMarkdown(item.text))
                            .font(WQFont.body)
                            .foregroundStyle(.primary)
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                case .quote:
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(WQTheme.accent.opacity(0.65))
                            .frame(width: 2.5)
                        Text(inlineMarkdown(item.text))
                            .font(.system(size: 13.5))
                            .foregroundStyle(WQTheme.textSecondary)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 7)
                    .padding(.horizontal, 10)
                    .background(WQTheme.surfaceMuted)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                case .p:
                    Text(inlineMarkdown(item.text))
                        .font(WQFont.body)
                        .foregroundStyle(.primary)
                        .lineSpacing(3.5)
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

// MARK: - Reusable Original Chat Context Modal (Citation / Todo Traceability — Book 4)

struct ChatContextModalSheet: View {
    let chatID: String
    let chatName: String
    let highlightQuote: String
    let aroundTime: Date?

    @Environment(\.dismiss) private var dismiss
    @State private var messages: [Msg] = []
    @State private var loading = true

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    var body: some View {
        NavigationStack {
            ZStack {
                RexBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !highlightQuote.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("引用原话")
                                    .font(WQFont.meta)
                                    .foregroundStyle(WQTheme.accent)
                                Text("“\(highlightQuote)”")
                                    .font(WQFont.body)
                                    .foregroundStyle(.primary)
                                    .lineSpacing(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(WQTheme.accentSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        if loading {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在定位前后聊天上下文…")
                                    .font(.caption)
                                    .foregroundStyle(WQTheme.textSecondary)
                            }
                            .padding()
                        } else if messages.isEmpty {
                            Text("暂未找到该时段前后的本地原始记录，可在「群聊」页打开此群查看更多历史。")
                                .font(.subheadline)
                                .foregroundStyle(WQTheme.textSecondary)
                                .rexCard(padding: 16, cornerRadius: 14)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(messages.enumerated()), id: \.element.id) { idx, m in
                                    let isMatch = !highlightQuote.isEmpty && m.text.localizedCaseInsensitiveContains(String(highlightQuote.prefix(16)))
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(m.sender)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(m.isSelf ? WQTheme.accent : .primary)
                                            Spacer()
                                            Text(Self.fmt.string(from: m.time))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(WQTheme.textSecondary)
                                        }
                                        Text(m.text)
                                            .font(WQFont.body)
                                            .foregroundStyle(.primary)
                                            .lineSpacing(3)
                                            .textSelection(.enabled)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 11)
                                    .background(isMatch ? WQTheme.accentSoft : Color.clear)

                                    if idx < messages.count - 1 {
                                        HairlineDivider(leadingInset: 14)
                                    }
                                }
                            }
                            .background(WQTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(WQTheme.hairline, lineWidth: 0.6))
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("原文上下文 · \(chatName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                let cid = chatID
                let t = aroundTime
                let loaded = await Task.detached(priority: .userInitiated) { () -> [Msg] in
                    let accountKey = Snapshot.currentAccountKey
                    if let t {
                        let around = LocalStore.shared.loadCachedMessages(
                            accountID: accountKey,
                            chatID: cid,
                            since: t.addingTimeInterval(-1800),
                            until: t.addingTimeInterval(1800)
                        )
                        if !around.isEmpty { return Array(around.prefix(30)) }
                    }
                    return LocalStore.shared.loadCachedMessages(accountID: accountKey, chatID: cid, limitLatest: 25)
                }.value
                messages = loaded
                loading = false
            }
        }
    }
}
