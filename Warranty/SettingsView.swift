import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var exportFile: ExportFile?
    @State private var exportError = false
    @State private var renaming: CategoryDef?
    @State private var preview: PremiumPrompt?
    @State private var showPaywall = false
    @State private var addingBook = false
    @State private var bookName = ""
    @State private var widgetAcknowledged = false
    @State private var noReminder = false
    @State private var reminderPreviewName: String?
    @Environment(\.warrantyPalette) private var palette

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                    upgradeCard
                    exportSection
                    reminderSection
                    widgetSection
                    paletteSection
                    bookSection
                    categorySection
                    SecondaryButton(title: L.t("list.import"), id: "settings.import", icon: "tray.and.arrow.down") {
                        model.route = nil
                        Task { try? await Task.sleep(for: .milliseconds(500)); model.route = .importCode }
                    }
                    purchaseSection
                }
                .padding(Theme.pageInset)
            }
            .tint(palette.accent).background(Theme.background.ignoresSafeArea())
            .toolbarBackground(Theme.background, for: .navigationBar)
            .navigationTitle(L.t("settings.title")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.t("action.done")) { model.route = nil }.testID("settings.done") } }
            .premiumPrompt($preview)
            .sheet(isPresented: $showPaywall) {
                PaywallView(store: model.purchases) { showPaywall = false }
            }
            .sheet(item: $renaming) { category in
                CategoryNameView(category: category)
            }
            .alert(L.t("books.add"), isPresented: $addingBook) {
                TextField(L.t("books.name"), text: $bookName)
                Button(L.t("action.save")) { model.addBook(bookName) }
                Button(L.t("action.cancel"), role: .cancel) {}
            }
            .alert(L.t("widgets.previewReady"), isPresented: $widgetAcknowledged) {
                Button(L.t("action.done"), role: .cancel) {}
            } message: {
                Text(L.t(model.hasPro ? "widgets.help" : "widgets.previewBody"))
            }
            .alert(L.t("premium.remindersNoItem"), isPresented: $noReminder) {
                Button(L.t("action.done"), role: .cancel) {}
            }
            .onAppear { handleWidgetEntry() }
            .onChange(of: model.widgetEntryFeature) { _, _ in handleWidgetEntry() }
        }
    }

    private var upgradeCard: some View {
        Button { showPaywall = true } label: {
            HeroCard {
                HStack(spacing: 10) {
                    Image("settingsUpgradeReceipt")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L.t(model.state.entitlement.purchasedPro ? "pay.owned" : "pay.title")).font(.title3.bold())
                        Text(model.legacyDaysLeft > 0 ? L.f("premium.legacyRemaining", model.legacyDaysLeft) : L.t("pay.once"))
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(palette.accent).accessibilityHidden(true)
                }
            }
        }.buttonStyle(.plain).testID("settings.unlock")
    }

    private var exportSection: some View {
        settingsSection(L.t("settings.export")) {
            Button { export(pdf: true) } label: {
                settingsRow(L.t("export.pdf"), icon: "doc.richtext", tone: .blue)
            }.buttonStyle(.plain).disabled(model.state.items.isEmpty).testID("export.pdf")
            Button { export(pdf: false) } label: {
                settingsRow(L.t("export.csv"), icon: "tablecells", tone: .mint)
            }.buttonStyle(.plain).disabled(model.state.items.isEmpty).testID("export.csv")
            Button { exportZip() } label: {
                settingsRow(L.t("export.zip"), icon: "archivebox", tone: .blue)
            }.buttonStyle(.plain).disabled(model.state.items.isEmpty).testID("export.zip")
            Text(L.t("export.note")).font(.footnote).foregroundStyle(Theme.muted)
            if exportError { Text(WarrantyError.save.message).font(.footnote).foregroundStyle(Theme.dueText) }
            if let f = exportFile {
                ShareLink(item: f.url) {
                    PrimaryButtonLabel(title: L.t("export.share") + " · " + f.url.lastPathComponent,
                                       icon: "square.and.arrow.up")
                }.buttonStyle(.plain).testID("export.ready")
            }
        }
    }

    private var reminderSection: some View {
        settingsSection(L.t("settings.reminders")) {
            Toggle(isOn: Binding(get: { model.state.settings.reminders },
                                 set: { v in Task { await model.setReminders(v) } })) {
                settingsRow(L.t("settings.remindersOn"), icon: "bell", tone: .amber)
            }.testID("settings.reminders")
            Stepper(value: Binding(get: { model.state.settings.hour },
                set: { model.state.settings.hour = $0; model.persist(); Task { await model.reschedule() } }), in: 6...22) {
                settingsRow(L.f("settings.hour", model.state.settings.hour), icon: "clock", tone: .amber)
            }
            if model.hasPro {
                Toggle(isOn: Binding(get: { model.state.settings.advancedReminders != false }, set: {
                    model.state.settings.advancedReminders = $0
                    model.persist()
                    Task { await model.reschedule() }
                })) {
                    settingsRow(L.t("premium.reminders"), icon: "bell.badge", tone: .amber)
                }.testID("settings.advancedReminders")
                Picker(selection: Binding(get: { model.state.settings.extraLead ?? 0 }, set: {
                    model.state.settings.extraLead = $0 == 0 ? nil : $0
                    model.persist()
                    Task { await model.reschedule() }
                })) {
                    ForEach(Settings.extraLeadChoices, id: \.self) { days in
                        Text(days == 0 ? L.t("settings.extraLead.off") : L.f("settings.extraLead.days", days)).tag(days)
                    }
                } label: {
                    settingsRow(L.t("settings.extraLead"), icon: "calendar.badge.clock", tone: .amber)
                }.testID("settings.extraLead")
            } else {
                Button {
                    model.requestAccess(.reminders, prompt: $preview, locked: { showPaywall = true }) { _ in
                        guard model.state.settings.reminders,
                              let item = ReminderPlan.previewItem(model.state, today: model.today, now: model.now) else {
                            Task { @MainActor in noReminder = true }
                            return false
                        }
                        model.state.reminderPreviewItem = item.id
                        reminderPreviewName = item.displayName
                        Task { await model.reschedule() }
                        return true
                    }
                } label: {
                    settingsRow(L.t("premium.reminders"), icon: "bell.badge", tone: .amber)
                }.buttonStyle(.plain).testID("settings.advancedReminders")
            }
            if let reminderPreviewName {
                Text(L.f("premium.remindersPreviewReady", reminderPreviewName))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            if model.notificationsDenied {
                Label(L.t("settings.denied"), systemImage: "bell.slash").font(.footnote)
                    .foregroundStyle(Theme.dueText).testID("settings.denied")
                Button {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                } label: {
                    Label(L.t("camera.openSettings"), systemImage: "gearshape").secondaryControl()
                }.buttonStyle(.plain)
            }
        }
    }

    private var widgetSection: some View {
        settingsSection(L.t("premium.widgets")) {
            Text(L.t("widgets.help")).font(.footnote).foregroundStyle(Theme.muted)
            widgetOption(.mediumWidget, icon: "rectangle")
            widgetOption(.largeWidget, icon: "square")
            widgetOption(.lockWidget, icon: "lock.rectangle")
        }
    }

    private func widgetOption(_ feature: PremiumFeature, icon: String) -> some View {
        Button {
            accessWidget(feature)
        } label: {
            settingsRow(L.t("widgets." + feature.rawValue), icon: icon, tone: .blue)
        }.buttonStyle(.plain).testID("settings." + feature.rawValue)
    }

    private func handleWidgetEntry() {
        guard let feature = model.widgetEntryFeature else { return }
        model.widgetEntryFeature = nil
        accessWidget(feature)
    }

    private func accessWidget(_ feature: PremiumFeature) {
        model.requestAccess(feature, prompt: $preview, locked: { showPaywall = true }) { isPreview in
            if isPreview {
                var ends = model.state.widgetPreviewEnds ?? [:]
                let calendar = Calendar.current
                ends[feature.rawValue] = calendar.dateInterval(of: .day, for: model.now)?.end
                model.state.widgetPreviewEnds = ends
            }
            Task { @MainActor in widgetAcknowledged = true }
            return true
        }
    }

    private var paletteSection: some View {
        settingsSection(L.t("premium.theme")) {
            ForEach(Palette.allCases) { option in
                Button {
                    guard option != palette else { return }
                    if option == .slate {
                        model.state.palette = option.rawValue
                        model.persist()
                        return
                    }
                    model.requestAccess(.theme, prompt: $preview, locked: { showPaywall = true }) { isPreview in
                        model.state.palette = option.rawValue
                        if !isPreview { model.persist() }
                        return true
                    }
                } label: {
                    HStack {
                        Circle().fill(option.accent).frame(width: 26, height: 26)
                        Text(L.t("theme." + option.rawValue)).font(.subheadline.weight(.semibold))
                        Spacer()
                        if option == palette { Image(systemName: "checkmark").foregroundStyle(palette.accent) }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(option == palette ? .isSelected : [])
            }
        }
    }

    private var bookSection: some View {
        settingsSection(L.t("books.title")) {
            if let books = model.state.books {
                ForEach(books) { book in settingsRow(book.name, icon: "book.closed", tone: .mint) }
            }
            Button {
                if model.hasPro { bookName = ""; addingBook = true }
                else { showPaywall = true }
            } label: {
                settingsRow(L.t("books.add"), icon: "plus.rectangle.on.folder", tone: .mint)
            }.buttonStyle(.plain).testID("settings.addBook")
        }
    }

    private var categorySection: some View {
        settingsSection(L.t("settings.categories")) {
            ForEach(model.state.categories) { c in
                let mark = CategoryMark(c.id)
                Button {
                    if model.state.access(to: .renameCategory, hasPro: model.hasPro) == .locked { showPaywall = true }
                    else { renaming = c }
                } label: {
                    IconRow(title: c.title, icon: mark.icon, tone: mark.tone) {
                        Image(systemName: "pencil").foregroundStyle(Theme.muted).accessibilityHidden(true)
                    }
                }.buttonStyle(.plain).testID("category." + c.id)
            }
        }
    }

    private var purchaseSection: some View {
        settingsSection(L.t("settings.purchase")) {
            Text(L.t("settings.privacy")).font(.footnote).foregroundStyle(Theme.muted)
            Link(destination: Launch.placeholderURL) {
                settingsRow(L.t("settings.support"), icon: "questionmark.circle", tone: .blue)
            }.buttonStyle(.plain)
            ShareLink(item: Launch.storeURL) {
                settingsRow(L.t("settings.tell"), icon: "square.and.arrow.up", tone: .slate)
            }.buttonStyle(.plain)
            Link(destination: Self.feedbackURL) {
                settingsRow(L.t("settings.feedback"), icon: "envelope", tone: .mint)
            }.buttonStyle(.plain).testID("settings.feedback")
            Text("2522855586@qq.com").font(.footnote).foregroundStyle(Theme.muted).textSelection(.enabled)
        }
    }

    private static var feedbackURL: URL {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return URL(string: "mailto:2522855586@qq.com?subject=Warranty%20Tracker%20\(v)%20Feedback")!
    }

    private func settingsSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: title)
            VStack(alignment: .leading, spacing: 8, content: content)
                .frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }

    private func settingsRow(_ title: String, icon: String, tone: AccentTone) -> some View {
        IconRow(title: title, icon: icon, tone: tone) { EmptyView() }
    }

    private func export(pdf: Bool) {
        exportError = false
        model.requestAccess(pdf ? .pdf : .csv, prompt: $preview, locked: { showPaywall = true }) { _ in
            guard !model.state.items.isEmpty else { return false }
            let stamp = Day.today.iso
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Warranty-\(stamp).\(pdf ? "pdf" : "csv")")
            do {
                if pdf { try PDFExport.data(model.state, today: model.today).write(to: url, options: .atomic) }
                else { try Data(CSVExport.text(model.state).utf8).write(to: url, options: .atomic) }
                exportFile = ExportFile(url: url)
                return true
            } catch {
                exportError = true
                return false
            }
        }
    }
}

