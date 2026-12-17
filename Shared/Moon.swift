import Foundation

/// The moon as it stands on a day, for the Sleep page and the sleep widget.
struct Moon {
    /// How far through its cycle: 0 new, π full, 2π new again.
    let age: Double
    init(_ date: Date) {
        age = (Calendar.current.startOfDay(for: date).timeIntervalSince1970 / 86_400 - 10962.76).truncatingRemainder(dividingBy: 29.530588) / 29.530588 * 2 * .pi
    }
    /// Whether sunlight falls on this place of the disc. Both from -1 to 1, `u` to the right.
    func lit(_ u: Double, _ v: Double) -> Bool {
        let e = (1 - v * v).squareRoot()
        return age < .pi ? u > e * cos(age) : u < -e * cos(age)
    }
}
