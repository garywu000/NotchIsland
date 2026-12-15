import IslandCore
import SwiftUI

/// 0.10.0: the wings' own content when nothing live is on — the time, the date or the battery, as chosen in
/// Settings → Layout. Redrawn once a minute; the battery follows the power watcher. On a crowded menu bar the
/// wings can be under 30 pt, so narrow wings use short forms: the day number alone and a battery icon.
struct IdleWingsCompactView: View {
    let content: IdleWingContent
    let battery: Int?
    let style: CompactStyle
    let notchWidth: CGFloat

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            switch content {
            case let .items(leading, trailing):
                let (narrowL, narrowT) = narrowSides
                let spoken = [leading, trailing].map { IdleWingContent.text($0, now: ctx.date, batteryPercent: battery) }
                CompactSlotLayout(style: style, notchWidth: notchWidth) {
                    // Clear of the island's rounded outer ends: the text shrinks a little instead.
                    item(leading, now: ctx.date, narrow: narrowL)
                        .padding(.leading, narrowL ? 3 : 6).padding(.trailing, narrowL ? 0 : 2)
                } trailing: {
                    item(trailing, now: ctx.date, narrow: narrowT)
                        .padding(.trailing, narrowT ? 3 : 6).padding(.leading, narrowT ? 0 : 2)
                } singleWing: {
                    // One wing only: both items side by side, or the one that's set.
                    HStack(spacing: 5) {
                        item(leading, now: ctx.date, narrow: false)
                        item(trailing, now: ctx.date, narrow: false)
                    }
                } chin: {
                    HStack(spacing: 8) {
                        item(leading, now: ctx.date, narrow: false)
                        item(trailing, now: ctx.date, narrow: false)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken.filter { !$0.isEmpty }.joined(separator: ", "))
            }
        }
    }

    private var narrowSides: (Bool, Bool) {
        guard case let .wings(l, t) = style else { return (false, false) }
        return (l < IdleWingContent.narrowWing, t < IdleWingContent.narrowWing)
    }

    private var low: Bool { (battery ?? 100) <= 10 }

    @ViewBuilder private func item(_ item: WingItem, now: Date, narrow: Bool) -> some View {
        if item == .battery, narrow, let battery {
            Image(systemName: IdleWingContent.batterySymbol(battery))
                .font(.system(size: 13, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(low ? Color.red : .white)
        } else {
            let text = IdleWingContent.text(item, now: now, batteryPercent: battery, narrow: narrow)
            if !text.isEmpty {
                // Narrow time ("23:20" in about 25 pt): a smaller size up front, since scaling alone truncated it.
                Text(text)
                    .font(.system(size: narrow ? (item == .time ? 10 : 11) : 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .tracking(narrow && item == .time ? -0.3 : 0)
                    .foregroundStyle(item == .battery && low ? Color.red : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(narrow ? 0.6 : 0.7)
            }
        }
    }
}
