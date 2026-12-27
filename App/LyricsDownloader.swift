import Combine
import UIKit

/// Descarga por adelantado las letras de una lista, una por una.
@MainActor
final class LyricsDownloader: ObservableObject {
    static let shared = LyricsDownloader()

    enum Status { case saved, missing }

    @Published private(set) var isRunning = false
    @Published private(set) var title = ""
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var message = ""
    /// Estado por id de canción; sin valor = pendiente de buscar.
    @Published private(set) var status: [String: Status] = [:]

    private var task: Task<Void, Never>?

    private init() {}

    /// Descarga una canción sin esperar turno.
    func downloadNow(_ track: Track) async throws {
        let lines = try await LyricsService.fetch(track, lyricaURL: Self.server)
        mark(track.id, hasLyrics: !lines.isEmpty)
    }

    func mark(_ trackID: String, hasLyrics: Bool) { status[trackID] = hasLyrics ? .saved : .missing }

    func delete(_ trackID: String) {
        LyricsStore.shared.remove(trackID)
        status[trackID] = nil
    }

    private static var server: String {
        SyncEngine.shared.lyricaURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Lee del disco qué canciones ya se buscaron y les pone nombre si no lo tenían.
    func refreshStatus(of tracks: [Track]) async {
        let before = status
        let found = await Task.detached { () -> [String: Status] in
            var result: [String: Status] = [:]
            for track in tracks {
                // Si ya toca volver a buscarla, cuenta como pendiente.
                guard let stored = LyricsStore.shared.read(track.id),
                      !LyricsStore.needsFetch(stored, onWiFi: false) else { continue }
                result[track.id] = stored.lines.isEmpty ? .missing : .saved
                if stored.track?.coverURL == nil { LyricsStore.shared.identify(track) }
            }
            return result
        }.value
        var updated = status
        // Lo que cambió mientras se leía el disco (una descarga, un borrado) es más reciente.
        for track in tracks where status[track.id] == before[track.id] { updated[track.id] = found[track.id] }
        status = updated
    }

    func pending(in tracks: [Track]) -> [Track] { tracks.filter { status[$0.id] == nil } }

    /// Omite lo ya guardado, así que volver a empezar continúa donde quedó.
    func start(_ tracks: [Track], title: String) {
        guard !isRunning else { return }
        let queue = pending(in: tracks)
        guard !queue.isEmpty else { return }
        self.title = title
        done = 0
        total = queue.count
        message = ""
        isRunning = true
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task { [weak self] in await self?.run(queue) }
    }

    func cancel() { task?.cancel() }

    private func run(_ queue: [Track]) async {
        var missing = 0
        var failed = 0
        var failuresInARow = 0
        var problem: String?

        songs: for track in queue {
            var attempts = 0
            while true {
                if Task.isCancelled { break songs }
                do {
                    let lines = try await LyricsService.fetch(track, lyricaURL: Self.server, bulk: true)
                    mark(track.id, hasLyrics: !lines.isEmpty)
                    if lines.isEmpty { missing += 1 }
                    failuresInARow = 0
                    break
                } catch AppError.rateLimited(let seconds) where attempts < 3 {
                    attempts += 1
                    message = "LRCLIB pidió esperar \(Int(seconds.rounded(.up))) s…"
                    try? await Task.sleep(for: .seconds(seconds * Double.random(in: 1.05...1.3)))
                    message = ""
                } catch {
                    if Task.isCancelled { break songs }
                    failed += 1
                    failuresInARow += 1
                    problem = error.localizedDescription
                    break
                }
            }
            // Probablemente no hay internet: no tiene caso recorrer toda la lista.
            if failuresInARow >= 5 { break }
            done += 1
        }

        if Task.isCancelled {
            message = "Descarga detenida. Lo ya descargado se conserva."
        } else if failuresInARow >= 5 {
            message = "Descarga interrumpida: \(problem ?? "falló la red") Vuelve a intentarlo para continuar."
        } else {
            message = "Listo: \(total - missing - failed) con letra, \(missing) sin letra"
                + (failed > 0 ? ", \(failed) fallaron." : ".")
        }
        isRunning = false
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
