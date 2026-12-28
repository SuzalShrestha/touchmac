/// The prompts of an accuracy check: `each` rounds over all zones, each round shuffled. Ten equal taps
/// in a row are easier than real use. No zone comes twice in a row, so each prompt is a visible change.
public func checkOrder<R: RandomNumberGenerator>(zones: [String], each: Int, using rng: inout R) -> [String] {
    var order: [String] = []
    for _ in 0..<each {
        var round = zones.shuffled(using: &rng)
        if round.count > 1, round.first == order.last { round.swapAt(0, round.count - 1) }
        order += round
    }
    return order
}
