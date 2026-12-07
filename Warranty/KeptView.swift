import SwiftUI
import UIKit

struct KeptCard: View {
    @EnvironmentObject private var model: AppModel
    let item: Item
    @Binding var zoom: String?
    @State private var editing = false

    private var place: String? {
        let t = item.keptAt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: L.t("kept.title"))
            if place == nil && item.keptPhoto == nil {
                Button { editing = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "archivebox")
                            .font(.title2).foregroundStyle(Theme.dueText)
                            .frame(width: 44, height: 44)
                            .background(Theme.due.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L.t("kept.add")).font(.headline).foregroundStyle(Theme.ink)
                            Text(L.t("kept.empty")).font(.footnote).foregroundStyle(Theme.muted)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                    }
                    .card()
                }
                .buttonStyle(.plain).testID("kept.add")
            } else {
                HStack(alignment: .center, spacing: 12) {
                    if let photo = item.keptPhoto {
                        Button { zoom = photo } label: {
                            Thumb(name: photo).frame(width: 84, height: 84)
                        }
                        .buttonStyle(.plain).accessibilityLabel(L.t("kept.photo")).testID("kept.photo")
                    } else {
                        Image(systemName: "archivebox.fill")
                            .font(.title2).foregroundStyle(Theme.mint)
                            .frame(width: 44, height: 44)
                            .background(Theme.mint.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
                    }
                    Text(place ?? L.t("kept.photo"))
                        .font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .testID("kept.place")
                    Spacer(minLength: 0)
                    Button(L.t("kept.change")) { editing = true }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(minWidth: 44, minHeight: 44).testID("kept.change")
                }
                .card()
            }
        }
        .sheet(isPresented: $editing) {
            KeptSheet(id: item.id).presentationDetents([.medium, .large])
        }
    }
}

struct KeptSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var text = ""
    @State private var camera = false
    @FocusState private var typing: Bool

    static let presets = ["drawer", "folder", "box", "wallet", "binder", "safe", "manual"]

    private var item: Item? { model.item(id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    FlowChips(items: Self.presets.map { L.t("kept.p." + $0) }, selected: item?.keptAt) { pick in
                        save(place: pick); dismiss()
                    }
                    HStack(spacing: 8) {
                        TextField(L.t("kept.custom"), text: $text)
                            .focused($typing).submitLabel(.done)
                            .onSubmit { save(place: text); dismiss() }
                            .padding(12)
                            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line) }
                            .testID("kept.text")
                    }
                    Button { camera = true } label: {
                        Label(item?.keptPhoto == nil ? L.t("kept.photo") : L.t("kept.retake"), systemImage: "camera")
                            .secondaryControl()
                    }
                    .buttonStyle(.plain).testID("kept.camera")
                    if let photo = item?.keptPhoto {
                        HStack(spacing: 12) {
                            Thumb(name: photo).frame(width: 64, height: 64)
                            Button(L.t("kept.removePhoto"), role: .destructive) { setPhoto(nil) }
                                .frame(minHeight: 44).testID("kept.removePhoto")
                        }
                    }
                    if item?.keptAt != nil || item?.keptPhoto != nil {
                        Button(L.t("kept.clear"), role: .destructive) {
                            setPhoto(nil); save(place: ""); dismiss()
                        }
                        .frame(minHeight: 44).testID("kept.clear")
                    }
                    Label(L.t("kept.private"), systemImage: "lock")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                .padding(Theme.pageInset)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L.t("kept.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.t("action.done")) {
                        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { save(place: text) }
                        dismiss()
                    }
                    .fontWeight(.bold).testID("kept.done")
                }
            }
            .onAppear {
                let current = item?.keptAt ?? ""
                text = Self.presets.map { L.t("kept.p." + $0) }.contains(current) ? "" : current
            }
            .fullScreenCover(isPresented: $camera) {
                SpotCamera { image in
                    camera = false
                    if let image, let jpg = image.jpegForReceipt(), let name = try? Store.writeImage(jpg) { setPhoto(name) }
                }
                .ignoresSafeArea()
            }
        }
    }

    private func save(place: String) {
        guard var item else { return }
        let t = place.trimmingCharacters(in: .whitespacesAndNewlines)
        item.keptAt = t.isEmpty ? nil : t
        model.update(item)
    }

    private func setPhoto(_ name: String?) {
        guard var item else { return }
        if let old = item.keptPhoto, old != name { Store.removeImages([old]) }
        item.keptPhoto = name
        model.update(item)
    }
}

private struct FlowChips: View {
    let items: [String]
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        ChipLayout(spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, title in
                let on = title == selected
                Button { pick(title) } label: {
                    Text(title).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .foregroundStyle(on ? Color.white : Theme.ink)
                        .background(on ? Theme.accent : Theme.paper, in: Capsule())
                        .overlay { Capsule().strokeBorder(on ? Theme.accent : Theme.line) }
                }
                .buttonStyle(.plain).testID("kept.preset.\(index)")
            }
        }
    }
}

private struct ChipLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing; row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; row = max(row, s.height)
        }
    }
}

private struct SpotCamera: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
