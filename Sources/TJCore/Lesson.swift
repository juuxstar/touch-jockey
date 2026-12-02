import Foundation

/// Something the user does that ticks off a lesson step. The app reports what it sees
/// (`LessonObservation`) and `LessonTracker` decides which steps that completes.
public enum LessonTrigger: String, CaseIterable {
    /// A track is on a deck.
    case trackLoaded
    /// A deck is playing.
    case playing
    /// The playing track went through a whole phrase (from one phrase line to the next).
    case phraseHeard
    /// A new track is on the incoming deck (loaded during this run).
    case nextLoaded
    /// The incoming deck's track is the user's own pick, and fits the playing track.
    case ownFittingPick
    /// The incoming track started.
    case nextStarted
    /// HIGH and MID are both over half-way to the new track.
    case highsMids
    /// LOW is over half-way to the new track: the bass swap.
    case bassSwap
    /// A handoff finished and was scored.
    case finished
    /// Auto finished a handoff while the user watched (level 0: see a mix before trying one).
    case autoWatched
}

/// One step of a level's lesson: what to do, in words, and what ticks it off.
public struct LessonStep: Equatable {
    public let text: String
    public let trigger: LessonTrigger
}

/// What the app sees right now, for ticking off lesson steps. Lanes are progress from the
/// outgoing track (0) to the incoming one (1).
public struct LessonObservation: Equatable {
    public var anyLoaded = false
    public var anyPlaying = false
    public var outgoingPlaying = false
    /// The outgoing deck's beat while it plays.
    public var outgoingBeat: Double?
    /// The incoming deck's file, if loaded.
    public var incomingPath: String?
    public var incomingOwnFittingPick = false
    public var incomingPlaying = false
    public var lanes: [Band: Double] = [:]
    /// Handoffs scored so far this session.
    public var handoffs = 0
    /// Handoffs Auto has finished so far this session.
    public var autoHandoffs = 0

    public init() {}
}

/// Ticks off a lesson's steps, in order, from what the app observes.
///
/// A **run** is one go through the steps; for handoff levels that's one handoff. After a
/// handoff finishes, `restart` begins the next run. A step only ticks once the step before it
/// has, so the checklist reads as a sequence.
public struct LessonTracker: Equatable {
    public let steps: [LessonStep]
    /// How many steps are done, from the top.
    public private(set) var done = 0
    /// The tracks on the decks when the run started: "load the next track" needs another one.
    private var startPaths: Set<String>
    private var startHandoffs: Int
    /// The phrase line the playing track last crossed, for `phraseHeard`.
    private var lastLine: Double?
    private var linesCrossed = 0

    public init(steps: [LessonStep], handoffs: Int = 0, onDecks: Set<String> = []) {
        self.steps = steps
        startHandoffs = handoffs
        startPaths = onDecks
    }

    public var complete: Bool { done >= steps.count }

    /// Starts the next run: nothing ticked, and the tracks on the decks now don't count as new.
    public mutating func restart(handoffs: Int, onDecks: Set<String>) {
        self = LessonTracker(steps: steps, handoffs: handoffs, onDecks: onDecks)
    }

    /// Takes in what the app sees; returns true if a step was ticked off.
    @discardableResult
    public mutating func observe(_ o: LessonObservation) -> Bool {
        trackPhrases(o)
        var ticked = false
        while done < steps.count, met(steps[done].trigger, o) {
            done += 1
            ticked = true
        }
        return ticked
    }

    private mutating func trackPhrases(_ o: LessonObservation) {
        guard o.outgoingPlaying, let b = o.outgoingBeat, b >= 0 else { lastLine = nil; linesCrossed = 0; return }
        let line = floor(b / 32) * 32
        if let last = lastLine, line != last { linesCrossed += 1 }
        lastLine = line
    }

    private func met(_ t: LessonTrigger, _ o: LessonObservation) -> Bool {
        let toNew = { (b: Band) in o.lanes[b] ?? 0 }
        switch t {
        case .trackLoaded: return o.anyLoaded
        case .playing: return o.anyPlaying
        // Crossing two phrase lines means a whole phrase went by between them.
        case .phraseHeard: return linesCrossed >= 2
        case .nextLoaded: return o.incomingPath.map { !startPaths.contains($0) } ?? false
        case .ownFittingPick: return (o.incomingPath.map { !startPaths.contains($0) } ?? false) && o.incomingOwnFittingPick
        case .nextStarted: return o.incomingPlaying
        case .highsMids: return toNew(.high) >= 0.5 && toNew(.mid) >= 0.5
        case .bassSwap: return toNew(.low) >= 0.5
        case .finished: return o.handoffs > startHandoffs
        case .autoWatched: return o.autoHandoffs > 0
        }
    }
}
