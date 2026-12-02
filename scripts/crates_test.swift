// Crates and tags: making, renaming and deleting crates, tagging, and saving (no audio).
// Run with scripts/crates_test.sh (builds first).
import Foundation
import TJCore

var failures = 0
func check(_ label: String, _ cond: Bool) {
    if !cond { failures += 1 }
    print("  \(cond ? "ok  " : "FAIL") \(label)")
}

var c = Crates()
print("Crates")
let sunset = c.makeCrate(named: "  Sunset   set ")!
check("name is tidied", c.crate(sunset)?.name == "Sunset set")
check("same name (any case) gives the same crate", c.makeCrate(named: "sunset SET") == sunset && c.crates.count == 1)
check("blank name makes nothing", c.makeCrate(named: "   ") == nil)
let peak = c.makeCrate(named: "Afterlife")!
check("sorted by name", c.crates.map(\.name) == ["Afterlife", "Sunset set"])
c.add("/a.mp3", to: sunset); c.add("/b.mp3", to: sunset); c.add("/a.mp3", to: sunset)
check("a track is added once, in order", c.crate(sunset)?.paths == ["/a.mp3", "/b.mp3"])
c.toggle("/a.mp3", in: sunset)
check("toggle takes it out", c.crate(sunset)?.paths == ["/b.mp3"])
check("can't rename onto another crate's name", !c.renameCrate(peak, to: "SUNSET SET"))
check("rename", c.renameCrate(peak, to: "Peak time") && c.crate(peak)?.name == "Peak time")
c.deleteCrate(peak)
check("delete", c.crate(peak) == nil && c.crates.count == 1)

print("Tags")
c.tag("/a.mp3", "peak")
check("a starter tag keeps its spelling", c.tags(of: "/a.mp3") == ["Peak"])
c.tag("/a.mp3", "Melodic"); c.tag("/b.mp3", "melodic")
check("own tags, matched ignoring case", c.tags(of: "/b.mp3") == ["Melodic"] && c.count(tag: "Melodic") == 2)
check("all tags: starters, then own", c.allTags == Crates.starterTags + ["Melodic"])
c.toggleTag("/a.mp3", "Peak")
check("toggle removes", c.tags(of: "/a.mp3") == ["Melodic"])
c.untag("/a.mp3", "Melodic"); c.untag("/b.mp3", "Melodic")
check("an unused own tag is no longer offered", c.allTags == Crates.starterTags)

print("Saving")
c.tag("/b.mp3", "Vocal")
let url = FileManager.default.temporaryDirectory.appendingPathComponent("tj-crates-test-\(UUID()).json")
c.save(to: url)
check("loads back the same", Crates.load(from: url) == c)
try? FileManager.default.removeItem(at: url)
check("a missing file loads empty", Crates.load(from: url) == Crates())

print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
