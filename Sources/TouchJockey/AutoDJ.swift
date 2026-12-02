import Foundation
import os
import TJCore

/// **Auto**: Touch Jockey DJs by itself, for when you want to listen rather than mix.
///
/// It runs the same handoff a beginner practises, over and over:
///
/// 1. While a track plays, it picks the next one from the library (a tempo within 6% and the
///    best key match, as **Cue a match** does) and loads it on the other deck at bar 1.
/// 2. It plans that track to come in four phrases before the playing one ends, on a phrase
///    line (`MixEngine.suggestedEntry`, as **Practice tracks** sets up).
/// 3. Once it's in, it moves the lanes: the highs over the first two thirds of the blend, the
///    mids over the last two thirds, and as the mids arrive it flicks the bass across on that
///    downbeat. With every lane over, the old track stops on the next bar, and it starts again.
///
/// It picks from the crate shown in the library, if one is, and from the tag filter, if one is
/// set; otherwise from the whole library. A track you load on the waiting deck yourself is
/// used as the next one. While it runs, the blend is the handoff lanes and SYNC is on (it
/// puts back what you had when it stops), and its handoffs don't count towards levels.
/// Only the Auto button turns it off: with the music stopped (by hand, or by Practice tracks)
/// it waits, and takes over again as soon as something plays.
///
/// What it does is logged: `log stream --predicate 'subsystem == "TouchJockey"'`.
final class AutoDJ {
    unowned let m: AppModel
    init(_ m: AppModel) { self.m = m }

    /// Tracks played (or tried) this run, so nothing repeats until the pool runs out.
    private var played: Set<String> = []
    /// A load is in progress; don't start another or give up while it runs.
    private var loading = false
    /// The handoff in progress: the outgoing deck, its lane moves, and whether the bass has
    /// been flicked.
    private var blend: (out: Int, plan: AutoBlend, flicked: Bool)?
    /// What Auto changed, to put back when it stops.
    private var savedLadder: SkillLadder?
    private var savedSync: Bool?

    private var mix: MixEngine { m.mix }
    private let log = Logger(subsystem: "TouchJockey", category: "Auto")

    // MARK: On and off

    func start() {
        // The playing track counts as played; one already waiting on the other deck goes next.
        played = Set([m.loadedPaths[mix.outgoing]].compactMap { $0 })
        blend = nil
        if mix.mixerMode {
            savedLadder = mix.ladder
            var l = mix.ladder
            l.set(.handoff)
            mix.setLadder(l)
        }
        if !mix.syncOn {
            savedSync = false
            mix.setSync(true)
            m.syncOn = true
        }
        let out = mix.decks[mix.outgoing], inc = mix.decks[mix.incoming]
        log.notice("on: outgoing \(self.mix.outgoing), playing \(out.isPlaying || inc.isPlaying)")
        if out.isPlaying || inc.isPlaying {
            m.status = "Auto is on: it picks and mixes the next track by itself."
        } else if out.grid != nil {
            mix.play(deck: mix.outgoing)
            m.status = "Auto is on: playing \(m.decks[mix.outgoing].title)."
        } else {
            loadFirst()
        }
    }

    func stop() {
        log.notice("off")
        blend = nil
        loading = false
        if let l = savedLadder { mix.setLadder(l) }
        if let s = savedSync { mix.setSync(s); m.syncOn = s }
        savedLadder = nil
        savedSync = nil
    }

    // MARK: Every tick (30 times a second)

    func tick() {
        let out = mix.decks[mix.outgoing], inc = mix.decks[mix.incoming]
        // The music is stopped (by hand, by Practice tracks, or it ran out): wait. Auto takes
        // over again when something plays; only the Auto button turns it off.
        if !out.isPlaying && !inc.isPlaying {
            if blend != nil { log.notice("music stopped mid-blend; waiting"); blend = nil }
            return
        }
        guard out.isPlaying, let og = out.grid, let ob = out.currentBeat() else { return }
        let end = og.beat(atSeconds: og.duration)

        // A handoff has finished (the decks swapped roles): get ready for the next one.
        if let b = blend, b.out != mix.outgoing {
            log.notice("handoff finished; deck \(self.mix.outgoing) is playing, picking the next track")
            if let p = m.loadedPaths[b.out] { played.insert(p) }
            blend = nil
        }

        if inc.isPlaying {
            runBlend(beat: ob, trackEnd: end)
            return
        }
        blend = nil
        guard !loading else { return }

        // The waiting deck needs a new track: it's empty, or it holds one already played.
        let incPath = m.loadedPaths[mix.incoming]
        if inc.grid == nil || incPath == nil || played.contains(incPath!) {
            prepareNext()
            return
        }
        // Too late for a blend: the playing track has ended, so cut to the next one.
        if ob >= end - 1 {
            log.notice("track ended before a blend: cutting to deck \(self.mix.incoming)")
            if let old = m.loadedPaths[mix.outgoing] { played.insert(old) }   // before the roles swap
            played.insert(incPath!)
            mix.stop(deck: mix.outgoing)
            mix.play(deck: mix.incoming)
            return
        }
        // Ready: plan it four phrases before the end (or the next phrase line if that's gone by).
        // The engine starts it on the plan by itself, and drops a plan that was missed, so this
        // plans again.
        if mix.plannedEntry == nil, let e = mix.suggestedEntry, e < end {
            mix.planIncoming(atBeat: e)
            log.notice("planned deck \(self.mix.incoming) at beat \(e) (track ends at \(end))")
        }
    }

