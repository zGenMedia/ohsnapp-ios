import UIKit
import Vision

/// Main (cover) photo, same as the website and Android: find the face on the phone (Apple Vision, nothing is sent
/// anywhere) and crop the photo to a 4:5 frame around the person, the face in the top part with room above the hair.
/// The frame only ever moves toward the top of the photo, never into the head (Jay's rule). No face = we ask for one.
struct CoverResult { let face: Bool?; let jpeg: Data? }

/// Same frame as coverBox() on the website. x, y = middle of the face, s = face size, in pixels (top-left origin).
func coverBox(w: CGFloat, h: CGFloat, x: CGFloat, y: CGFloat, s: CGFloat) -> CGRect {
    let r: CGFloat = 4.0 / 5.0
    var cw = min(w, h * r, max(s * 4.6, 360))
    cw = max(cw, min(w, h * r, s * 2.6))
    let ch = cw / r
    let left = max(0, min(w - cw, x - cw / 2)), top = max(0, min(h - ch, y - s * 1.15 - ch * 0.08))
    return CGRect(x: left.rounded(), y: top.rounded(), width: min(w, cw.rounded()), height: min(h, ch.rounded()))
}

/// jpeg = the photo already shrunk and drawn upright (shrinkPhoto).
func prepCover(_ jpeg: Data) async -> CoverResult {
    await Task.detached(priority: .userInitiated) { () -> CoverResult in
        guard let img = UIImage(data: jpeg)?.cgImage else { return CoverResult(face: nil, jpeg: jpeg) }
        let req = VNDetectFaceRectanglesRequest()
        do { try VNImageRequestHandler(cgImage: img, orientation: .up).perform([req]) } catch { return CoverResult(face: nil, jpeg: jpeg) }
        let W = CGFloat(img.width), H = CGFloat(img.height)
        // The biggest face is the person the photo is about. Vision's boxes are 0...1 with the origin at the bottom left.
        guard let f = (req.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width }) else { return CoverResult(face: false, jpeg: nil) }
        let b = f.boundingBox
        let s = max(b.width * W, b.height * H), x = b.midX * W, y = (1 - b.midY) * H
        let box = coverBox(w: W, h: H, x: x, y: y, s: s)
        if box.width >= W * 0.97 && box.height >= H * 0.97 { return CoverResult(face: true, jpeg: jpeg) } // already framed
        guard let cut = img.cropping(to: box), let out = UIImage(cgImage: cut).jpegData(compressionQuality: 0.9) else { return CoverResult(face: nil, jpeg: jpeg) }
        return CoverResult(face: true, jpeg: out)
    }.value
}

/// A photo already uploaded (it became the main one): download it and check it the same way.
func prepCoverUrl(_ url: String) async -> CoverResult? {
    guard let u = URL(string: url), let got = try? await URLSession.shared.data(from: u) else { return nil }
    return await prepCover(got.0)
}
