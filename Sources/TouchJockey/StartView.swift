import AppKit
import SwiftUI
import TJCore

// MARK: - Start screen

/// The first screen after the launch splash: choose **Game mode** or **Free practice**.
///
/// It covers the whole window (the engine and the phones keep running underneath) and comes
/// back with View → Start Screen (⇧⌘H) or the house button in the status line. Choosing a
/// mode only changes the setup, so the sound never jumps, even mid-mix.
///
/// The footer is the place for whatever else belongs before the decks: Settings and the
/// Guide now, a player profile (whose levels are saved) later.
struct StartView: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        let g = m.progression
        ZStack {
            TJ.bg
            VStack(spacing: 28) {
                header
                HStack(alignment: .top, spacing: 18) {
                    gameCard(g)
                    freeCard(g)
                }
                .fixedSize(horizontal: false, vertical: true)
                footer
            }
            .frame(maxWidth: 820)
            .padding(32)
        }
        .contentShape(Rectangle())   // nothing behind it takes clicks
    }

    private var header: some View {
        VStack(spacing: 10) {
            if let img = NSImage(contentsOf: AppModel.surfaceFolder().appendingPathComponent("tj-icon.png")) {
                Image(nsImage: img).resizable().frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            Text("Touch Jockey").font(.tj(26, weight: .bold))
            Text("How do you want to play?").font(.tj(13.5)).foregroundColor(TJ.mute)
        }
    }

    // MARK: Mode cards

    private func gameCard(_ g: Progression) -> some View {
        let lv = g.level
        let fresh = g.reached == 0 && g.count(0) == 0
        let status: String
        var fraction: Double?
        if g.finished {
            status = "Every level passed. Replay any of them."
        } else if fresh {
            status = "Starts at level 0: \(lv.title)."
        } else if lv.goal.isChecklist || g.playing < g.reached {
            status = "Level \(lv.number): \(lv.title)" + (g.playing < g.reached ? " (replay)" : "")
        } else {
            status = "Level \(lv.number): \(lv.title) · \(g.count(lv.number)) of \(lv.goal.handoffs)"
            fraction = Double(g.count(lv.number)) / Double(max(1, lv.goal.handoffs))
        }
        let action = fresh ? "Start level 0" : g.finished ? "Play level \(lv.number)" : "Continue level \(lv.number)"
        return ModeCard(
            color: TJ.gold, icon: "gamecontroller.fill", title: "Game mode",
            line: "Learn to DJ one level at a time. Each level has a goal; pass it and the next one opens.",
            status: status, fraction: fraction, action: action,
            lastUsed: g.mode == .game,
            help: "**Game mode**: Touch Jockey teaches DJing one level at a time. Each level starts with helpers that do part of the job for you, and has a goal: a number of **clean handoffs**.\n\nPass it and the next level opens. It takes away a helper you no longer need, or adds a real DJ control.\n\nYou can replay any level you've opened from Settings → Levels."
        ) { choose(.game) }
    }

    private func freeCard(_ g: Progression) -> some View {
        let s = g.freeSetup
        let status = "Your setup: \(s.ladder[.blend].title) · \(s.ladder[.timing].title) · "
            + "\(s.assists.count) of \(Assist.allCases.count) helpers on"
        return ModeCard(
            color: TJ.sky, icon: "slider.horizontal.3", title: "Free practice",
            line: "Every control and helper set your way, nothing locked. Handoffs are scored but don't count towards levels.",
            status: status, fraction: nil, action: "Free practice",
            lastUsed: g.mode == .free,
            help: "**Free practice**: set everything up yourself, every control and every helper, in Settings → Levels.\n\nHandoffs are still scored, so you get the scorecard, but they don't count towards Game mode levels. Your levels stay where they are."
        ) { choose(.free) }
    }

    private func choose(_ mode: Progression.Mode) {
        if mode == .game { m.startLevel(m.progression.playing) } else { m.setMode(.free) }
        withAnimation(.easeOut(duration: 0.3)) { m.showStart = false }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Button { m.showGuide = true } label: { Label("Guide", systemImage: "book") }
                .tjButton(TJ.gold)
            Button { m.openSettings() } label: { Label("Settings", systemImage: "gearshape") }
                .tjButton(TJ.mute)
            if m.startSeen {
                Spacer()
                // Opened again mid-session: back to the decks as they were.
                Button("Back to the decks") { withAnimation(.easeOut(duration: 0.3)) { m.showStart = false } }
                    .tjButton(TJ.mute).keyboardShortcut(.cancelAction)
            }
        }
    }
}

/// One mode: icon and title, a one-line description, where the user is, and the button that
/// starts it. The mode played last time is filled and answers Return.
private struct ModeCard: View {
    let color: Color
    let icon: String
    let title: String
    let line: String
    let status: String
    let fraction: Double?
    let action: String
    let lastUsed: Bool
    let help: String
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.tj(20, weight: .semibold)).foregroundColor(color)
                Text(title).font(.tj(19, weight: .heavy))
                InfoTip(help)
                Spacer()
                if lastUsed {
                    Text("LAST TIME").font(.tj(10, weight: .heavy)).tracking(1).foregroundColor(color)
                }
            }
            Text(line).font(.tj(13)).foregroundColor(TJ.mute)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 6) {
                Text(status).font(.tj(12.5, weight: .semibold)).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                if let f = fraction {
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.25))
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: geo.size.width * max(0.03, min(1, f)))
                        }
                    }
                    .frame(height: 5)
                }
            }
            HStack {
                Spacer()
                if lastUsed {
                    Button(action, action: choose).tjButton(color, filled: true).keyboardShortcut(.defaultAction)
                } else {
                    Button(action, action: choose).tjButton(color)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(TJ.panel)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color, lineWidth: lastUsed ? 2.5 : 1.5))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
