import Foundation

struct PlannedReminder: Equatable {
    var id: String
    var day: Day
    var itemID: UUID
    var kind: DeadlineKind
    var leadDays: Int
    var end: Day
}

enum ReminderPlan {
    static func plan(_ state: AppState, today: Day, now: Date = Date()) -> [PlannedReminder] {
        var out: [PlannedReminder] = []
        let advanced = state.entitlement.hasPro(at: now) && state.settings.advancedReminders != false
        for item in state.items {
            for d in item.deadlines {
                let leads = d.kind.leadDays(extra: state.settings.extraLead)
                for lead in leads {
                    let fire = d.day.adding(days: -lead)
                    guard fire >= today else { continue }
                    let beforeLegacyEnd = fire.local(hour: state.settings.hour).map { $0 < state.entitlement.trialEnd } ?? false
                    let canUseAdvanced = state.reminderPreviewItem == item.id
                        || (advanced && (Launch.freePeriod || state.entitlement.purchasedPro || beforeLegacyEnd))
                    guard lead == leads.last || canUseAdvanced else { continue }
                    out.append(PlannedReminder(id: "\(item.id.uuidString)-\(d.kind.rawValue)-\(lead)", day: fire,
                                               itemID: item.id, kind: d.kind, leadDays: lead, end: d.day))
                }
            }
        }
        return Array(out.sorted { $0.day == $1.day ? $0.id < $1.id : $0.day < $1.day }.prefix(60))
    }

    static func previewItem(_ state: AppState, today: Day, now: Date) -> Item? {
        state.sorted(on: today).first { item in
            item.deadlines.contains { deadline in
                deadline.kind.leadDays(extra: state.settings.extraLead).dropLast().contains { lead in
                    deadline.day.adding(days: -lead).local(hour: state.settings.hour).map { $0 > now } ?? false
                }
            }
        }
    }

    static func title(_ r: PlannedReminder, name: String) -> String {
        L.f("notify.title." + r.kind.rawValue, name)
    }

    static func body(_ r: PlannedReminder) -> String {
        L.f("notify.body", r.leadDays, r.end.label)
    }
}
