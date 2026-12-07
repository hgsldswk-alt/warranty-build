import StoreKit
import SwiftUI
import UIKit
import WidgetKit

enum Route: Identifiable, Equatable {
    case capture, editor(UUID, fresh: Bool), paywall, settings, share(UUID), importCode, milestone(String)
    var id: String {
        switch self {
        case .capture: return "capture"
        case .editor(let id, let fresh): return "editor-\(id)-\(fresh)"
        case .paywall: return "paywall"
        case .settings: return "settings"
        case .share(let id): return "share-\(id)"
        case .importCode: return "import"
        case .milestone(let m): return "milestone-\(m)"
        }
    }
}

enum BookScope: Hashable {
    case all, primary, book(UUID)

    var bookID: UUID? {
        if case .book(let id) = self { return id }
        return nil
    }

    func contains(_ item: Item) -> Bool {
        self == .all || item.bookID == bookID
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Startup: Equatable { case loading, welcome, ready }

    @Published var state = AppState()
    @Published private(set) var startup: Startup = .loading
    @Published var route: Route?
    @Published var notice: String?
    @Published var filter: String?
    @Published var bookScope: BookScope = .all
    @Published var widgetEntryFeature: PremiumFeature?
    @Published var query = ""
    @Published var busy = false
    @Published var notificationsDenied = false
    let purchases = StoreModel()
    private var loaded = false
    private var handlingInbox = false
    private var reminderSyncRunning = false
    private var reminderSyncNeeded = false

    var today: Day { .today }
    var now: Date { Date() }
    var hasPro: Bool { state.entitlement.hasPro(at: now) }
    var legacyDaysLeft: Int {
        hasPro && !state.entitlement.purchasedPro && !Launch.freePeriod ? state.entitlement.remainingDays(at: now) : 0
    }
    var hasOlderHistory: Bool { state.items.contains { !state.isInFreeHistory($0, today: today) } }

    func openWidgetFeature(_ feature: PremiumFeature) {
        if state.access(to: feature, hasPro: hasPro) == .locked { route = .paywall }
        else {
            widgetEntryFeature = feature
            route = .settings
        }
    }

    var currentBookItems: [Item] {
        var all = state.sorted(on: today)
        if !hasPro { all = all.filter { state.isInFreeHistory($0, today: today) } }
        else { all = all.filter(bookScope.contains) }
        return all
    }

    var visible: [Item] {
        var all = currentBookItems
        if let filter { all = all.filter { $0.category == filter } }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { i in [i.displayName, i.store, i.model, i.serial, i.notes, i.keptAt ?? ""].contains { $0.lowercased().contains(q) } }
    }

    func start() async {
        guard !loaded else { return }
        loaded = true
        if Launch.testFlag("-reset") { Store.reset() }
        let saved = Store.load()
        let legacyAnchor = saved == nil && !Launch.testing ? TrialAnchor.existingFirstOpen() : nil
        if let saved {
            state = saved
            if saved.entitlement.trialDays > 0, saved.legacyVisibleItems == nil {
                state.legacyVisibleItems = saved.items.count > Launch.freeLimit ? Set(saved.items.map(\.id)) : []
            }
        } else {
            state = AppState()
            if let legacyAnchor {
                state.entitlement = Entitlement(firstOpen: legacyAnchor, trialDays: Entitlement.legacyTrialDays)
            }
            if Launch.testFlag("-demo") { state.items = Demo.items(today: today) }
            if Launch.testFlag("-one-item") { state.items = Array(Demo.items(today: today).prefix(1)) }
        }
        if Launch.testFlag("-new-user") { state.looseLimit = false }  // UI 测试：12-07 后新装
        Launch.looseLimit = state.looseLimit
        if Launch.testFlag("-paid") { state.entitlement.purchasedPro = true }
        if Launch.testFlag("-legacy") { state.entitlement.trialDays = Entitlement.legacyTrialDays }
        if Launch.testFlag("-milestone-seen") { state.milestonesShown = ["ten"] }
        markOpen()
        persist()
        purchases.start(applyPurchase)
        await purchases.syncEntitlements(applyPurchase)
        if saved == nil, legacyAnchor == nil, state.entitlement.trialDays == 0,
           !hasPro, !Launch.testFlag("-skip-welcome-paywall"), state.didShowWelcomePaywall != true {
            state.didShowWelcomePaywall = true
            persist()
            startup = .welcome
            return
        }
        finishStartup()
    }

    func finishStartup() {
        startup = .ready
        Task { await resolveLooseLimit() }
        Task { await reschedule() }
        if Launch.testFlag("-capture") { route = .capture }
        if Launch.testFlag("-paywall") { route = .paywall }
        pickUpInbox()
    }

    private func resolveLooseLimit() async {
        guard state.looseLimit == nil, !Launch.testing else { return }
        guard case .verified(let tx)? = try? await AppTransaction.shared else { return }
        state.resolveLooseLimit(originalAppVersion: tx.originalAppVersion)
        guard state.looseLimit != nil else { return }
        Launch.looseLimit = state.looseLimit
        persist()
    }


    func persist() {
        do { try Store.save(state) } catch { notice = WarrantyError.save.message }
        WidgetCenter.shared.reloadAllTimelines()
    }

    func item(_ id: UUID) -> Item? { state.items.first { $0.id == id } }

    func update(_ item: Item) {
        guard let i = state.items.firstIndex(where: { $0.id == item.id }) else { return }
        state.items[i] = item
        persist()
        Task { await reschedule() }
    }

    func delete(_ id: UUID) {
        guard let i = state.items.firstIndex(where: { $0.id == id }) else { return }
        Store.removeImages(state.items[i].photos + [state.items[i].keptPhoto].compactMap { $0 })
        state.items.remove(at: i)
        state.legacyVisibleItems?.remove(id)
        persist()
        Task { await reschedule() }
    }


    func beginCapture() {
        guard state.canAdd(hasPro: hasPro) else { showLimit(); return }
        route = .capture
    }

    func addManual() {
        guard state.canAdd(hasPro: hasPro) else { showLimit(); return }
        var item = Item()
        item.bookID = hasPro ? bookScope.bookID : nil
        item.purchased = today
        if let filter { item.category = filter }
        if item.isDocument { item.warrantyMonths = nil; item.expires = today.adding(months: 12) }
        _ = insert(item)
    }

    @discardableResult
    func captured(_ images: [UIImage]) async -> Bool {
        guard let first = images.first, !busy else { return false }
        guard state.canAdd(hasPro: hasPro) else { showLimit(); return false }
        busy = true
        defer { busy = false }
        let parsed = ReceiptParser.parse(await OCR.lines(first), today: today)
        guard state.canAdd(hasPro: hasPro) else { showLimit(); return false }
        var item = Item()
        item.bookID = hasPro ? bookScope.bookID : nil
        item.store = parsed.store ?? ""
        item.name = parsed.name ?? ""
        item.model = parsed.model ?? ""
        item.purchased = parsed.date ?? today
        item.price = parsed.amount ?? ""
        if let filter { item.category = filter }
        if item.isDocument { item.warrantyMonths = nil; item.expires = today.adding(months: 12) }
        item.photos = images.compactMap { $0.jpegForReceipt().flatMap { try? Store.writeImage($0) } }
        if insert(item) { return true }
        Store.removeImages(item.photos)
        return false
    }

    private func showLimit() {
        notice = WarrantyError.limit.message
        if route == .capture {
            route = nil
            Task { try? await Task.sleep(for: .milliseconds(500)); if route == nil { route = .paywall } }
        } else {
            route = .paywall
        }
    }

    private func insert(_ item: Item) -> Bool {
        var next = state
        next.items.append(item)
        do { try Store.save(next) } catch { notice = WarrantyError.save.message; return false }
        state = next
        WidgetCenter.shared.reloadAllTimelines()
        Task { await reschedule() }
        guard route != nil else { route = .editor(item.id, fresh: true); return true }
        route = nil
        Task { try? await Task.sleep(for: .milliseconds(650)); route = .editor(item.id, fresh: true) }
        return true
    }

    func finishedEditing(_ fresh: Bool) {
        guard fresh else { return }
        if state.items.count >= 10, !state.milestonesShown.contains("ten") {
            state.milestonesShown.append("ten")
            persist()
            Task { try? await Task.sleep(for: .milliseconds(600)); route = .milestone("ten") }
            return
        }
        askReviewIfReady()
    }


    func pickUpInbox() {
        guard startup == .ready, !handlingInbox, !busy, route == nil else { return }
        let files = Store.inboxFiles()
        guard !files.isEmpty else { return }
        guard state.canAdd(hasPro: hasPro) else { showLimit(); return }
        let images = files.compactMap { url -> UIImage? in
            if url.pathExtension.lowercased() == "pdf" { return PDFThumb.image(url) }
            return UIImage(contentsOfFile: url.path)
        }
        guard !images.isEmpty else {
            files.forEach { try? FileManager.default.removeItem(at: $0) }
            notice = WarrantyError.unreadable.message
            return
        }
        handlingInbox = true
        Task {
            defer { handlingInbox = false }
            if await captured(images) { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        }
    }


    func markFixed(_ id: UUID, saved: Double) {
        guard var item = item(id) else { return }
        item.saved = saved
        update(item)
        if !state.milestonesShown.contains("fixed") { state.milestonesShown.append("fixed"); persist() }
        Task { try? await Task.sleep(for: .milliseconds(600)); route = .share(id) }
    }


    func importCode(_ text: String) throws -> Bool {
        var item = try Transfer.item(from: text, categories: state.categories)
        item.bookID = hasPro ? bookScope.bookID : nil
        item.imported = true
        state.items.append(item)
        persist()
        Task { await reschedule() }
        notice = L.f("import.done", item.displayName)
        return true
    }


    func renameCategory(_ id: String, to name: String, preview: Bool) {
        guard let i = state.categories.firstIndex(where: { $0.id == id }) else { return }
        let t = name.trimmingCharacters(in: .whitespaces)
        state.categories[i].custom = t.isEmpty ? nil : String(t.prefix(20))
        if !preview { persist() }
    }

    func addCategory(_ name: String, preview: Bool) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        state.categories.insert(CategoryDef(id: "c" + UUID().uuidString.prefix(8), custom: String(t.prefix(20))), at: max(0, state.categories.count - 1))
        if !preview { persist() }
    }

    func addBook(_ name: String) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasPro, !title.isEmpty else { return }
        let book = WarrantyBook(name: String(title.prefix(30)))
        state.books = (state.books ?? []) + [book]
        bookScope = .book(book.id)
        filter = nil
        persist()
    }


