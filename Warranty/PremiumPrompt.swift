import SwiftUI

struct PremiumPrompt {
    var use: () -> Void
}

extension View {
    func premiumPrompt(_ prompt: Binding<PremiumPrompt?>) -> some View {
        alert(
            L.t("premium.preview"),
            isPresented: Binding(get: { prompt.wrappedValue != nil }, set: { if !$0 { prompt.wrappedValue = nil } }),
            presenting: prompt.wrappedValue
        ) { request in
            Button(L.t("premium.previewGo")) { request.use() }.testID("premium.previewGo")
            Button(L.t("action.cancel"), role: .cancel) {}
        }
    }
}
