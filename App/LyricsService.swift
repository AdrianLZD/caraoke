import CryptoKit
import Foundation

/// Busca en caché, luego en LRCLIB y por último en tu servidor Lyrica (opcional).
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

    /// Arreglo vacío = no existe letra sincronizada. Lanza error si falló la red.
    static func lines(for track: Track, lyricaURL: String) async throws -> [LyricLine] {
        let file = cacheFile(track)
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([LyricLine].self, from: data) {
            return saved
        }

        var networkError: Error?
        var found: [LyricLine] = []
        do { found = try await fromLRCLIB(track) } catch { networkError = error }
        if found.isEmpty && !lyricaURL.isEmpty {
            do { found = try await fromLyrica(track, base: lyricaURL) } catch { networkError = networkError ?? error }
        }
        if !found.isEmpty {
            try? JSONEncoder().encode(found).write(to: file)
            return found
        }
        if let networkError { throw networkError }
        return []
    }

    private static func fromLRCLIB(_ track: Track) async throws -> [LyricLine] {
        let exact = [
            "track_name": track.title,
            "artist_name": track.artist,
            "album_name": track.album,
            "duration": String(Int(track.duration.rounded()))
        ]
        if let data = try await get("https://lrclib.net/api/get", exact),
           let entry = try? JSONDecoder().decode(Entry.self, from: data),
           let text = entry.syncedLyrics {
            let lines = LRC.parse(text)
            if !lines.isEmpty { return lines }
        }

        // Sin coincidencia exacta: busca otra edición con duración casi igual,
        // porque una versión distinta quedaría desfasada.
        let title = track.title.components(separatedBy: " - ").first ?? track.title
        guard let data = try await get("https://lrclib.net/api/search",
                                       ["track_name": title, "artist_name": track.artist]),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        let best = entries
            .filter { !($0.syncedLyrics ?? "").isEmpty && abs(($0.duration ?? 0) - track.duration) <= 3 }
            .min { abs(($0.duration ?? 0) - track.duration) < abs(($1.duration ?? 0) - track.duration) }
        return LRC.parse(best?.syncedLyrics ?? "")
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
        request.setValue("LetrasCar/1.0 (uso personal)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard status == 200 else { throw AppError.message("El servidor de letras respondió \(status).") }
        return data
    }

    private static func cacheFile(_ track: Track) -> URL {
        let name = SHA256.hash(data: Data(track.id.utf8)).map { String(format: "%02x", $0) }.joined()
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(name + ".json")
    }
}
