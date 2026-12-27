import Foundation

// Prueba rápida: swiftc App/LRC.swift App/Track.swift App/LyricsStore.swift App/LyricsSearch.swift Tests/main.swift -o t && ./t
let sample = """
[ar:Prueba]
[00:10.50] uno
[00:05.00][00:20.250] coro
[01:00]
"""
let lines = LRC.parse(sample)
precondition(lines.map(\.time) == [5, 10.5, 20.25, 60], "tiempos: \(lines)")
precondition(lines.map(\.text) == ["coro", "uno", "coro", ""], "textos: \(lines)")
precondition(LRC.index(in: lines, at: 0) == nil)
precondition(LRC.index(in: lines, at: 5) == 0)
precondition(LRC.index(in: lines, at: 19) == 1)
precondition(LRC.index(in: lines, at: 999) == 3)
precondition(LRC.index(in: [], at: 3) == nil)
print("Pruebas del lector de letras: OK")

let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let store = LyricsStore(directory: folder)
let now = Date()
precondition(store.read("a") == nil)
let song = Track(id: "a", title: "Canción", artist: "Ñandú", album: "", duration: 60, coverURL: nil)
let saved = StoredLyrics(lines: lines, checkedAt: now, track: nil)
try store.write(saved, for: "a")
precondition(store.read("a")?.lines == lines)
precondition(store.read("b") == nil)
store.identify(song)
precondition(store.read("a")?.track == song && store.read("a")?.lines == lines)
// Los archivos de la versión anterior no tienen `track` y se deben seguir leyendo.
let old = #"{"lines":[{"time":1,"text":"x"}],"checkedAt":0}"#
let decoded = try JSONDecoder().decode(StoredLyrics.self, from: Data(old.utf8))
precondition(decoded.track == nil && decoded.lines.count == 1)
try store.write(StoredLyrics(lines: [], checkedAt: now, track: song), for: "vacía")
precondition(store.all().count == 1)
let withCover = Track(id: "a", title: "Canción", artist: "Ñandú", album: "", duration: 60, coverURL: "https://x")
store.identify(withCover)
store.identify(song)
precondition(store.read("a")?.track == withCover, "la portada no debe perderse")
let relinked = Track(id: "z", title: "Canción", artist: "Ñandú", album: "Otro", duration: 60.4, coverURL: nil)
let live = Track(id: "y", title: "Canción", artist: "Ñandú", album: "En vivo", duration: 75, coverURL: nil)
precondition(song.isSameSong(as: relinked) && !song.isSameSong(as: live))
store.remove("a")
precondition(store.read("a") == nil)
try FileManager.default.removeItem(at: folder)

// Wi-Fi: siempre busca. Datos: solo si falta, o si hace más de un día no había letra.
let missing = StoredLyrics(lines: [], checkedAt: now, track: nil)
precondition(LyricsStore.needsFetch(nil, onWiFi: false, now: now))
precondition(LyricsStore.needsFetch(saved, onWiFi: true, now: now))
precondition(!LyricsStore.needsFetch(saved, onWiFi: false, now: now.addingTimeInterval(1e7)))
precondition(!LyricsStore.needsFetch(missing, onWiFi: false, now: now))
precondition(LyricsStore.needsFetch(missing, onWiFi: false, now: now.addingTimeInterval(90_000)))
print("Pruebas del almacén de letras: OK")

let searchable = SearchableLyrics(track: song, lines: [
    LyricLine(time: 1, text: "Camión, ¿dónde estás?"), LyricLine(time: 2, text: "Vuelve ya")])
func find(_ query: String) -> SearchableLyrics.Match? { searchable.match(SearchableLyrics.normalize(query)) }
precondition(find("CANCION") == .name)
precondition(find("ñandu") == .name)
precondition(find("camion donde") == .phrase(line: "Camión, ¿dónde estás?"))
precondition(find("estás vuelve") == .phrase(line: nil))
precondition(find("tren") == nil)
print("Pruebas de la búsqueda: OK")
