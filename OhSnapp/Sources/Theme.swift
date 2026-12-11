import SwiftUI
import Supabase
import UIKit

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// Oh Snapp colours (same as the website and the Android app).
enum Brand {
    static let bg = Color(hex: 0x0C0911)
    static let card = Color(hex: 0x1A1420)
    static let card2 = Color(hex: 0x241B2B)
    static let line = Color(hex: 0x3A2E42)
    static let pink = Color(hex: 0xFF4F8B)
    /// Pink for filled buttons and chips with white text on them (white on pink is too faint: 3.1:1; on this 4.8:1).
    static let pinkFill = Color(hex: 0xD6246E)
    static let cherry = Color(hex: 0xE3262F)
    static let text = Color(hex: 0xF7F1F5)
    static let muted = Color(hex: 0xC9B9C4)
    static let good = Color(hex: 0x7BE0A8)
    static let warn = Color(hex: 0xFFC24B)
    static let error = Color(hex: 0xFF7A7A)
    static let gradient = LinearGradient(colors: [cherry, pink], startPoint: .leading, endPoint: .trailing)
}

/// Unbounded for headings, DM Sans for everything else; all grow with the phone's text size setting.
enum Fonts {
    static func display(_ size: CGFloat) -> Font { .custom("Unbounded-ExtraBold", size: size, relativeTo: .largeTitle) }
    static func headline(_ size: CGFloat = 22) -> Font { .custom("Unbounded-ExtraBold", size: size, relativeTo: .title2) }
    static func title(_ size: CGFloat = 16) -> Font { .custom("Unbounded-SemiBold", size: size, relativeTo: .headline) }
    static func body(_ size: CGFloat = 16) -> Font { .custom("DMSans-Regular", size: size, relativeTo: .body) }
    static func medium(_ size: CGFloat = 16) -> Font { .custom("DMSans-Medium", size: size, relativeTo: .body) }
    static func bold(_ size: CGFloat = 16) -> Font { .custom("DMSans-Bold", size: size, relativeTo: .body) }
    static func small(_ size: CGFloat = 14) -> Font { .custom("DMSans-Regular", size: size, relativeTo: .footnote) }
    static func smallBold(_ size: CGFloat = 14) -> Font { .custom("DMSans-Bold", size: size, relativeTo: .footnote) }
}

// MARK: - Text pieces (every English text goes through L(), so French fills the same slot)

struct Title: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(L(text)).font(Fonts.headline()).foregroundColor(Brand.text).fixedSize(horizontal: false, vertical: true) }
}

struct Muted: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(L(text)).font(Fonts.body()).foregroundColor(Brand.muted).fixedSize(horizontal: false, vertical: true) }
}

/// Plain body text in the app's colour. Translated unless verbatim (members' own words).
struct Para: View {
    let text: String
    var verbatim = false
    var font: Font = Fonts.body()
    var color: Color = Brand.text
    init(_ t: String, verbatim: Bool = false, font: Font = Fonts.body(), color: Color = Brand.text) {
        text = t; self.verbatim = verbatim; self.font = font; self.color = color
    }
    var body: some View { Text(verbatim ? text : L(text)).font(font).foregroundColor(color).fixedSize(horizontal: false, vertical: true) }
}

struct SectionTitle: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(L(text)).font(Fonts.title()).foregroundColor(Brand.text).padding(.top, 10).fixedSize(horizontal: false, vertical: true) }
}

/// A section heading with a pink line under it, so each part of a list is easy to spot (Matches).
struct SectionLine: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L(text)).font(Fonts.title()).foregroundColor(Brand.text)
            Rectangle().fill(Brand.pink.opacity(0.55)).frame(height: 2)
        }.padding(.top, 14)
    }
}

struct FieldLabel: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(L(text)).font(Fonts.bold()).foregroundColor(Brand.text) }
}

// MARK: - Buttons

