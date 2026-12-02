// Handoff coach test: scores synthetic handoffs (clean, sloppy, ran out, a free bass swap's
// offset) and checks Game mode progression (levels, what counts, storage, migration). No audio; runs instantly.
// Run with scripts/coach_test.sh (builds first).
import Foundation
import TJCore
var failures = 0
func check(_ l: String, _ c: Bool) { if !c { failures += 1 }; print("  \(c ? "ok  " : "FAIL") \(l)") }
func run(_ timing: SkillLevel, entry: Double, _ lanes: (Double) -> [Band: Double], until end: Double, ranOut: Bool = false) -> HandoffReport {
    var c = HandoffCoach(); c.begin(entryBeat: entry, timing: timing)
    var b = entry
    while b < end { c.sample(beat: b, progress: lanes(b), secondsPerBeat: 0.5); b += 0.0625 }
    return (ranOut ? c.ranOut(atBeat: end) : c.finish(atBeat: end))!
}
func ramp(_ b: Double, _ from: Double, _ to: Double) -> Double { min(1, max(0, (b - from) / (to - from))) }

print("clean handoff (snap)")
var r = run(.snap, entry: 320, { b in [.high: ramp(b, 336, 352), .mid: ramp(b, 344, 360), .low: b >= 384 ? 1 : 0] }, until: 388)
for c in r.checks { print("     \(c.passed ? "+" : "-") \(c.title): \(c.detail)") }
check("clean", r.clean)
check("blend about 13 bars (\(r.blendBars))", abs(r.blendBars - 13) < 0.3)
check("no bass overlap", r.bassOverlapBars == 0)

print("sloppy handoff")
r = run(.snap, entry: 324, { b in [.high: ramp(b, 340, 342), .mid: ramp(b, 340, 342), .low: ramp(b, 350, 370)] }, until: 372)
for c in r.checks { print("     \(c.passed ? "+" : "-") \(c.title): \(c.detail)") }
check("entry off phrase", !r.checks[0].passed)
check("bass swap off phrase", !r.checks[1].passed)
check("overlap about 3 bars (\(r.bassOverlapBars))", abs(r.bassOverlapBars - 3) < 0.1)
check("blend short", !r.checks[3].passed)

check("the report lists the titles the loader shows", r.checks.map(\.title) == HandoffCoach.checkTitles)
var live = HandoffCoach()
check("not scoring before a handoff", !live.active)
live.begin(entryBeat: 0, timing: .snap)
check("scoring while it runs", live.active)
_ = live.finish(atBeat: 40)
check("not scoring once the scorecard is out", !live.active)

print("ran out")
r = run(.snap, entry: 320, { b in [.high: ramp(b, 336, 352), .mid: 0, .low: 0] }, until: 400, ranOut: true)
check("not finished, no bass swap", !r.checks[4].passed && !r.checks[1].passed && !r.clean)

print("old track over before the new one came in")
var late = HandoffCoach(); late.begin(entryBeat: 320, timing: .snap)
r = late.ranOut(atBeat: 321, trackEndBeat: 300)!
check("not finished", !r.checks[4].passed)
check("says it had already ended", r.checks[4].detail.contains("already ended"))
check("advice about starting sooner", r.checks[4].advice?.contains("few phrases left") == true)
var mid = HandoffCoach(); mid.begin(entryBeat: 256, timing: .snap)
check("mid-blend run-out keeps its own wording", mid.ranOut(atBeat: 301, trackEndBeat: 300)!.checks[4].detail.contains("middle of the blend"))

print("free timing offset")
r = run(.free, entry: 320, { b in [.high: ramp(b, 330, 350), .mid: ramp(b, 330, 350), .low: b >= 384.05 ? 1 : 0] }, until: 388)
check("bass swap 25 ms late (\(r.bassSwapOffsetMs ?? -1))", abs((r.bassSwapOffsetMs ?? 0) - 25) < 16)

