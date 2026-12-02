import Foundation

/// The lane moves of an **Auto** handoff (the app's `AutoDJ`), in outgoing-deck beats.
///
/// From `entry`, where the new track comes in, over `span` beats:
///
/// - **HIGH** slides across over the first two thirds,
/// - **MID** over the last two thirds,
/// - **LOW** is flicked across on the downbeat where MID gets there (`bassSwapBeat`): the
///   bass is the last thing to change, with the rest of the new track already in.
///
/// With every lane over, the engine finishes the handoff on the next bar.
public struct AutoBlend: Equatable {
    public let entry: Double
    public let span: Double

    /// `span` is three phrases (`maxSpan`) when the old track has room, ending at least two
    /// bars before it does; never under four bars.
    public init(entry: Double, trackEnd: Double, maxSpan: Double = 96) {
        self.entry = entry
        let room = floor((trackEnd - entry - 8) / 4) * 4
        span = max(16, min(maxSpan, room))
    }

    /// How far HIGH or MID is towards the new track at outgoing beat `beat`, 0...1.
    /// LOW isn't slid (see `bassSwapBeat`), so it's nil.
    public func progress(_ band: Band, at beat: Double) -> Double? {
        func ramp(_ a: Double, _ b: Double) -> Double { min(1, max(0, (beat - a) / (b - a))) }
        switch band {
        case .high: return ramp(entry, entry + span * 2 / 3)
        case .mid: return ramp(entry + span / 3, entry + span)
        case .low: return nil
        }
    }

    /// The bar line where the bass swaps over: the end of the blend, as MID arrives. With a
    /// three-phrase blend from a phrase line, that's a phrase line too.
    public var bassSwapBeat: Double { floor((entry + span) / 4) * 4 }

    /// When to flick LOW: just before the bar, so a snapped flick lands on it.
    public var flickAt: Double { bassSwapBeat - 0.75 }
}