struct BigButton: View {
    let text: String
    var enabled = true
    let action: () -> Void
    init(_ t: String, enabled: Bool = true, action: @escaping () -> Void) { text = t; self.enabled = enabled; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(L(text)).font(Fonts.bold()).foregroundColor(.white).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 54).padding(.horizontal, 12)
                .background(Capsule().fill(enabled ? Brand.pinkFill : Brand.line))
        }
        .buttonStyle(.plain).disabled(!enabled)
    }
}

struct SoftButton: View {
    let text: String
    var enabled = true
    var full = false
    let action: () -> Void
    init(_ t: String, enabled: Bool = true, full: Bool = false, action: @escaping () -> Void) {
        text = t; self.enabled = enabled; self.full = full; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(L(text)).font(Fonts.bold()).foregroundColor(enabled ? Brand.text : Brand.muted).multilineTextAlignment(.center)
                .padding(.horizontal, 18).frame(maxWidth: full ? .infinity : nil, minHeight: 48)
                .overlay(Capsule().stroke(Brand.line, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(!enabled)
    }
}

/// A text-only button (links, small actions).
struct LinkButton: View {
    let text: String
    var color: Color = Brand.pink
    let action: () -> Void
    init(_ t: String, color: Color = Brand.pink, action: @escaping () -> Void) { text = t; self.color = color; self.action = action }
    var body: some View {
        Button(action: action) { Text(L(text)).font(Fonts.bold()).foregroundColor(color).multilineTextAlignment(.leading).frame(minHeight: 44) }
            .buttonStyle(.plain)
    }
}

struct BackButton: View {
    var body: some View { LinkButton("‹ Back", color: Brand.muted) { AppState.shared.back() } }
}

// MARK: - Boxes

struct CardBox<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20).fill(Brand.card))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Brand.line, lineWidth: 1))
    }
}

// MARK: - Inputs

struct Field: View {
    let label: String
    @Binding var text: String
    var hint: String? = nil
    var error: String? = nil
    var secure = false
    var keyboard: UIKeyboardType = .default
    var maxLen = 200
    var multiline = false
    var minLines = 1
    var contentType: UITextContentType? = nil
    @State private var reveal = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L(label)).font(Fonts.medium(14)).foregroundColor(Brand.muted)
            HStack {
                Group {
                    if secure && !reveal {
                        SecureField("", text: limited)
                    } else if multiline {
                        TextField("", text: limited, axis: .vertical).lineLimit(minLines...12)
                    } else {
                        TextField("", text: limited)
                    }
                }
                .font(Fonts.body(17)).foregroundColor(Brand.text)
                .keyboardType(keyboard)
                .textContentType(contentType)
                .textInputAutocapitalization(keyboard == .emailAddress || secure || keyboard == .URL ? .never : .sentences)
                .autocorrectionDisabled(keyboard == .emailAddress || secure || keyboard == .URL)
                .accessibilityLabel(L(label))
                if secure {
                    Button(L(reveal ? "Hide" : "Show")) { reveal.toggle() }.font(Fonts.bold(14)).foregroundColor(Brand.pink)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 14).fill(Brand.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(error != nil ? Brand.error : Brand.line, lineWidth: 1))
            if let e = error { Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error).fixedSize(horizontal: false, vertical: true) }
            else if let h = hint { Text(L(h)).font(Fonts.small()).foregroundColor(Brand.muted).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private var limited: Binding<String> {
        Binding(get: { text }, set: { v in text = String(v.prefix(maxLen)) })
    }
}

