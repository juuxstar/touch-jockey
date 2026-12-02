import SwiftUI
import TJCore

/// Both decks on one scrolling, beat-aligned timeline, redrawn every frame.
///
/// The playhead sits a third of the way in. Lines mark beats, bars and phrases
/// (8 bars) of the outgoing track. Zoomed out (`beatsVisible`), it shows a whole blend:
/// one track's outro over the other's intro.
///
/// The incoming track is drawn where it will play: as it plays, from its scheduled start
/// once cued, as Play all will start it while both decks are stopped, or otherwise at the
/// next phrase as a preview.
///
/// Dragging the stopped incoming track slides it as a whole against the outgoing one, as in the
/// line-up view: right, it comes in later (a plan, `MixEngine.plannedEntry`); left of where it
/// could start, it starts later in its own track instead, and the part it skips is drawn grey.
struct DeckTimeline: View {
    let mix: MixEngine
    var beatsVisible: Double = 48
    @State private var dragDeck: Int?
    @State private var dragFromBeat: Double = 0
    /// Sliding the incoming track: the outgoing beat its beat 0 lined up with when the drag
    /// began, the beat it played from then, and whether it had a plan.
    @State private var slide: (zero: Double, from: Double, planned: Bool)?

    var body: some View {
        // Reading the frame's date inside the Canvas makes SwiftUI redraw it every frame;
        // without that it treats the drawing as unchanged and the waveform stands still.
        GeometryReader { geo in
            TimelineView(.animation) { timeline in
                Canvas { ctx, size in
                    _ = timeline.date
                    draw(ctx, size)
                }
                .contentShape(Rectangle())
                .pointingHandCursor()
                // Drag a stopped deck's waveform to jog it back and forth (snaps to the beat on release).
                .gesture(DragGesture(minimumDistance: 4)
                    .onChanged { g in jog(g, size: geo.size) }
                    .onEnded { _ in
                        if let i = dragDeck, slide == nil {
                            let unit = snapBeats
                            // Moved less than half a snap step: a click that wobbled, not a jog. Put
                            // the deck back where it was, rather than on the nearest beat, bar or phrase.
                            if abs(mix.decks[i].parkedBeat - dragFromBeat) < unit / 2 {
                                mix.seek(deck: i, toBeat: dragFromBeat)
                            } else {
                                mix.seek(deck: i, toBeat: (mix.decks[i].parkedBeat / unit).rounded() * unit)
                            }
                        }
                        dragDeck = nil
                        slide = nil
                    })
                // Clicking cues the incoming track at the next phrase (when it isn't playing yet and
                // has no plan). A planned track already starts by itself where it's drawn; cueing it
                // would drop the plan and pull it forward to the next phrase.
                .onTapGesture {
                    let inc = mix.decks[mix.incoming]
                    if inc.grid != nil, !inc.isPlaying, mix.plannedEntry == nil, mix.decks[mix.outgoing].isPlaying {
                        mix.cueIncoming(every: 32)
                    }
                }
            }
        }
    }

    /// What a jog snaps to when let go: the beat close up, the bar at 32 bars, the phrase wider.
    var snapBeats: Double { beatsVisible <= 48 ? 1 : beatsVisible <= 128 ? 4 : 32 }

    /// Dragging left moves the music left, so the deck moves later in the track (like sliding paper).
    /// The stopped incoming track slides as a whole instead (`slideIncoming`).
    private func jog(_ g: DragGesture.Value, size: CGSize) {
        if dragDeck == nil {
            let deck = g.startLocation.y < size.height / 2 ? 0 : 1     // A on top, B below
            guard mix.decks[deck].grid != nil, !mix.decks[deck].isPlaying else { return }
            dragDeck = deck
            dragFromBeat = mix.decks[deck].parkedBeat
            if deck == mix.incoming {
                let a = incomingAlignment()
                slide = (a.zero, a.from, mix.plannedEntry != nil)
            }
        }
        guard let i = dragDeck else { return }
        let ppb = size.width / beatsVisible
        if let slide, i == mix.incoming {
            slideIncoming(slide, by: Double(g.translation.width / ppb))
            return
        }
        mix.seek(deck: i, toBeat: dragFromBeat - Double(g.translation.width / ppb))
    }