print("game mode")
let clean = run(.snap, entry: 320, { b in [.high: ramp(b, 336, 352), .mid: ramp(b, 344, 360), .low: b >= 384 ? 1 : 0] }, until: 388)
let sloppyFirst = run(.snap, entry: 324, { b in [.high: ramp(b, 340, 342), .mid: ramp(b, 340, 342), .low: ramp(b, 350, 370)] }, until: 372)
check("a clean handoff to count with", clean.clean && !sloppyFirst.clean)
let own = HandoffContext(ownPick: true, fits: true), assisted = HandoffContext(ownPick: false, fits: true),
    clash = HandoffContext(ownPick: true, fits: false)
var g = Progression()
check("starts on level 0, game mode, Cue a match on", g.playing == 0 && g.mode == .game && g.setup.has(.cueMatch))
if case .notCounted = g.record(clean, own) {} else { check("level 0: handoffs don't count", false) }
check("level 0 passes by its checklist", g.completeChecklist() == .passed(level: 0, next: 1) && g.reached == 1)
check("a checklist only passes once", g.completeChecklist() == nil)
g.play(1)
check("level 1 counts assisted picks", g.record(clean, assisted) == .counted(level: 1, count: 1, goal: 3))
if case .notCounted = g.record(sloppyFirst, own) {} else { check("not clean doesn't count", false) }
check("count unchanged by a sloppy one", g.count(1) == 1)
_ = g.record(clean, own)
check("third clean passes level 1", g.record(clean, own) == .passed(level: 1, next: 2) && g.reached == 2)
check("still playing level 1 until chosen", g.playing == 1)
if case .notCounted(let why) = g.record(clean, own) { check("replaying doesn't count (\(why))", why.contains("replaying")) } else { check("replaying doesn't count", false) }
g.play(2)
check("level 2: no Cue a match, hints on", !g.setup.has(.cueMatch) && g.setup.has(.libraryHints))
if case .notCounted = g.record(clean, assisted) {} else { check("level 2: an assisted pick doesn't count", false) }
if case .notCounted = g.record(clean, clash) {} else { check("level 2: a clashing pick doesn't count", false) }
check("level 2: own fitting pick counts", g.record(clean, own) == .counted(level: 2, count: 1, goal: 5))
g.play(4)
check("can't play a locked level", g.playing == 2)
for _ in 0..<4 { _ = g.record(clean, own) }
check("level 3 open after 5", g.reached == 3)
g.play(3)
check("level 3: free timing and CUE", g.setup.ladder.timing == .free && g.setup.has(.cueButtons))
for _ in 0..<5 { _ = g.record(clean, own) }
g.play(4)
check("level 4: no hints, no suggestion", !g.setup.has(.libraryHints) && !g.setup.has(.startSuggestion) && g.setup.has(.cueButtons))
for _ in 0..<4 { _ = g.record(clean, own) }
check("last level passed", g.record(clean, own) == .passed(level: 4, next: nil) && g.finished && g.passed(4))
g.play(1)
check("replay level 1 brings its helpers back", g.setup.has(.cueMatch) && g.setup.ladder.timing == .snap)

print("free practice")
g.mode = .free
g.freeSetup.assists = [.cueButtons]; g.freeSetup.ladder.set(.mixer)
if case .notCounted(let why) = g.record(clean, own) { check("free practice doesn't count (\(why))", why.contains("Free practice")) } else { check("free practice doesn't count", false) }
check("free practice uses its own setup", g.setup.ladder.blend == .mixer && g.setup.assists == [.cueButtons])
g.waveform = .spectrum
check("waveform applies in both modes", g.setup.ladder.waveform == .spectrum && { var h = g; h.mode = .game; return h.setup.ladder.waveform == .spectrum }())
check("round-trips through storage", Progression(dictionary: g.dictionary) == g)
g.reset()
check("start over", g.reached == 0 && g.playing == 0 && g.count(1) == 0 && !g.finished && g.mode == .free)
var all = Progression(); all.passAll()
check("open every level", all.reached == GameLevel.last && all.finished)