extension SettingsView {
    fileprivate func exportZip() {
        exportError = false
        model.requestAccess(.pdf, prompt: $preview, locked: { showPaywall = true }) { _ in
            guard !model.state.items.isEmpty else { return false }
            let fm = FileManager.default
            let stamp = Day.today.iso
            let folder = fm.temporaryDirectory.appendingPathComponent("Warranty-\(stamp)")
            do {
                try? fm.removeItem(at: folder)
                let photos = folder.appendingPathComponent("photos")
                try fm.createDirectory(at: photos, withIntermediateDirectories: true)
                try PDFExport.data(model.state, today: model.today).write(to: folder.appendingPathComponent("Warranty.pdf"))
                try Data(CSVExport.text(model.state).utf8).write(to: folder.appendingPathComponent("Warranty.csv"))
                for item in model.state.items {
                    for (index, name) in item.photos.enumerated() {
                        let safe = item.displayName.components(separatedBy: CharacterSet(charactersIn: "/:?*\"<>|\\")).joined(separator: "_")
                        let src = Store.imageURL(name)
                        guard fm.fileExists(atPath: src.path) else { continue }
                        try? fm.copyItem(at: src, to: photos.appendingPathComponent("\(safe)-\(index + 1)-\(name.prefix(4)).jpg"))
                    }
                }
                let zip = fm.temporaryDirectory.appendingPathComponent("Warranty-\(stamp).zip")
                try? fm.removeItem(at: zip)
                var coordError: NSError?
                var moveError: Error?
                NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordError) { tmp in
                    do { try fm.copyItem(at: tmp, to: zip) } catch { moveError = error }
                }
                if let e = coordError ?? moveError { throw e }
                exportFile = ExportFile(url: zip)
                return true
            } catch {
                exportError = true
                return false
            }
        }
    }
}