    /// Moves the stopped incoming track `beats` later against the outgoing one, snapped to the
    /// zoom's unit. Where it can't come in that early (`MixEngine.earliestEntry`), it starts later
    /// in its own track instead. Coming in later than the earliest spot, or if it already had
    /// one, it gets a plan and starts there by itself; otherwise it waits for Next phrase or
    /// Play all, as before.
    private func slideIncoming(_ s: (zero: Double, from: Double, planned: Bool), by beats: Double) {
        let inc = mix.decks[mix.incoming]
        guard !inc.isPlaying, let ig = inc.grid, let earliest = mix.earliestEntry else { return }
        let unit = max(1, snapBeats)
        // Less than half a snap step from where it started: leave it exactly as it was, so a
        // click that wobbles doesn't jump it to the nearest beat, bar or phrase line.
        if abs(beats) < unit / 2 {
            if abs(dragFromBeat - inc.parkedBeat) > 0.001 { mix.seek(deck: mix.incoming, toBeat: dragFromBeat) }
            if s.planned { mix.planIncoming(atBeat: s.zero + s.from) } else if mix.plannedEntry != nil { mix.planIncoming(atBeat: nil) }
            return
        }
        let zero = ((s.zero + beats) / unit).rounded() * unit
        var from = s.from
        if zero + from < earliest - 0.01 { from = (earliest - zero - 0.01).rounded(.up) }
        guard from < ig.beat(atSeconds: ig.duration) - 4 else { return }   // it would be over by then
        if abs(from - inc.parkedBeat) > 0.01 { mix.seek(deck: mix.incoming, toBeat: from) }
        let entry = zero + from
        if s.planned || entry > earliest + 0.01 {
            mix.planIncoming(atBeat: entry)
        } else if mix.plannedEntry != nil {
            mix.planIncoming(atBeat: nil)
        }
    }

