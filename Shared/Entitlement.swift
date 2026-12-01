import Foundation

struct Entitlement: Codable, Equatable {
    static let legacyTrialDays = 30

    var firstOpen: Date
    var trialClaimedAt: Date?
    var purchasedPro: Bool
    var trialDays: Int

    init(firstOpen: Date = Date(), trialClaimedAt: Date? = nil, purchasedPro: Bool = false, trialDays: Int = 0) {
        self.firstOpen = firstOpen
        self.trialClaimedAt = trialClaimedAt
        self.purchasedPro = purchasedPro
        self.trialDays = trialDays
    }

    enum CodingKeys: String, CodingKey { case firstOpen, trialClaimedAt, purchasedPro, trialDays }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        firstOpen = try values.decode(Date.self, forKey: .firstOpen)
        trialClaimedAt = try values.decodeIfPresent(Date.self, forKey: .trialClaimedAt)
        purchasedPro = try values.decodeIfPresent(Bool.self, forKey: .purchasedPro) ?? false
        trialDays = try values.decodeIfPresent(Int.self, forKey: .trialDays) ?? Self.legacyTrialDays
    }

    var trialStart: Date { min(firstOpen, trialClaimedAt ?? firstOpen) }
    var trialEnd: Date { trialStart.addingTimeInterval(Double(trialDays) * 86_400) }

    func hasPro(at now: Date) -> Bool {
        Launch.freePeriod || purchasedPro || (trialDays > 0 && now >= trialStart && now < trialEnd)
    }

    func remainingDays(at now: Date) -> Int {
        guard trialDays > 0, now < trialEnd else { return 0 }
        return Int(ceil(min(Double(trialDays), trialEnd.timeIntervalSince(now) / 86_400)))
    }

    mutating func restoreLegacyTrial(_ date: Date) {
        trialDays = Self.legacyTrialDays
        trialClaimedAt = min(trialClaimedAt ?? date, date)
    }
}

enum PremiumFeature: String, Codable, Hashable {
    case csv, pdf, history, insights, theme, reminders, mediumWidget, largeWidget, lockWidget
    case renameCategory, addCategory, familyCode
}

enum PremiumAccess: Equatable { case included, preview, locked }