    func setReminders(_ on: Bool) async {
        state.settings.reminders = on
        persist()
        await reschedule()
    }

    func reschedule() async {
        reminderSyncNeeded = true
        guard !reminderSyncRunning else { return }
        reminderSyncRunning = true
        while reminderSyncNeeded {
            reminderSyncNeeded = false
            notificationsDenied = await Reminders.sync(state, today: today)
        }
        reminderSyncRunning = false
    }


    func applyPurchase(_ pro: Bool?, _ trial: Date?) async throws {
        var next = state
        if let pro { next.entitlement.purchasedPro = pro }
        if let trial { next.entitlement.restoreLegacyTrial(trial) }
        guard state != next else { return }
        try Store.save(next)
        state = next
        WidgetCenter.shared.reloadAllTimelines()
        if startup == .welcome, hasPro { finishStartup() }
        else if startup == .ready { Task { await reschedule() } }
    }

    func requestAccess(
        _ feature: PremiumFeature, prompt: Binding<PremiumPrompt?>,
        locked: @escaping () -> Void, perform: @escaping (Bool) -> Bool
    ) {
        switch state.access(to: feature, hasPro: hasPro) {
        case .included: _ = perform(false)
        case .locked: locked()
        case .preview:
            prompt.wrappedValue = PremiumPrompt {
                switch self.state.access(to: feature, hasPro: self.hasPro) {
                case .included: _ = perform(false)
                case .preview:
                    guard perform(true) else { return }
                    var uses = self.state.usedPreviews ?? []
                    uses.insert(feature)
                    self.state.usedPreviews = uses
                    self.persist()
                case .locked: locked()
                }
            }
        }
    }


