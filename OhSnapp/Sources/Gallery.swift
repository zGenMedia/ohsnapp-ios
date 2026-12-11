import SwiftUI

/// Member photos that cycle, matching the website (wireGallery in app.js) and the Android app:
/// < > buttons, a row of dots (current one pink and longer, each tappable), tap the left or right side to go
/// back or forward. swipe = true also lets a sideways swipe change photo (profile views only; in Discover a
/// swipe means interested / not interested). dotsOnTop puts the dots at the top, for cards whose text covers the
/// bottom. onTap (full profile): a tap opens the photo full screen instead, and an "Enlarge photo" button shows.
struct PhotoGallery: View {
    let photos: [String]
    let name: String
    var swipe = false
    var dotsOnTop = false
    var tapZoneHeight: CGFloat = 1
    var onTap: ((Int) -> Void)? = nil
    @State private var i = 0

    private var n: Int { photos.count }
    private func go(_ d: Int) { if n > 1 { withAnimation(.easeInOut(duration: 0.15)) { i = (i + d + n) % n } } }

    var body: some View {
        ZStack {
            if n == 0 {
                Rectangle().fill(Brand.gradient)
            } else {
                RemoteImage(url: photos[min(i, n - 1)])
                    .accessibilityLabel(L("Photo \(min(i, n - 1) + 1) of \(n) of \(name)"))
                if let onTap {
                    Color.clear.contentShape(Rectangle()).onTapGesture { onTap(i) }
                        .accessibilityHidden(true)
                    VStack { HStack { Spacer(); GalleryArrow(icon: "arrow.up.left.and.arrow.down.right", label: "Enlarge photo") { onTap(i) } }; Spacer() }.padding(10)
                }
                if n > 1 {
                    if onTap == nil {
                        GeometryReader { g in
                            HStack(spacing: 0) {
                                Color.clear.contentShape(Rectangle()).onTapGesture { go(-1) }.accessibilityHidden(true)
                                Color.clear.contentShape(Rectangle()).onTapGesture { go(1) }.accessibilityHidden(true)
                            }
                            .frame(height: g.size.height * tapZoneHeight)
                        }
                    }
                    HStack {
                        GalleryArrow(icon: "chevron.left", label: "Previous photo") { go(-1) }
                        Spacer()
                        GalleryArrow(icon: "chevron.right", label: "Next photo") { go(1) }
                    }
                    .padding(8)
                    VStack {
                        if !dotsOnTop { Spacer() }
                        HStack(spacing: 6) {
                            ForEach(0..<n, id: \.self) { k in
                                Button { withAnimation { i = k } } label: {
                                    Capsule().fill(k == i ? Brand.pink : Color.white.opacity(0.7)).frame(width: k == i ? 22 : 8, height: 8)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L("Show photo \(k + 1) of \(n)"))
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(Brand.bg.opacity(0.4)))
                        .padding(12)
                        if dotsOnTop { Spacer() }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            if v.translation.width < -80 { go(1) } else if v.translation.width > 80 { go(-1) }
        }, including: swipe && n > 1 ? .all : .subviews)
        .onChange(of: photos) { _ in i = 0 }
    }
}

struct GalleryArrow: View {
    let icon: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                .frame(width: 38, height: 38).background(SwiftUI.Circle().fill(Brand.bg.opacity(0.6)))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L(label))
    }
}