struct Chip: View {
    let text: String
    var selected = false
    var verbatim = false
    var full = false
    var action: (() -> Void)? = nil
    init(_ t: String, selected: Bool = false, verbatim: Bool = false, full: Bool = false, action: (() -> Void)? = nil) {
        text = t; self.selected = selected; self.verbatim = verbatim; self.full = full; self.action = action
    }
    var body: some View {
        let label = Text(verbatim ? text : L(text))
            .font(selected ? Fonts.bold() : Fonts.medium())
            .foregroundColor(selected ? .white : Brand.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .frame(maxWidth: full ? .infinity : nil, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 22).fill(selected ? Brand.pinkFill : Brand.card))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(selected ? Brand.pinkFill : Brand.line, lineWidth: 1))
        if let action {
            Button(action: action) { label }.buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
        } else { label }
    }
}

/// Chips that wrap onto new lines.
struct ChoiceChips: View {
    let options: Pairs
    let selected: Set<String>
    var error: String? = nil
    let toggle: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FlowLayout(spacing: 8) {
                ForEach(options.items, id: \.0) { k, v in Chip(v, selected: selected.contains(k)) { toggle(k) } }
            }
            if let e = error { Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
        }
    }
}

struct CheckRow<Content: View>: View {
    @Binding var checked: Bool
    var error = false
    let content: Content
    init(_ checked: Binding<Bool>, error: Bool = false, @ViewBuilder content: () -> Content) {
        _checked = checked; self.error = error; self.content = content()
    }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .font(.system(size: 24)).foregroundColor(checked ? Brand.pink : Brand.muted)
                .padding(.top, 1)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .contentShape(Rectangle())
        .onTapGesture { checked.toggle() }
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(error ? Brand.error : .clear, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(L(checked ? "On" : "Off"))
    }
}

/// A field that opens a list to pick from (one tap).
struct PickField: View {
    let label: String
    let options: [(String, String)]
    let value: String?
    var error: String? = nil
    var emptyText = "Choose…"
    var verbatimOptions = false
    let pick: (String?) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L(label)).font(Fonts.medium(14)).foregroundColor(Brand.muted)
            Menu {
                ForEach(options, id: \.0) { k, v in
                    Button { pick(k) } label: {
                        if k == value { Label(verbatimOptions ? v : L(v), systemImage: "checkmark") } else { Text(verbatimOptions ? v : L(v)) }
                    }
                }
            } label: {
                HStack {
                    let shown = options.first { $0.0 == value }?.1
                    Text(shown.map { verbatimOptions ? $0 : L($0) } ?? L(emptyText))
                        .font(Fonts.body(17)).foregroundColor(shown == nil ? Brand.muted : Brand.text)
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").foregroundColor(Brand.muted)
                }
                .padding(.horizontal, 14).padding(.vertical, 13)
                .background(RoundedRectangle(cornerRadius: 14).fill(Brand.card))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(error != nil ? Brand.error : Brand.line, lineWidth: 1))
            }
            .accessibilityLabel(L(label))
            if let e = error { Text(L(e)).font(Fonts.body()).foregroundColor(Brand.error) }
        }
    }
}

struct ToggleRow: View {
    let title: String
    let detail: String
    let isOn: Bool
    var enabled = true
    let change: (Bool) -> Void
    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { change($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L(title)).font(Fonts.bold()).foregroundColor(Brand.text)
                Muted(detail)
            }
        }
        .tint(Brand.pinkFill).disabled(!enabled)
    }
}

// MARK: - Pictures

/// A member photo that fills its frame. When it has to be cropped, the top is kept, so heads are never cut off.
struct RemoteImage: View {
    let url: String?
    var fit = false
    var body: some View {
        GeometryReader { g in
            if let u = url, !u.hasPrefix("data:"), let link = URL(string: u) {
                AsyncImage(url: link, transaction: Transaction(animation: .easeIn(duration: 0.15))) { phase in
                    switch phase {
                    case .success(let img):
                        if fit { img.resizable().scaledToFit().frame(width: g.size.width, height: g.size.height) }
                        else { img.resizable().scaledToFill().frame(width: g.size.width, height: g.size.height, alignment: .top).clipped() }
                    case .failure: Rectangle().fill(Brand.gradient)
                    default: Rectangle().fill(Brand.card2)
                    }
                }
            } else {
                Rectangle().fill(Brand.gradient)
            }
        }
    }
}