    /// Moves the lanes through the blend: highs, then mids, with the bass flicked across on a
    /// downbeat. The engine finishes the handoff on the bar after the last lane gets there.
    private func runBlend(beat ob: Double, trackEnd end: Double) {
        if blend == nil {
            blend = (mix.outgoing, AutoBlend(entry: mix.incomingStartBeat ?? ob, trackEnd: end), false)
            log.notice("blend from beat \(self.blend!.plan.entry) over \(self.blend!.plan.span) beats")
            // Both tracks in the blend are played now: when it's over, the deck the old one is
            // left on needs a new track (one you load there yourself is the only exception).
            for p in m.loadedPaths.compactMap({ $0 }) { played.insert(p) }
        }
        guard var b = blend, ob >= b.plan.entry else { return }
        let from = mix.laneEnd(forDeck: mix.outgoing), to = mix.laneEnd(forDeck: mix.incoming)
        for band in [Band.high, .mid] {
            guard let p = b.plan.progress(band, at: ob) else { continue }
            let v = from + (to - from) * p
            if abs((mix.lanes[band] ?? from) - v) > 0.002 { mix.setLane(band, v) }
        }
        // The bass swaps on a downbeat: a snapped flick just before the bar lands on it.
        if !b.flicked, ob >= b.plan.flickAt {
            mix.flick(.low, to: to)
            log.notice("bass flick for beat \(b.plan.bassSwapBeat)")
            b.flicked = true
            blend = b
        }
    }

    // MARK: Picking tracks

    /// Where Auto picks from: the crate shown, or the whole library, narrowed by the tag filter.
    private var pool: [LibraryTrack] {
        let lib = m.library
        var base = lib.tracks
        if let c = lib.selectedCrate {
            let paths = Set(c.paths)
            base = base.filter { paths.contains($0.path) }
        }
        if let tag = lib.tagFilter { base = base.filter { lib.crates.has($0.path, tag: tag) } }
        return base
    }

    /// Mixable tracks in the pool that haven't been played; starts over when they run out.
    private func fresh() -> [LibraryTrack] {
        let onDecks = Set(m.loadedPaths.compactMap { $0 })
        var usable = AppModel.usableTracks(pool, avoiding: played.union(onDecks))
        if usable.isEmpty {
            played = onDecks
            usable = AppModel.usableTracks(pool, avoiding: onDecks)
        }
        return usable
    }

    /// A random track to start with.
    private func loadFirst() {
        guard let pick = fresh().randomElement() else {
            m.setAuto(false, note: "Auto needs tracks: no analysed track of three minutes or more in \(sourceName).")
            return
        }
        loading = true
        let deck = mix.outgoing
        m.load(pick.url, into: deck, assisted: true) { [weak self] ok in
            guard let self, self.m.autoOn else { return }
            self.loading = false
            self.played.insert(pick.path)
            guard ok else { self.m.setAuto(false, note: "Auto couldn't load \(pick.title)."); return }
            self.mix.play(deck: deck)
            self.m.status = "Auto is on: playing \(pick.title)."
        }
    }

    /// Loads the next track on the waiting deck: one that blends with the playing track, or the
    /// closest tempo if none is within 6%.
    private func prepareNext() {
        let outIndex = mix.outgoing, inc = mix.incoming
        let out = mix.decks[outIndex]
        guard let bpm = out.grid?.bpm else { return }
        let usable = fresh()
        let info = m.decks[outIndex]
        let partners = AppModel.partners(bpm: bpm, key: out.key, title: info.title, artist: info.artist,
                                         path: m.loadedPaths[outIndex], in: usable)
        guard let pick = partners.randomElement()
                ?? usable.min(by: { AppModel.tempoFit($0.bpm!, to: bpm) < AppModel.tempoFit($1.bpm!, to: bpm) }) else {
            m.status = "Auto: no more tracks in \(sourceName). It stops when this one ends."
            log.error("no track to pick from \(self.sourceName, privacy: .public)")
            return
        }
        loading = true
        log.notice("next: \(pick.title, privacy: .public) on deck \(inc)")
        m.load(pick.url, into: inc, assisted: true) { [weak self] ok in
            guard let self, self.m.autoOn else { return }
            self.loading = false
            guard ok else { self.played.insert(pick.path); return }   // try another on the next tick
            let key = pick.key.map { ", key \($0)" } ?? ""
            self.m.status = String(format: "Auto: next up %@ (%.1f BPM%@), coming in four phrases before the end.",
                                   pick.title, pick.bpm ?? 0, key)
        }
    }

    private var sourceName: String {
        let lib = m.library
        let place = lib.selectedCrate.map { "the crate \($0.name)" } ?? "your library"
        return lib.tagFilter.map { "\(place) tagged \($0)" } ?? place
    }
}
