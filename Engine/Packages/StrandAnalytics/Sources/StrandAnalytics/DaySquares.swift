import Foundation

/// Noop+: a map of small squares, one a day, like GitHub's for commits. Weeks are columns with the newest at the right,
/// rows go Monday (top) to Sunday. Day keys are "yyyy-MM-dd", counted with `ActivityHeatmap`'s calendar arithmetic.
public enum DaySquares {
    /// The day keys of each column, Monday first. The last column is the week of `last`; its days after `last` are nil.
    public static func columns(last: String, weeks: Int) -> [[String?]] {
        guard let e = ActivityHeatmap.epochDay(last), weeks > 0 else { return [] }
        let first = e - ActivityHeatmap.mondayFirstWeekday(e) - (weeks - 1) * 7
        return (0..<weeks).map { c in (0..<7).map { r in let d = first + c * 7 + r; return d > e ? nil : ActivityHeatmap.civilDay(d) } }
    }

    /// Where the month names go: the column holding the 1st of a month, with the month (1 to 12). A name that needs
    /// `room` columns is left out when the next one starts sooner.
    public static func months(_ columns: [[String?]], room: Int = 2) -> [(column: Int, month: Int)] {
        let all = columns.enumerated().compactMap { c, days in days.compactMap { $0 }.first { $0.hasSuffix("-01") }.flatMap { Int($0.dropFirst(5).prefix(2)) }.map { (column: c, month: $0) } }
        return all.enumerated().filter { i, m in i + 1 == all.count || all[i + 1].column - m.column >= room }.map(\.element)
    }

    /// How bright a day is from its workout minutes: 0 none, 1 under 30, 2 30 to 59, 3 60 to 89, 4 90 and more.
    public static func level(minutes: Double) -> Int { minutes <= 0 ? 0 : minutes < 30 ? 1 : minutes < 60 ? 2 : minutes < 90 ? 3 : 4 }

    /// The square under a point, measured from the top left square's corner, with `pitch` from one square to the next.
    /// Points beside the map count as the nearest square, so a finger dragged off an edge keeps reading it.
    public static func cell(x: Double, y: Double, pitch: Double, weeks: Int) -> (column: Int, row: Int)? {
        guard pitch > 0, weeks > 0 else { return nil }
        return (min(weeks - 1, max(0, Int((x / pitch).rounded(.down)))), min(6, max(0, Int((y / pitch).rounded(.down)))))
    }
}
