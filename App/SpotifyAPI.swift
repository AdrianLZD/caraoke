import Foundation

struct Track: Equatable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
}

struct Playback {
    let track: Track
    let progress: Double
    let isPlaying: Bool
}

@MainActor
enum SpotifyAPI {
    private struct Response: Decodable {
        struct Named: Decodable { let name: String }
        struct Item: Decodable {
            let id: String?
            let name: String
            let duration_ms: Double
            let artists: [Named]?
            let album: Named?
        }
        let is_playing: Bool
        let progress_ms: Double?
        let item: Item?
    }

    /// Devuelve nil si no suena nada, o si suena un podcast o anuncio.
    static func currentPlayback() async throws -> Playback? {
        let token = try await SpotifyAuth.shared.validToken()
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/currently-playing")!)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        switch http?.statusCode ?? 0 {
        case 200: break
        case 204: return nil
        case 401:
            SpotifyAuth.shared.invalidateAccessToken()
            throw AppError.message("Renovando la sesión de Spotify…")
        case 403:
            throw AppError.message("Spotify negó el acceso. Revisa que tu cuenta esté en User Management y tenga Premium.")
        case 429:
            let wait = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30
            throw AppError.rateLimited(wait)
        case let code:
            throw AppError.message("Spotify respondió con error \(code).")
        }

        let body = try JSONDecoder().decode(Response.self, from: data)
        guard let item = body.item, let artist = item.artists?.first?.name else { return nil }
        let track = Track(
            id: item.id ?? "\(artist)-\(item.name)",
            title: item.name,
            artist: artist,
            album: item.album?.name ?? "",
            duration: item.duration_ms / 1000)
        return Playback(track: track, progress: (body.progress_ms ?? 0) / 1000, isPlaying: body.is_playing)
    }
}
