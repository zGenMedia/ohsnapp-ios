import SwiftUI

/// Same default as the website and the database (share_face_on): on, but off in Quebec and for private profiles.
func shareFaceOn(_ p: MyProfile?) -> Bool { p?.shareFace ?? (p?.province != "QC" && !(p?.priv ?? false)) }

/// Invite screen: what a shared invite link looks like (photo in a circle + "<name> invited you"), with the switch.
struct LinkPreviewCard: View {
    @EnvironmentObject var state: AppState
    let code: String
    @State private var on = true
    @State private var fresh: Int = 0
    var body: some View {
        CardBox {
            Text(L("Your link preview")).font(Fonts.title()).foregroundColor(Brand.text)
            if on && !code.isEmpty, let url = URL(string: Config.siteURL + "share-img.php?c=" + code + (fresh > 0 ? "&fresh=1&t=\(fresh)" : "")) {
                AsyncImage(url: url) { ph in
                    if let img = ph.image { img.resizable().scaledToFill() } else { Rectangle().fill(Brand.text.opacity(0.06)) }
                }
                .frame(maxWidth: .infinity).aspectRatio(1200.0 / 630.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel(L("Preview of your invite link"))
                .id(fresh)
            }
            ToggleRow(title: "Show my main photo and name when my link is shared.",
                      detail: "WhatsApp, Facebook, Messages and other apps show it as a preview. Off: people see the general Oh Snapp picture.", isOn: on) { v in
                on = v
                Task {
                    do {
                        try await Api.updateSettings(["share_face": .bool(v)]); await state.reloadMe()
                        fresh = Int(Date().timeIntervalSince1970)
                        state.toast(v ? "Your photo shows on your link preview" : "Your link preview shows the general picture")
                    } catch { on = !v; state.fail(error, "Not saved") }
                }
            }
            Text(L("A change shows in new previews within a few minutes. Previews already sent stay as they are.")).font(Fonts.body(14)).foregroundColor(Brand.muted)
        }
        .task { on = shareFaceOn(state.me) }
    }
}
