import CoreGraphics
import Foundation

/// 2-D similarity `p ↦ a·p + t` with complex `a = scale·e^(iθ)`, in frame space centered on the
/// image, y down, one unit per frame height (resolution independent).
struct Similarity: Codable, Sendable, Equatable {
    var ar: Double
    var ai: Double
    var tx: Double
    var ty: Double

    static let identity = Similarity(ar: 1, ai: 0, tx: 0, ty: 0)

    init(ar: Double, ai: Double, tx: Double, ty: Double) {
        self.ar = ar
        self.ai = ai
        self.tx = tx
        self.ty = ty
    }

    init(_ p: Parameters) {
        let s = exp(p.logScale)
        self.init(ar: s * cos(p.angle), ai: s * sin(p.angle), tx: p.tx, ty: p.ty)
    }

    /// Additive parameterization used for path smoothing.
    struct Parameters: Sendable, Equatable {
        var tx: Double
        var ty: Double
        var angle: Double
        var logScale: Double

        static let zero = Parameters(tx: 0, ty: 0, angle: 0, logScale: 0)

        static func + (l: Parameters, r: Parameters) -> Parameters {
            .init(tx: l.tx + r.tx, ty: l.ty + r.ty, angle: l.angle + r.angle, logScale: l.logScale + r.logScale)
        }

        static func - (l: Parameters, r: Parameters) -> Parameters {
            .init(tx: l.tx - r.tx, ty: l.ty - r.ty, angle: l.angle - r.angle, logScale: l.logScale - r.logScale)
        }

        static func * (k: Double, p: Parameters) -> Parameters {
            .init(tx: k * p.tx, ty: k * p.ty, angle: k * p.angle, logScale: k * p.logScale)
        }
    }

    var scale: Double { (ar * ar + ai * ai).squareRoot() }
    var angle: Double { atan2(ai, ar) }
    var isFinite: Bool { ar.isFinite && ai.isFinite && tx.isFinite && ty.isFinite && scale > 0 }

    func apply(x: Double, y: Double) -> (x: Double, y: Double) {
        (ar * x - ai * y + tx, ai * x + ar * y + ty)
    }

    /// `self ∘ other`: apply `other` first.
    func composed(after other: Similarity) -> Similarity {
        let (x, y) = apply(x: other.tx, y: other.ty)
        return Similarity(ar: ar * other.ar - ai * other.ai, ai: ar * other.ai + ai * other.ar, tx: x, ty: y)
    }

    var inverse: Similarity {
        let n = ar * ar + ai * ai
        let ir = ar / n, ii = -ai / n
        return Similarity(ar: ir, ai: ii, tx: -(ir * tx - ii * ty), ty: -(ii * tx + ir * ty))
    }

    /// Core Image transform for a `width`×`height` pixel image (bottom-left origin).
    func ciTransform(width: CGFloat, height: CGFloat) -> CGAffineTransform {
        let toFrame = CGAffineTransform(a: 1 / height, b: 0, c: 0, d: -1 / height,
                                        tx: -width / height / 2, ty: 0.5)
        let warp = CGAffineTransform(a: ar, b: ai, c: -ai, d: ar, tx: tx, ty: ty)
        return toFrame.concatenating(warp).concatenating(toFrame.inverted())
    }
}