struct ExportFile: Identifiable { let url: URL; var id: String { url.path } }

struct CategoryNameView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var preview: PremiumPrompt?
    @State private var showPaywall = false
    var category: CategoryDef? = nil

    var body: some View {
        NavigationStack {
            Form {
                TextField(L.t("category.name"), text: $name)
                PrimaryButton(title: L.t("action.save"), id: "category.save", icon: "checkmark") {
                    model.requestAccess(category == nil ? .addCategory : .renameCategory, prompt: $preview,
                                        locked: { showPaywall = true }) { isPreview in
                        if let category { model.renameCategory(category.id, to: name, preview: isPreview) }
                        else { model.addCategory(name, preview: isPreview) }
                        dismiss()
                        return true
                    }
                }.disabled(name == category?.title || (category == nil && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            .navigationTitle(L.t(category == nil ? "category.add" : "category.rename"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L.t("action.cancel")) { dismiss() } }
            }
            .onAppear { name = category?.title ?? "" }
            .premiumPrompt($preview)
            .sheet(isPresented: $showPaywall) {
                PaywallView(store: model.purchases) { showPaywall = false }
            }
        }
    }
}

enum PDFExport {
    static func data(_ state: AppState, today: Day) -> Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            for item in state.sorted(on: today) {
                ctx.beginPage()
                var y: CGFloat = 48
                func line(_ s: String, _ size: CGFloat, _ weight: UIFont.Weight = .regular, color: UIColor = .black) {
                    let attr: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
                    let r = (s as NSString).boundingRect(with: CGSize(width: 516, height: 200), options: .usesLineFragmentOrigin, attributes: attr, context: nil)
                    (s as NSString).draw(with: CGRect(x: 48, y: y, width: 516, height: r.height), options: .usesLineFragmentOrigin, attributes: attr, context: nil)
                    y += r.height + 6
                }
                line(item.displayName, 22, .bold)
                line(state.category(item.category).title, 12, color: .darkGray)
                if let p = item.purchased, !item.isDocument { line(L.t("field.purchased") + ": " + p.iso, 12) }
                if !item.store.isEmpty { line(L.t("field.store") + ": " + item.store, 12) }
                if !item.price.isEmpty { line(L.t("field.price") + ": " + item.price, 12) }
                for d in item.deadlines { line(L.t("kind." + d.kind.rawValue) + ": " + d.day.iso, 12, .semibold) }
                for (k, v) in [("field.model", item.model), ("field.serial", item.serial), ("field.phone", item.phone), ("field.notes", item.notes)] where !v.isEmpty {
                    line(L.t(k) + ": " + v, 12)
                }
                y += 10
                for name in item.photos.prefix(2) {
                    guard let img = UIImage(contentsOfFile: Store.imageURL(name).path), y < 700 else { continue }
                    let maxH = 744 - y
                    let s = min(516 / img.size.width, maxH / img.size.height, 1)
                    let size = CGSize(width: img.size.width * s, height: img.size.height * s)
                    img.draw(in: CGRect(x: 48, y: y, width: size.width, height: size.height))
                    y += size.height + 10
                }
            }
        }
    }
}