    /// Where the incoming track comes in (an outgoing beat), the outgoing beat its beat 0 lines
    /// up with (so incoming beat = outgoing beat − zero), and the beat it plays from. A stopped
    /// track is always drawn as it will play, so what you see is what you get:
    /// - playing: where it really is; scheduled: from its start;
    /// - planned (dragged here or in the line-up view): from where it's parked, on the plan;
    /// - both stopped: as Play all starts them, together, each from where it's parked;
    /// - otherwise: as Next phrase would start it, from where it's parked, on the next phrase.
    private func incomingAlignment() -> (entry: Double, zero: Double, from: Double) {
        let out = mix.decks[mix.outgoing], inc = mix.decks[mix.incoming]
        let outNow = out.shownBeat
        let from = inc.isPlaying ? inc.startedFromBeat : max(0, inc.parkedBeat.rounded())
        if let s = mix.incomingStartBeat, inc.isPlaying, (out.heardBeat() ?? outNow) < s { return (s, s - from, from) }
        if inc.isPlaying, let ib = inc.currentBeat() { return (mix.incomingStartBeat ?? outNow - ib + from, outNow - ib, from) }
        if let p = mix.plannedEntry { return (p, p - from, from) }
        if !out.isPlaying { return (outNow, outNow - inc.parkedBeat, from) }
        let next = (floor(outNow / 32) + 1) * 32
        return (next, next - from, from)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let out = mix.decks[mix.outgoing], inc = mix.decks[mix.incoming]
        let playX = size.width * 0.33
        let ppb = size.width / beatsVisible                 // pixels per beat
        let laneGap: CGFloat = 8
        let laneH = (size.height - laneGap) / 2

        let outNow = out.shownBeat
        let incPreview = !inc.isPlaying
        let (entryBeat, startBeat, incFrom) = incomingAlignment()
        let incNow = outNow - startBeat

        // Beat, bar and phrase lines across both lanes.
        let first = Int(floor(outNow - Double(playX / ppb))), last = Int(ceil(outNow + Double((size.width - playX) / ppb)))
        for b in first...last {
            let x = playX + CGFloat(Double(b) - outNow) * ppb
            let phrase = b % 32 == 0, bar = b % 4 == 0
            // Zoomed out, leave out lines that would be closer than a few pixels.
            if !phrase, ppb * (bar ? 4 : 1) < 5 { continue }
            let w: CGFloat = phrase ? 2 : 1
            let alpha = phrase ? 0.45 : bar ? 0.24 : 0.08
            ctx.fill(Path(CGRect(x: x - w / 2, y: 0, width: w, height: size.height)), with: .color(.white.opacity(alpha)))
            if phrase {
                ctx.draw(Text("BAR \(b / 4 + 1)").font(.tj(9.5, weight: .bold)).foregroundColor(.white.opacity(0.55)),
                         at: CGPoint(x: x + 4, y: 2), anchor: .topLeading)
            }
        }

        // Fixed positions: deck A always on top, deck B always below.
        func laneRect(_ deck: Int) -> CGRect {
            CGRect(x: 0, y: deck == 0 ? 0 : laneH + laneGap, width: size.width, height: laneH)
        }
        let incTop = laneRect(mix.incoming).minY
        lane(ctx, deck: out, color: TJ.deck(mix.outgoing), now: outNow,
             rect: laneRect(mix.outgoing), ppb: ppb, playX: playX, dim: false)
        // A stopped track is drawn in colour from where it will start; what comes before won't
        // play, so it's grey (still there to line up by).
        lane(ctx, deck: inc, color: TJ.deck(mix.incoming), now: incNow,
             rect: laneRect(mix.incoming), ppb: ppb, playX: playX, dim: incPreview,
             from: incPreview ? incFrom : nil)

        // Where the incoming track starts.
        if inc.grid != nil {
            let x = playX + CGFloat(entryBeat - outNow) * ppb
            if x > 0, x < size.width {
                var line = Path()
                line.move(to: CGPoint(x: x, y: incTop))
                line.addLine(to: CGPoint(x: x, y: incTop + laneH))
                if incPreview, mix.plannedEntry != nil {
                    // Planned in the line-up view: it will start here by itself.
                    ctx.stroke(line, with: .color(TJ.gold), lineWidth: 2)
                    ctx.draw(Text("\(inc.name) STARTS HERE BY ITSELF (PLANNED)").font(.tj(9.5, weight: .heavy)).foregroundColor(TJ.gold),
                             at: CGPoint(x: x + 5, y: incTop + 3), anchor: .topLeading)
                } else if incPreview {
                    // Not scheduled: a dashed preview of the next phrase, which moves on as the music plays.
                    ctx.stroke(line, with: .color(TJ.gold.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    if mix.decks[mix.outgoing].isPlaying {
                        ctx.draw(Text("\(inc.name) NOT CUED · CLICK HERE OR PRESS NEXT PHRASE TO START IT AT THIS PHRASE")
                                    .font(.tj(9.5, weight: .heavy)).foregroundColor(TJ.gold.opacity(0.75)),
                                 at: CGPoint(x: x + 5, y: incTop + 3), anchor: .topLeading)
                    }
                } else if mix.incomingStartBeat != nil {
                    ctx.stroke(line, with: .color(TJ.gold), lineWidth: 2)
                    ctx.draw(Text("\(inc.name) STARTS HERE").font(.tj(9.5, weight: .heavy)).foregroundColor(TJ.gold),
                             at: CGPoint(x: x + 5, y: incTop + 3), anchor: .topLeading)
                }
            }
        }

        // Playhead.
        ctx.fill(Path(CGRect(x: playX - 1, y: 0, width: 2, height: size.height)), with: .color(.white))
    }

    private func lane(_ ctx: GraphicsContext, deck: Deck, color: Color, now: Double,
                      rect: CGRect, ppb: CGFloat, playX: CGFloat, dim: Bool, from: Double? = nil) {
        ctx.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(.black.opacity(0.35)))
        guard let g = deck.grid, let wf = deck.waveform else {
            ctx.draw(Text("Deck \(deck.name): load a track").font(.tj(12)).foregroundColor(TJ.mute),
                     at: CGPoint(x: rect.midX, y: rect.midY))
            return
        }
        let mid = rect.midY, half = rect.height / 2 - 4
        let step: CGFloat = 2
        let secondsPerPixel = g.secondsPerBeat / Double(ppb)
        let spectrum = mix.ladder.waveform == .spectrum && !wf.mid.isEmpty
        var full = Path(), low = Path(), painter = SpectrumPainter()
        var skippedFull = Path(), skippedLow = Path()
        var x = rect.minX
        while x < rect.maxX {
            let beat = now + Double(x - playX) / Double(ppb)
            let s = g.seconds(atBeat: beat)
            if s >= 0, s < g.duration {
                let lv = wf.bands(from: s, to: s + secondsPerPixel * Double(step))
                let hf = CGFloat(lv.full) * half, hl = CGFloat(lv.low) * half
                let column = CGRect(x: x, y: mid - hf, width: step - 0.5, height: hf * 2)
                if beat < (from ?? -.infinity) {
                    skippedFull.addRect(column)
                    skippedLow.addRect(CGRect(x: x, y: mid - hl, width: step - 0.5, height: hl * 2))
                } else if spectrum {
                    painter.add(column, low: lv.low, mid: lv.mid, high: lv.high)
                } else {
                    full.addRect(column)
                    low.addRect(CGRect(x: x, y: mid - hl, width: step - 0.5, height: hl * 2))
                }
            }
            x += step
        }
        ctx.fill(skippedFull, with: .color(TJ.mute.opacity(0.25)))
        ctx.fill(skippedLow, with: .color(TJ.mute.opacity(0.65)))
        let o = dim ? 0.3 : 1.0
        if spectrum {
            painter.fill(ctx, opacity: o)
        } else {
            ctx.fill(full, with: .color(color.opacity(0.35 * o)))
            ctx.fill(low, with: .color(color.opacity(0.9 * o)))
        }
        // This deck's own bar at the playhead, so the two decks' positions can be compared at a glance.
        if now >= 0 {
            ctx.draw(Text("BAR \(Int(floor(now / 4)) + 1)").font(.tj(10, weight: .heavy)).foregroundColor(color.opacity(o)),
                     at: CGPoint(x: playX + 6, y: rect.minY + 4), anchor: .topLeading)
        }
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX + 5, y: rect.minY + 4, width: 18, height: 18), cornerRadius: 4),
                 with: .color(color))
        ctx.draw(Text(deck.name).font(.tj(11, weight: .heavy)).foregroundColor(.black),
                 at: CGPoint(x: rect.minX + 14, y: rect.minY + 13))
    }
}
