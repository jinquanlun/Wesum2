import SwiftUI

// MARK: - Minimal WeChat × Fomo Chat Row (Zero Badge Clutter)

struct MinimalChatRow: View {
    let chat: ChatItem
    let isSelected: Bool
    var showCachedBadge: Bool = true
    var showUnreadDot: Bool = true
    let onToggleSelect: () -> Void
    let onToggleWatch: () -> Void
    let onQuickRename: () -> Void
    let onOpenWorkspace: () -> Void
    let onQuickAnalyze: () -> Void
    let onEdit: () -> Void

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        return f
    }()

    private var subtitleLine: String {
        var parts: [String] = []
        if let grp = chat.customGroup, !grp.isEmpty {
            parts.append(grp)
        } else if !chat.isUnrecognized {
            parts.append(chat.category.rawValue)
        }
        parts.append(formatCount(chat.messageCount))
        if showCachedBadge && chat.cachedMessageCount > 0 {
            parts.append("缓存\(chat.cachedMessageCount)")
        }
        if chat.hasCustomAnalysisConfig {
            parts.append("已定制规则")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggleSelect) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(isSelected ? WQTheme.accent : WQTheme.textSecondary.opacity(0.45))
            }
            .buttonStyle(.plain)

            ChatAvatarView(
                name: chat.name,
                category: chat.category,
                isGroup: chat.isGroup,
                isUnrecognized: chat.isUnrecognized,
                size: 42
            )
            .onTapGesture(perform: onOpenWorkspace)

            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 5) {
                    if chat.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(WQTheme.accent)
                    }
                    Text(chat.name)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    if chat.isUnrecognized {
                        Button("点此命名", action: onQuickRename)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(WQTheme.accent)
                            .buttonStyle(.plain)
                        Text("· \(formatCount(chat.messageCount))")
                            .font(.caption)
                            .foregroundStyle(WQTheme.textSecondary)
                    } else {
                        Text(subtitleLine)
                            .font(.caption)
                            .foregroundStyle(WQTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpenWorkspace)

            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 5) {
                    if showUnreadDot && chat.hasNewSinceLastRun {
                        Circle()
                            .fill(WQTheme.accent)
                            .frame(width: 5.5, height: 5.5)
                    }
                    if let t = chat.lastMessageTime {
                        Text(shortTime(t))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(WQTheme.textSecondary)
                    }
                }

                Button(action: onToggleWatch) {
                    Image(systemName: chat.watched ? "star.fill" : "star")
                        .font(.system(size: 13.5))
                        .foregroundStyle(chat.watched ? WQTheme.amber : WQTheme.textSecondary.opacity(0.35))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(isSelected ? WQTheme.accent.opacity(0.05) : Color.clear)
        .contextMenu {
            Button("立即分析此会话", systemImage: "sparkles", action: onQuickAnalyze)
            Button("浏览历史记录与问答", systemImage: "clock.arrow.circlepath", action: onOpenWorkspace)
            Button("单会话自定义配置…", systemImage: "slider.horizontal.3", action: onEdit)
            Button("快速重命名", systemImage: "pencil", action: onQuickRename)
            Button(chat.watched ? "取消重点关注" : "设为重点关注", systemImage: chat.watched ? "star.slash" : "star", action: onToggleWatch)
        }
    }

    private func formatCount(_ n: Int) -> String {
        if n >= 10_000 {
            return String(format: "%.1fw条", Double(n) / 10_000.0)
        }
        return "\(n)条"
    }

    private func shortTime(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            let f = DateFormatter()
            f.dateFormat = "HH:mm"
            return f.string(from: date)
        }
        return Self.dateFmt.string(from: date)
    }
}

// MARK: - Unified Analysis Sheet

