import Foundation

/// Noop+: white or dark text for a picture laid on someone's photo, and the one even veil over the photo that lets it be read:
/// black under white text, white under dark text. Brightness is linear light, 0 black to 1 white, sampled where the text sits.
/// The veil is as light as the photo allows, within bounds, so the photo still looks like itself; a busy photo gets more of it.
public enum PosterInk {
    /// The dark text's own brightness (0x0C0E12).
    static let night = 0.0043
    /// White text: the brightest tenth of the photo is veiled down to this. Dark text: the darkest tenth up to `lift`.
    static let dim = 0.16, lift = 0.3
    /// A photo can be dark enough for white text and still hard to read on: lights at night, sun on water, gravel are as fine as
    /// the letters. Neighbouring samples that differ by less than `calm` on average (in square-root light, about as the eye
    /// weighs it) leave the veil alone; from `restless` on it gets the most veil allowed.
    static let calm = 0.012, restless = 0.024
    public static let lightVeil = 0.1...0.42, darkVeil = 0.12...0.3

    /// Contrast of two brightnesses, as WCAG counts it: 1 (none) to 21.
    static func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    /// The brightness that `share` of the samples are at or under.
    static func at(_ l: [Double], _ share: Double) -> Double {
        guard !l.isEmpty else { return 0 }
        let s = l.sorted(); return s[min(s.count - 1, max(0, Int((Double(s.count - 1) * share).rounded())))]
    }

    /// How busy the photo is at the size of the letters, 0 (calm) to 1. `l` is rows of `across` samples, a point of the picture apart.
    public static func busy(_ l: [Double], across w: Int) -> Double {
        guard w > 1, l.count >= w else { return 0 }
        var sum = 0.0, n = 0.0
        for i in 1..<l.count where i % w != 0 { sum += abs(l[i].squareRoot() - l[i - 1].squareRoot()); n += 1 }
        return min(1, max(0, (sum / max(1, n) - calm) / (restless - calm)))
    }

    /// How much black goes over the photo under white text.
    public static func veil(light l: [Double], busy: Double = 0) -> Double {
        let top = at(l, 0.9), r = lightVeil
        return min(r.upperBound, max(r.lowerBound, top > 0 ? 1 - dim / top : 0, r.lowerBound + (r.upperBound - r.lowerBound) * busy))
    }

    /// How much white goes over the photo under dark text.
    public static func veil(dark l: [Double], busy: Double = 0) -> Double {
        let low = at(l, 0.1), r = darkVeil
        return min(r.upperBound, max(r.lowerBound, low < 1 ? (lift - low) / (1 - low) : 0, r.lowerBound + (r.upperBound - r.lowerBound) * busy))
    }

    /// How well each text stands out once it has its veil, on the hardest fifth of the photo.
    public static func contrasts(_ l: [Double], busy: Double = 0) -> (white: Double, dark: Double) {
        let v = veil(light: l, busy: busy), d = veil(dark: l, busy: busy)
        return (at(l.map { contrast(1, $0 * (1 - v)) }, 0.2), at(l.map { contrast(night, $0 * (1 - d) + d) }, 0.2))
    }

    /// White text while it stands out enough for large text (3 to 1) once veiled, on the hardest fifth of the photo; else the one
    /// that stands out more. White first: darkening a photo looks like evening, lightening it looks like fog.
    public static func light(_ l: [Double], busy: Double = 0) -> Bool {
        guard !l.isEmpty else { return true }
        let c = contrasts(l, busy: busy); return c.white >= enough || c.white >= c.dark
    }
    static let enough = 3.0
}
