import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    let today: Day
    let items: [Item]
    let locked: Bool
}

extension WidgetFamily {
    var premiumFeature: PremiumFeature? {
        switch self {
        case .systemSmall: return nil
        case .systemMedium: return .mediumWidget
        case .systemLarge, .systemExtraLarge: return .largeWidget
        case .accessoryCircular, .accessoryInline, .accessoryRectangular: return .lockWidget
        @unknown default: return .lockWidget
        }
    }

    var rowLimit: Int {
        switch self {
        case .systemSmall: return 1
        case .systemLarge, .systemExtraLarge: return 6
        case .systemMedium: return 3
        default: return 1
        }
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), today: .today, items: [], locked: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(entry(Store.load() ?? AppState(), family: context.family, at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let state = Store.load() ?? AppState()
        let now = Date()
        let next = Calendar.current.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(86_400)
        var entries = [entry(state, family: context.family, at: now)]
        if let feature = context.family.premiumFeature, state.widgetAccess(to: feature, at: now) {
            let previewEnd = state.widgetPreviewEnds?[feature.rawValue] ?? .distantPast
            let end = max(state.entitlement.trialDays > 0 ? state.entitlement.trialEnd : .distantPast, previewEnd)
            if end > now, end <= next, !state.entitlement.hasPro(at: end) {
                entries.append(entry(state, family: context.family, at: end))
            }
        }
        if entries.last?.date != next { entries.append(entry(state, family: context.family, at: next)) }
        completion(Timeline(entries: entries, policy: .after(next)))
    }

    private func entry(_ state: AppState, family: WidgetFamily, at date: Date) -> Entry {
        let today = Day(date)
        let locked = family.premiumFeature.map { !state.widgetAccess(to: $0, at: date) } ?? false
        let upcoming = state.sorted(on: today).filter { item in
            item.next(after: today).map { $0.day >= today } ?? false
        }
        return Entry(date: date, today: today, items: Array(upcoming.prefix(family.rowLimit)), locked: locked)
    }
}

struct WidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label(status, systemImage: symbol)
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Image(systemName: symbol).font(.caption)
                        if let days, !entry.locked {
                            Text(days.formatted()).font(.system(.headline, design: .rounded)).monospacedDigit()
                        }
                    }.widgetAccentable()
                }.accessibilityLabel(status)
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label(entry.locked ? L.t("pay.title") : L.t("widget.title"), systemImage: symbol)
                        .font(.caption.bold()).widgetAccentable()
                    Text(status).font(.caption2).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading)
            default:
                homeWidget
            }
        }
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Theme.paper, Theme.background], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .widgetURL(destination)
    }

    private var homeWidget: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(L.t("widget.title"), systemImage: "calendar.badge.clock")
                .font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
            if entry.locked {
                widgetPlaceholder(L.t("pay.title"), illustration: "widgetLockedPadlock")
            } else if entry.items.isEmpty {
                widgetPlaceholder(L.t("widget.empty"), illustration: "widgetEmptyCalendar")
            } else if family == .systemSmall, let item = entry.items.first, let days {
                Text(L.f(days == 1 ? "list.heroDay" : "left.days", days))
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.55).lineLimit(1).foregroundStyle(Theme.accent)
                Text(item.displayName).font(.caption.weight(.semibold)).lineLimit(2)
            } else {
                ForEach(entry.items) { item in
                    if let deadline = item.next(after: entry.today) {
                        let mark = CategoryMark(item.category)
                        HStack(spacing: 5) {
                            IconGlyph(icon: mark.icon, tone: mark.tone, size: 22)
                            Text(item.displayName).font(.caption.weight(.semibold)).lineLimit(1)
                            Spacer(minLength: 0)
                            StatusPill(title: Remaining.text(from: entry.today, to: deadline.day),
                                       tone: .deadline(days: entry.today.days(until: deadline.day)))
                                .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
            Spacer(minLength: 0)
        }.foregroundStyle(Theme.ink)
    }

    private var days: Int? {
        entry.items.first.flatMap { $0.next(after: entry.today) }.map { entry.today.days(until: $0.day) }
    }

    private var symbol: String { entry.locked ? "lock" : "calendar.badge.clock" }

    private var status: String {
        if entry.locked { return L.t("pay.title") }
        guard let item = entry.items.first, let deadline = item.next(after: entry.today) else { return L.t("widget.empty") }
        return item.displayName + " ? " + Remaining.text(from: entry.today, to: deadline.day)
    }

    private var destination: URL {
        if entry.locked, let feature = family.premiumFeature {
            return URL(string: "warrantykeep://premium?feature=\(feature.rawValue)") ?? Launch.openURL
        }
        if let item = entry.items.first {
            return URL(string: "warrantykeep://open?item=\(item.id.uuidString)") ?? Launch.openURL
        }
        return Launch.openURL
    }

    private func widgetPlaceholder(_ title: String, illustration: String) -> some View {
        VStack(spacing: 4) {
            Image(illustration)
                .resizable()
                .scaledToFit()
                .frame(width: 48, height: 40)
                .accessibilityHidden(true)
            Text(title).font(.caption).foregroundStyle(Theme.muted)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

@main
struct WarrantyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Launch.widgetKind, provider: Provider()) { WidgetView(entry: $0) }
            .configurationDisplayName(L.t("widget.title"))
            .description(L.t("widget.desc"))
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge,
                                .accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