struct PaywallView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.warrantyPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var store: StoreModel
    var welcome = false
    var close: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                    hero
                    VStack(alignment: .leading, spacing: 10) {
                        feature("unlimited", icon: "tray.full", tone: .mint)
                        feature("history", icon: "clock.arrow.circlepath", tone: .blue)
                        feature("insights", icon: "chart.bar.xaxis", tone: .amber)
                        feature("export", icon: "doc.richtext", tone: .blue)
                        feature("reminders", icon: "bell.badge", tone: .amber)
                        feature("widget", icon: "rectangle.grid.1x2", tone: .mint)
                        feature("theme", icon: "paintpalette", tone: .blue)
                        feature("books", icon: "books.vertical", tone: .mint)
                    }.card()
                    comparison
                    if welcome {
                        Button(L.t("pay.continueFree"), action: close)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .frame(maxWidth: 560).padding(Theme.pageInset)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { purchaseBar }
            .tint(palette.accent).background(Theme.background.ignoresSafeArea())
            .toolbarBackground(Theme.background, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: close) {
                        Label(L.t(welcome ? "pay.continueFree" : "action.close"), systemImage: "xmark.circle.fill")
                            .labelStyle(.iconOnly)
                            .font(.title2)
                            .frame(minWidth: 44, minHeight: 44)
                    }.testID("paywall.close")
                }
            }
            .task { await store.load() }
        }
    }

    private var hero: some View {
        HeroCard {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L.t("pay.title")).font(.largeTitle.bold()).foregroundStyle(palette.accent)
                        .accessibilityAddTraits(.isHeader)
                    Text(L.t("pay.hero")).font(.subheadline).foregroundStyle(Theme.muted)
                    if model.notice == WarrantyError.limit.message {
                        Text(WarrantyError.limit.message).font(.footnote.weight(.semibold)).foregroundStyle(Theme.dueText)
                    }
                    StatusPill(
                        title: model.state.entitlement.purchasedPro ? L.t("pay.owned") :
                            model.legacyDaysLeft > 0 ? L.f("premium.legacyRemaining", model.legacyDaysLeft) : L.t("pay.freeForever"),
                        tone: .mint
                    ).testID("paywall.status")
                }
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    Image("paywallHeroReceipt")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 82, height: 82)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: L.t("pay.compare"))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                    Text(L.t("pay.free")).fontWeight(.semibold)
                    Text(L.t("pay.premium")).fontWeight(.bold).foregroundStyle(palette.accent)
                }
                Divider()
                comparisonRow("premium.items", free: L.f("pay.cap", Launch.freeLimit), premium: L.t("pay.noCap"))
                comparisonRow("pay.history", free: L.t("pay.recent"), premium: L.t("premium.history"))
                comparisonRow("premium.reminders", free: L.t("pay.basic"), premium: L.t("pay.early"))
                comparisonRow("premium.widgets", free: L.t("widgets.small"), premium: L.t("pay.allWidgets"))
                comparisonRow("pay.export", free: "?", premium: "PDF / CSV / ZIP")
            }.font(.footnote)
        }.card()
    }

    private func comparisonRow(_ key: String, free: String, premium: String) -> some View {
        GridRow {
            Text(L.t(key)).fontWeight(.medium)
            Text(free).foregroundStyle(Theme.muted)
            Text(premium).foregroundStyle(palette.accent)
        }
    }

    private var purchaseBar: some View {
        VStack(spacing: 6) {
            if !model.state.entitlement.purchasedPro {
                if let product = store.pro {
                    PrimaryButton(title: L.f("pay.buy", product.displayPrice), id: "paywall.buy", icon: "lock.open") {
                        Task { await store.buy(product, update: model.applyPurchase) }
                    }.disabled(store.busy)
                } else if Launch.testing {
                    PrimaryButton(title: L.f("pay.buy", "US$3.99"), id: "paywall.buy", icon: "lock.open") {}.disabled(true)
                } else if store.loading {
                    ProgressView().frame(minHeight: 52)
                } else {
                    SecondaryButton(title: L.t("pay.load"), id: "paywall.load", icon: "arrow.clockwise") {
                        Task { await store.load() }
                    }.disabled(store.busy)
                }
                Text(L.t("pay.lifetime")).font(.footnote.weight(.semibold))
            }
            Text(L.t("pay.keep")).font(.caption).foregroundStyle(Theme.muted)
            Button { Task { await store.restore(model.applyPurchase) } } label: {
                Text(L.t("pay.restore")).font(.footnote.weight(.semibold)).frame(minHeight: 44)
            }.disabled(store.busy).testID("paywall.restore")
            if store.busy { ProgressView() }
            if let notice = store.notice {
                Text(notice).font(.footnote).foregroundStyle(Theme.muted).testID("paywall.notice")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 560)
        .padding(.horizontal, Theme.pageInset).padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Theme.paper.shadow(.drop(color: Theme.ink.opacity(0.08), radius: 12, y: -3)))
    }

    private func feature(_ key: String, icon: String, tone: AccentTone) -> some View {
        IconRow(title: L.t("pay." + key), subtitle: L.t("pay.benefit." + key), icon: icon, tone: tone) { EmptyView() }
    }
}