    private func markOpen() {
        let d = today.iso
        if !state.openDays.contains(d) { state.openDays = Array((state.openDays + [d]).suffix(10)) }
    }

    private func askReviewIfReady() {
        guard !state.reviewAsked, state.openDays.count >= 3, !Launch.testing || Launch.testFlag("-review") else { return }
        state.reviewAsked = true
        persist()
        if Launch.testing { notice = "review.requested"; return }
        if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
            AppStore.requestReview(in: scene)
        }
    }
}

extension UIImage {
    func jpegForReceipt() -> Data? {
        let longest = max(size.width, size.height)
        let scale = longest > 1600 ? 1600 / longest : 1
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let img = UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
        return img.jpegData(compressionQuality: 0.6)
    }
}

enum Demo {
    static func items(today: Day) -> [Item] {
        func make(_ name: String, _ store: String, _ cat: String, bought: Day, months: Int?, returnDays: Int? = nil,
                  extended: Day? = nil, expires: Day? = nil, model: String = "", phone: String = "", price: String = "") -> Item {
            var i = Item()
            i.name = name; i.store = store; i.category = cat; i.purchased = bought; i.warrantyMonths = months
            i.returnDays = returnDays; i.extendedEnd = extended; i.expires = expires; i.model = model; i.phone = phone; i.price = price
            return i
        }
        return [
            make(L.t("demo.dishwasher"), "Costco", "appliance", bought: today.adding(days: 14).adding(months: -12), months: 12,
                 model: "SHPM65Z55N", phone: "1-800-944-2904", price: "919.11"),
            make(L.t("demo.headphones"), "Best Buy", "electronics", bought: today.adding(days: -27), months: 12, returnDays: 30, price: "349.99"),
            make(L.t("demo.passport"), "", "document", bought: today, months: nil, expires: today.adding(months: 5)),
            make("MacBook Air", "Apple", "electronics", bought: today.adding(months: -17), months: 12,
                 extended: today.adding(months: 19), price: "1199.00"),
            make(L.t("demo.battery"), "AutoZone", "car", bought: today.adding(months: -12), months: 36, price: "189.99")
        ] + (Launch.testFlag("-demo-old") ? [make("Blender", "Target", "appliance", bought: today.adding(months: -30), months: 24, price: "79.99")] : [])
    }
}
