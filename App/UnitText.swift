import Foundation

/// Metric unless someone picks imperial in Settings.
enum UnitText {
    static var imperial: Bool { get { UserDefaults.standard.string(forKey: UnitPrefs.systemKey) == "imperial" } set { UserDefaults.standard.set(newValue ? "imperial" : "metric", forKey: UnitPrefs.systemKey) } }
    static func height(_ cm: Double) -> String { if !imperial { return "\(Int(cm)) cm" }; let i = Int((cm / 2.54).rounded()); return "\(i / 12)′ \(i % 12)″" }
    static func weight(_ kg: Double) -> String { imperial ? "\(Int((kg * 2.20462).rounded())) lb" : "\(Int(kg.rounded())) kg" }
    static func length(_ cm: Double) -> String { imperial ? String(format: "%.1f″", cm / 2.54) : "\(Int(cm.rounded())) cm" }
    static func far(_ m: Double) -> String { let v = m / (imperial ? 1609.344 : 1000); return String(format: v < 99.95 ? "%.2f" : "%.0f", v) }
    static var farShort: String { imperial ? "mi" : "km" }
    static var farName: String { imperial ? "Miles" : "Kilometres" }
    static func pace(_ perKm: Double?) -> String { let s = perKm.map { imperial ? $0 * 1.609344 : $0 }; return s.map { $0 < 3600 ? "\(Int($0) / 60):" + String(format: "%02d", Int($0) % 60) : "–" } ?? "–" }
    static var paceName: String { imperial ? "Per mile" : "Per kilometre" }
    static func speed(_ ms: Double) -> String { String(format: "%.1f", ms * (imperial ? 2.236936 : 3.6)) }
    static var speedName: String { imperial ? "Miles per hour" : "Km per hour" }
    static func temperature(_ d: Double) -> Double { imperial ? d * 1.8 : d }
    static var temperatureName: String { imperial ? "°F" : "°C" }
}
