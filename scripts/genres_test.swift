// Genre overrides: setting, clearing, saving, and LibraryStore showing them (no audio).
// Uses a temporary overrides file; reads the real library cache but never writes it.
// Run with scripts/genres_test.sh (builds first).
import Foundation
import TJCore

var failures = 0
func check(_ label: String, _ cond: Bool) {
    if !cond { failures += 1 }
    print("  \(cond ? "ok  " : "FAIL") \(label)")
}

print("GenreOverrides")
var o = GenreOverrides()
o.set("  Melodic Techno ", for: "/a.mp3")
check("genre is trimmed", o.genre(for: "/a.mp3") == "Melodic Techno")
o.set("   ", for: "/a.mp3")
check("blank clears", o.genre(for: "/a.mp3") == nil)
o.set("Progressive House", for: "/a/b c.flac")
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tj-genres-\(UUID().uuidString).json")
o.save(to: tmp)
check("round-trips through the file", GenreOverrides.load(from: tmp) == o)
check("file keeps slashes readable", (try? String(contentsOf: tmp))?.contains("\"/a/b c.flac\"") == true)
check("missing file loads empty", GenreOverrides.load(from: tmp.appendingPathExtension("none")).genres.isEmpty)

print("LibraryStore")
try? FileManager.default.removeItem(at: tmp)
let store = LibraryStore(overridesURL: tmp)
if let first = store.tracks.first {
    let fileGenre = first.genre
    store.setGenre("Test Genre", for: first.path)
    check("tracks show the override", store.tracks.first?.genre == "Test Genre")
    check("track(at:) shows the override", store.track(at: first.path)?.genre == "Test Genre")
    check("override is saved", GenreOverrides.load(from: tmp).genre(for: first.path) == "Test Genre")
    check("a new store reads it", LibraryStore(overridesURL: tmp).track(at: first.path)?.genre == "Test Genre")
    store.setGenre(nil, for: first.path)
    check("clearing brings back the file's genre", store.track(at: first.path)?.genre == fileGenre)
} else {
    print("  skip: library cache is empty")
}
try? FileManager.default.removeItem(at: tmp)

print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
