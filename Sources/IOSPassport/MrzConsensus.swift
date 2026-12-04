import Foundation

/// Agreement between camera frames before a live scan is believed.
///
/// The check digits protect the passport number and the two dates, so one frame that adds up is almost certainly
/// right about the chip's key. The name has no check digit, so a single frame can misread a letter. A read is
/// accepted once the same key has been seen `required` times, and the answer is the reading most frames gave.
public struct MrzConsensus: Sendable {
    private let required: Int
    private var seen: [String: [(mrz: PassportMrz, count: Int)]] = [:]

    public init(required: Int = 3) {
        self.required = max(1, required)
    }

    /// Adds one frame's reading. Returns the agreed reading once there is one.
    public mutating func add(_ mrz: PassportMrz) -> PassportMrz? {
        var variants = seen[mrz.chipAccessKey] ?? []
        if let index = variants.firstIndex(where: { $0.mrz == mrz }) {
            variants[index].count += 1
        } else {
            variants.append((mrz, 1))
        }
        seen[mrz.chipAccessKey] = variants
        guard variants.reduce(0, { $0 + $1.count }) >= required else { return nil }
        // First seen wins a tie.
        var best = variants[0]
        for variant in variants.dropFirst() where variant.count > best.count { best = variant }
        return best.mrz
    }
}