print("migration from before game mode")
let m1 = Progression.migrating(ladder: [:], oldProgress: nil)
check("new user: level 0", m1.reached == 0 && m1.mode == .game)
let m2 = Progression.migrating(ladder: ["timing": "free"], oldProgress: ["cleanHandoffs": 6, "earned": ["freeTiming"]])
check("free timing earned: level 3", m2.reached == 3 && m2.playing == 3 && m2.freeSetup.ladder.timing == .free)
let m3 = Progression.migrating(ladder: ["blend": "mixer", "waveform": "spectrum"], oldProgress: ["unlockEverything": true])
check("unlock everything: all open; on the mixer: free practice", m3.finished && m3.mode == .free && m3.setup.ladder.blend == .mixer && m3.waveform == .spectrum)
check("levels are numbered from 0 in order", GameLevel.all.enumerated().allSatisfy { $0.offset == $0.element.number })
check("every level has a lesson", GameLevel.all.allSatisfy { !$0.intro.isEmpty && !$0.steps.isEmpty })
check("handoff levels end their lesson with the finish", GameLevel.all.filter { !$0.goal.isChecklist }.allSatisfy { $0.steps.last?.trigger == .finished })

print("lesson steps")
var t = LessonTracker(steps: GameLevel.level(0).steps)
var o = LessonObservation()
t.observe(o)
check("nothing done yet", t.done == 0)
o.anyLoaded = true; o.anyPlaying = true; o.outgoingPlaying = true
o.outgoingBeat = 20; t.observe(o)
check("nothing ticks before watching Auto do a handoff", t.done == 0)
o.autoHandoffs = 1; t.observe(o)
check("watched Auto, then loaded and playing tick in order", t.done == 3)
o.outgoingBeat = 40; t.observe(o)
check("one phrase line crossed: not a whole phrase yet", t.done == 3)
o.outgoingBeat = 70; t.observe(o)
check("a second line: a whole phrase heard", t.done == 4)
o.incomingPlaying = true; t.observe(o)
check("steps tick in order: starting needs loading first", t.done == 4)
o.incomingPath = "/b.flac"; t.observe(o)
check("loading then starting tick together", t.done == 6 && t.complete)
var h = LessonTracker(steps: GameLevel.level(2).steps, handoffs: 4, onDecks: ["/a.flac", "/b.flac"])
var p2 = LessonObservation(); p2.anyLoaded = true; p2.incomingPath = "/b.flac"; p2.incomingOwnFittingPick = true
h.observe(p2)
check("a track already on the decks isn't a new pick", h.done == 0)
p2.incomingPath = "/c.flac"; p2.incomingOwnFittingPick = false; h.observe(p2)
check("a new track that doesn't fit doesn't tick", h.done == 0)
p2.incomingOwnFittingPick = true; p2.incomingPlaying = true; h.observe(p2)
check("own fitting pick, started", h.done == 2)
p2.lanes = [.high: 0.6, .mid: 0.7, .low: 0]; h.observe(p2)
check("highs and mids across", h.done == 3)
p2.lanes[.low] = 1; h.observe(p2)
check("bass swap", h.done == 4)
p2.handoffs = 5; h.observe(p2)
check("finished", h.complete)
h.restart(handoffs: 5, onDecks: ["/b.flac", "/c.flac"])
check("next run starts from the top", h.done == 0)
print("bass swap tolerance")
for (at, pass, label) in [(380.0, true, "a bar early passes"), (388.0, true, "a bar late passes"), (376.0, false, "two bars early misses"), (384.0, true, "on the line passes")] {
    let t = run(.snap, entry: 320, { b in [.high: ramp(b, 330, 350), .mid: ramp(b, 330, 350), .low: b >= at ? 1 : 0] }, until: 392)
    print("     \(t.checks[1].detail)")
    check(label, t.checks[1].passed == pass)
}
print("advice")
let sloppy = run(.snap, entry: 324, { b in [.high: ramp(b, 340, 342), .mid: ramp(b, 340, 342), .low: ramp(b, 350, 370)] }, until: 372)
check("every missed check has advice", sloppy.checks.allSatisfy { $0.passed || !($0.advice ?? "").isEmpty })
check("passed checks have none", clean.checks.allSatisfy { $0.advice == nil })
print(failures == 0 ? "\nall ok" : "\n\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
