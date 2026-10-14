/// Pure window math (CacheWindow.swift), tested directly.
public enum CacheWindow {
    /// The target flip ceiling is 6 photos/s for at most 2 s; the window holds that burst ahead
    /// and 1 s of it behind (reversing). Sized by photo count, so memory scales with the screen.
    public static let burstRate = 6
    public static let burstSeconds = 2
    public static let ahead = burstRate * burstSeconds
    public static let behind = burstRate
    public static let capacity = 1 + ahead + behind

    /// Indices to hold, in load-priority order: current, next ahead, previous, then the rest by
    /// distance (ties: ahead first). `ahead`/`behind` are relative to the direction of travel,
    /// clamped to 0..<count; unused slots on one side move to the other.
    /// Distance is measured relative to each side's share (`(d - 1) / sideLength`), so the two
    /// sides fill in proportion, e.g. two ahead per one behind at a 12/6 split.
    public static func priority(index: Int, direction: Direction, count: Int,
                                ahead: Int = CacheWindow.ahead, behind: Int = CacheWindow.behind) -> [Int] {
        guard count > 0, (0..<count).contains(index) else { return [] }
        let step = direction == .forward ? 1 : -1
        let room = (ahead: direction == .forward ? count - 1 - index : index,
                    behind: direction == .forward ? index : count - 1 - index)
        let (ahead, behind) = split(ahead: max(ahead, 0), behind: max(behind, 0), room: room)
        let side = { (sign: Int, length: Int) in
            (0..<length).map { k in
                (index: index + sign * step * (k + 1), key: Double(k) / Double(length), isAhead: sign > 0)
            }
        }
        let rest = (side(1, ahead) + side(-1, behind)).sorted {
            $0.key != $1.key ? $0.key < $1.key : ($0.isAhead && !$1.isAhead)
        }
        return [index] + rest.map(\.index)
    }

    /// Clamps each side to its room; a side's unused slots move to the other side.
    static func split(ahead: Int, behind: Int, room: (ahead: Int, behind: Int)) -> (ahead: Int, behind: Int) {
        let (a, b) = (min(ahead, room.ahead), min(behind, room.behind))
        return (min(a + behind - b, room.ahead), min(b + ahead - a, room.behind))
    }
}
