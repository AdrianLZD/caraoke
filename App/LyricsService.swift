import Foundation

/// Busca en LRCLIB y, si no está, en tu servidor Lyrica (opcional).
enum LyricsService {
    private struct Entry: Decodable {
        let duration: Double?
        let syncedLyrics: String?
    }

    private struct LyricaResponse: Decodable {
        struct Line: Decodable { let text: String; let start_time: Double }
        struct Payload: Decodable { let timed_lyrics: [Line]? }
        let data: Payload?
    }

    /// LRCLIB limita las peticiones por minuto y exige respetar la espera que indique.
    private actor Gate {
        private var nextSlot = Date.distantPast
        private var blockedUntil = Date.distantPast

        func enter(bulk: Bool) async throws {
            if bulk {
                let slot = max(Date(), nextSlot)
                nextSlot = slot.addingTimeInterval(0.8)
                try await Task.sleep(for: .seconds(max(0, slot.timeIntervalSinceNow)))
            }
            let wait = blockedUntil.timeIntervalSinceNow
            if wait > 0 { throw AppError.rateLimited(wait) }
        }

        func block(for seconds: TimeInterval) {
            blockedUntil = max(blockedUntil, Date().addingTimeInterval(seconds))
        }
    }

    private static let gate = Gate()

    /// Busca en internet y guarda el resultado. Arreglo vacío = no existe letra sincronizada.
    /// Lanza error si falló la red. `bulk` espacia las peticiones para no saturar LRCLIB.
    static func fetch(_ track: Track, lyricaURL: String, bulk: Bool = false) async throws -> [LyricLine] {
        let store = LyricsStore.shared
        let stored = store.read(track.id)
        let saved = stored?.lines ?? []

        var networkError: Error?
        var found: [LyricLine] = []
        do {
            found = try await fromLRCLIB(track, bulk: bulk)
        } catch {
            // Sin respuesta de LRCLIB, la copia guardada vale más que la de respaldo.
            if bulk || !saved.isEmpty { throw error }
            networkError = error
        }
        if found.isEmpty && saved.isEmpty && !lyricaURL.isEmpty {
            do { found = try await fromLyrica(track, base: lyricaURL) } catch { networkError = networkError ?? error }
        }
        if found.isEmpty, let networkError { throw networkError }
        // Si la letra desapareció del servidor, conserva la que ya había.
        let result = found.isEmpty ? saved : found
        // Los avisos de Spotify no traen portada: no pierdas la que ya se conocía.
        let details = track.coverURL == nil ? stored?.track ?? track : track
        try? store.write(StoredLyrics(lines: result, checkedAt: Date(), track: details), for: track.id)
        return result
    }

    private static func fromLRCLIB(_ track: Track, bulk: Bool) async throws -> [LyricLine] {
        let exact = [
            "track_name": track.title,
            "artist_name": track.artist,
            "album_name": track.album,
            "duration": String(Int(track.duration.rounded()))
        ]
        if let data = try await getLRCLIB("get", exact, bulk: bulk),
           let entry = try? JSONDecoder().decode(Entry.self, from: data),
           let text = entry.syncedLyrics {
            let lines = LRC.parse(text)
            if !lines.isEmpty { return lines }
        }

        // Sin coincidencia exacta: busca otra edición con duración casi igual,
        // porque una versión distinta quedaría desfasada.
        let title = track.title.components(separatedBy: " - ").first ?? track.title
        guard let data = try await getLRCLIB("search", ["track_name": title, "artist_name": track.artist],
                                             bulk: bulk) else { return [] }
        // Una respuesta ilegible es un fallo; no significa que la canción no tenga letra.
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        let best = entries
            .filter { !($0.syncedLyrics ?? "").isEmpty && abs(($0.duration ?? 0) - track.duration) <= 3 }
            .min { abs(($0.duration ?? 0) - track.duration) < abs(($1.duration ?? 0) - track.duration) }
        return LRC.parse(best?.syncedLyrics ?? "")
    }

    private static func getLRCLIB(_ endpoint: String, _ query: [String: String], bulk: Bool) async throws -> Data? {
        try await gate.enter(bulk: bulk)
        do {
            return try await get("https://lrclib.net/api/" + endpoint, query)
        } catch AppError.rateLimited(let seconds) {
            await gate.block(for: seconds)
            throw AppError.rateLimited(seconds)
        }
    }

    private static func fromLyrica(_ track: Track, base: String) async throws -> [LyricLine] {
        let root = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let data = try await get(root + "/lyrics/", [
            "artist": track.artist, "song": track.title, "timestamps": "true"
        ]) else { return [] }
        let lines = (try? JSONDecoder().decode(LyricaResponse.self, from: data))?.data?.timed_lyrics ?? []
        return lines.map { LyricLine(time: $0.start_time / 1000, text: $0.text) }.sorted { $0.time < $1.time }
    }

    /// nil = 404.
    private static func get(_ address: String, _ query: [String: String]) async throws -> Data? {
        guard var parts = URLComponents(string: address) else {
            throw AppError.message("La dirección del servidor de letras no es válida.")
        }
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else {
            throw AppError.message("La dirección del servidor de letras no es válida.")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        // Sin esto, "la última versión" podría salir de la caché de red.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("LetrasCar/1.0 (uso personal)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if status == 404 { return nil }
        if status == 429 {
            throw AppError.rateLimited(Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30)
        }
        guard status == 200 else { throw AppError.message("El servidor de letras respondió \(status).") }
        return data
    }
}
