import SwiftUI
import AVFoundation
import CoreTransferable
import UniformTypeIdentifiers
import UIKit

// v37 chat (same as the website and Android Chat37.kt): unread counts, disappearing messages,
// turn off chat, view-once videos.

/// Unread messages (number on the Matches tab), the chat rules, and live news of new messages.
@MainActor
final class Inbox: ObservableObject {
    static let shared = Inbox()
    @Published var unread = 0
    @Published var rules = ChatRules()
    /// Bumped when a new message arrives, so the Matches list reloads.
    @Published var tick = 0
    /// The chat on screen right now (it marks itself read).
    var openChat: String?
    private var stopper: (() async -> Void)?

    func refresh() async {
        if Api.uid == nil || AppState.shared.me == nil { unread = 0; return }
        unread = await Api.unread().messages
    }
    func start() async {
        if stopper != nil || Api.uid == nil || AppState.shared.me == nil { return }
        rules = await Api.chatRules()
        await refresh()
        stopper = await Api.inbox { m in
            let me = Api.uid
            if m.sender == me || m.matchId == Inbox.shared.openChat { return }
            Task { await Inbox.shared.refresh() }
            Inbox.shared.tick += 1
            let st = AppState.shared
            if !(st.root == .main && st.path.isEmpty && st.tab == .matches) { st.toast("New message. Open Matches to read it.") }
        }
    }
    func stop() async {
        let s = stopper; stopper = nil; unread = 0
        await s?()
    }
}

/// "Messages disappear 30 days after they are sent." (or kept, when the admin chose 0)
func keepNote(_ r: ChatRules) -> String {
    r.keepDays > 0 ? L("Messages disappear \(r.keepDays) days after they are sent. Photos and videos disappear once they are opened.")
        : L("Messages stay until one of you unmatches or closes their account.")
}

/// Under a message in its last 3 days: "Disappears in 2 days".
func leftNote(_ createdAt: String, _ r: ChatRules) -> String? {
    guard r.keepDays > 0, let t = parseDate(createdAt) else { return nil }
    let s = t.timeIntervalSince1970 + Double(r.keepDays) * 86400 - Date().timeIntervalSince1970
    let d = Int((s / 86400).rounded(.up))
    if d > 3 { return nil }
    return d <= 1 ? L("Disappears within a day") : L("Disappears in \(d) days")
}

/// A short line like "📸 View-once photo" from the server: translate it, other messages stay as written.
func isSnapLine(_ s: String) -> Bool { s == "📸 View-once photo" || s == "🎬 View-once video" }

/// The four plain lines shown before turning chat off.
func chatOffText(_ n: String) -> String {
    [L("You look offline to \(n)."), L("Your visits to their profile stay private."),
     L("Messages \(n) sends are held back until you turn chat on again."),
     L("\(n) is not told, and you stay matched. This is not a block: you can turn chat back on at any time from the ••• menu.")].joined(separator: "\n")
}

// MARK: - View-once videos

let videoMaxSeconds = 30.0
let videoMaxBytes = 30 * 1024 * 1024

/// A video picked from the photo library, copied to a temporary file.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { m in SentTransferredFile(m.url) } importing: { r in
            let ext = r.file.pathExtension.isEmpty ? "mov" : r.file.pathExtension
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(UUID().uuidString).\(ext)")
            try? FileManager.default.removeItem(at: dst)
            try FileManager.default.copyItem(at: r.file, to: dst)
            return PickedMovie(url: dst)
        }
    }
}
struct VideoPick: Identifiable { let id = UUID(); let url: URL }

/// Makes the clip small on the phone: 720p H.264 MP4 (plays on every phone and browser).
func shrinkVideo(_ src: URL) async throws -> URL {
    let asset = AVURLAsset(url: src)
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("snap-out-\(UUID().uuidString).mp4")
    guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720) else {
        throw ApiError(message: L("This video cannot be sent from this device."))
    }
    ex.outputURL = out
    ex.outputFileType = .mp4
    ex.shouldOptimizeForNetworkUse = true
    ex.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: videoMaxSeconds, preferredTimescale: 600))
    let box = ExportBox(ex)
    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in box.session.exportAsynchronously { c.resume() } }
    if box.session.status != .completed {
        try? FileManager.default.removeItem(at: out)
        throw ApiError(message: L("This video cannot be sent from this device."))
    }
    return out
}
/// Lets the export session cross into the completion handler.
private final class ExportBox: @unchecked Sendable { let session: AVAssetExportSession; init(_ s: AVAssetExportSession) { session = s } }

