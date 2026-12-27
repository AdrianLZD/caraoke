import Foundation

// Prueba rápida: swiftc App/LRC.swift App/LyricsStore.swift Tests/main.swift -o t && ./t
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
let saved = StoredLyrics(lines: lines, checkedAt: now)
try store.write(saved, for: "a")
precondition(store.read("a")?.lines == lines)
precondition(store.read("b") == nil)
try FileManager.default.removeItem(at: folder)

// Wi-Fi: siempre busca. Datos: solo si falta, o si hace más de un día no había letra.
let missing = StoredLyrics(lines: [], checkedAt: now)
precondition(LyricsStore.needsFetch(nil, onWiFi: false, now: now))
precondition(LyricsStore.needsFetch(saved, onWiFi: true, now: now))
precondition(!LyricsStore.needsFetch(saved, onWiFi: false, now: now.addingTimeInterval(1e7)))
precondition(!LyricsStore.needsFetch(missing, onWiFi: false, now: now))
precondition(LyricsStore.needsFetch(missing, onWiFi: false, now: now.addingTimeInterval(90_000)))
print("Pruebas del almacén de letras: OK")