struct Avatar: View {
    let url: String?
    var size: CGFloat = 52
    var body: some View {
        RemoteImage(url: url).frame(width: size, height: size).clipShape(SwiftUI.Circle())
            .accessibilityHidden(true)
    }
}

/// Small "Demo" tag for admin-only demo profiles, matching the website.
struct DemoTag: View {
    var body: some View {
        Text(L("Demo")).font(Fonts.smallBold(12)).foregroundColor(Brand.bg)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6).fill(Brand.warn))
    }
}

struct VerifiedTag: View {
    var body: some View { Text(L("✓ Verified")).font(Fonts.smallBold()).foregroundColor(Brand.good) }
}

// MARK: - Loading placeholders (grey shapes that gently pulse, so a screen never looks empty)

struct SkelBox: View {
    var height: CGFloat? = nil
    var widthFraction: CGFloat = 1
    @State private var dim = false
    var body: some View {
        GeometryReader { g in
            RoundedRectangle(cornerRadius: 14).fill(Brand.card2).opacity(dim ? 0.35 : 0.8)
                .frame(width: g.size.width * widthFraction)
        }
        .frame(height: height)
        .onAppear { withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true } }
        .accessibilityLabel(L("Loading"))
    }
}

/// A list of rows (photo circle + two text lines) while Matches or the Lounge load.
struct SkeletonRows: View {
    var n = 4
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SkelBox(height: 22, widthFraction: 0.5)
            ForEach(0..<n, id: \.self) { _ in
                HStack(spacing: 12) {
                    SkelBox(height: 56).frame(width: 56)
                    VStack(spacing: 8) { SkelBox(height: 16, widthFraction: 0.45); SkelBox(height: 14, widthFraction: 0.8) }
                }
            }
        }.padding(.top, 16)
    }
}

/// A profile card shape while Discover loads.
struct SkeletonCard: View {
    var body: some View {
        VStack(spacing: 12) {
            SkelBox()
            SkelBox(height: 24, widthFraction: 0.55)
            SkelBox(height: 16, widthFraction: 0.8)
        }
    }
}

// MARK: - Layout

/// Lays children out left to right, wrapping onto new lines (chips, tags).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: maxW, height: nil))
            if x > 0 && x + s.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); widest = max(widest, min(x - spacing, maxW))
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX && x + s.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(s.width, bounds.width), height: s.height))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

/// A sheet with a title, a scrolling body and Cancel / confirm buttons (Filters, Report, Passport...).
struct SheetFrame<Content: View>: View {
    let title: String
    var titleVerbatim = false
    var confirm: String? = nil
    var confirmEnabled = true
    var cancel = "Cancel"
    var onConfirm: (() -> Void)? = nil
    let close: () -> Void
    let content: Content
    init(_ title: String, titleVerbatim: Bool = false, confirm: String? = nil, confirmEnabled: Bool = true, cancel: String = "Cancel",
         onConfirm: (() -> Void)? = nil, close: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title; self.titleVerbatim = titleVerbatim; self.confirm = confirm; self.confirmEnabled = confirmEnabled
        self.cancel = cancel; self.onConfirm = onConfirm; self.close = close; self.content = content()
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(titleVerbatim ? title : L(title)).font(Fonts.title(18)).foregroundColor(Brand.text)
                Spacer()
                Button { close() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundColor(Brand.muted).frame(width: 44, height: 44) }
                    .accessibilityLabel(L("Close"))
            }
            .padding(.horizontal, 20).padding(.top, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content }.padding(20)
            }
            HStack(spacing: 10) {
                SoftButton(cancel, full: true) { close() }
                if let c = confirm, let on = onConfirm { BigButton(c, enabled: confirmEnabled) { on() } }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Brand.card.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}