/// Before sending: plain rules (same as the website), then Send.
struct VideoSendSheet: View {
    let url: URL
    let to: String
    let send: (Data) async throws -> Void
    let close: () -> Void
    @State private var busy = false
    @State private var status = ""
    var body: some View {
        SheetFrame("Send a view-once video", confirm: busy ? "Sending…" : L("Send to") + " " + to, confirmEnabled: !busy, onConfirm: { go() }, close: { done() }) {
            ForEach(["Up to 30 seconds. It plays once, then it is deleted from our servers.",
                     "The iPhone cannot block screenshots. If one is taken, the sender is told in the chat.",
                     "Never send anything you would not want shared. Follow the community guidelines: no nudity or anything sent without consent.",
                     "Not opened within 7 days: it is deleted."], id: \.self) { Para("• " + L($0), verbatim: true) }
            if !status.isEmpty { Muted(status) }
        }
    }
    private func done() { try? FileManager.default.removeItem(at: url); close() }
    private func go() {
        busy = true
        Task {
            var tmp: URL?
            defer { if let tmp { try? FileManager.default.removeItem(at: tmp) } }
            do {
                let secs = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
                if secs > videoMaxSeconds + 0.5 {
                    AppState.shared.toast("That video is longer than 30 seconds. Trim it on your phone, then try again."); busy = false; return
                }
                status = "Making the video smaller for sending…"
                let small = try await shrinkVideo(url); tmp = small
                let data = try Data(contentsOf: small)
                if data.count > videoMaxBytes {
                    AppState.shared.toast("That video is too large to send from this device. Choose a shorter clip, or record at a lower quality."); busy = false; status = ""; return
                }
                status = "Sending…"
                try await send(data)
                AppState.shared.toast("View-once video sent"); done()
            } catch { AppState.shared.fail(error, "Video not sent"); status = "" }
            busy = false
        }
    }
}

/// Full screen, plays once to the end, my name across it; hidden while the screen is recorded;
/// a screenshot tells the sender. The file is deleted as soon as it closes.
struct VideoSnapViewer: View {
    let url: URL
    let path: String
    let snapId: Int64
    let from: String
    let report: () -> Void
    let close: () -> Void
    @State private var player: AVPlayer?
    @State private var local: URL?
    @State private var failed = false
    @State private var captured = UIScreen.main.isCaptured
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if captured {
                Muted("Screen recording is on, so this video is hidden.").padding(30)
            } else if failed {
                Muted("The video did not load. Check your connection.").padding(30)
            } else if let player {
                PlayerLayerView(player: player).ignoresSafeArea().accessibilityLabel(L("View-once video"))
                let stamp = AppState.shared.me?.displayName ?? ""
                VStack(spacing: 60) { ForEach(0..<6, id: \.self) { _ in Text(stamp + "   ·   " + stamp).font(Fonts.bold(18)).foregroundColor(.white.opacity(0.22)) } }
                    .rotationEffect(.degrees(-24)).allowsHitTesting(false).accessibilityHidden(true)
            } else {
                ProgressView().tint(.white)
            }
            VStack {
                HStack {
                    Text(from).font(Fonts.bold()).foregroundColor(.white)
                    Spacer()
                    Text(L("Tap anywhere to close")).font(Fonts.small()).foregroundColor(Color(white: 0.87))
                }.padding(16)
                Spacer()
                LinkButton("Report this video", color: .white) { report() }.padding(12)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { close() }
        .task {
            // The whole file first, so it plays smoothly and only once.
            do {
                let (tmp, _) = try await URLSession.shared.download(from: url)
                let f = FileManager.default.temporaryDirectory.appendingPathComponent("snap-in-\(UUID().uuidString).mp4")
                try FileManager.default.moveItem(at: tmp, to: f)
                local = f
                let p = AVPlayer(url: f)
                p.actionAtItemEnd = .pause
                player = p
                if !captured { p.play() }
            } catch { failed = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { n in
            if let item = n.object as? AVPlayerItem, item === player?.currentItem { close() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
            Task { await Api.snapScreenshot(snapId) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            captured = UIScreen.main.isCaptured
            if captured { player?.pause() } else { player?.play() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in close() }
        .onDisappear {
            player?.pause(); player = nil
            if let local { try? FileManager.default.removeItem(at: local) }
            let p = path
            Task { do { try await Api.snapDone(p) } catch { Api.logError("\(error)", "view-once file not deleted (sender's app will clean up)") } }
        }
    }
}

/// Plays without controls (no replay, no scrubbing).
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    final class V: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var pl: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> V { let v = V(); v.pl.player = player; v.pl.videoGravity = .resizeAspect; v.backgroundColor = .black; return v }
    func updateUIView(_ v: V, context: Context) { v.pl.player = player }
}
