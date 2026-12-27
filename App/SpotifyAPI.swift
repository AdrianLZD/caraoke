import Foundation

struct Playback {
    let track: Track
    let progress: Double
    let isPlaying: Bool
}

@MainActor
enum SpotifyAPI {
    private struct Picture: Decodable {
        let url: String
        let width: Double?

        /// La más pequeña que se ve bien; Spotify las ordena de mayor a menor.
        static func best(_ pictures: [Picture]?) -> String? {
            (pictures?.last { ($0.width ?? 0) >= 150 } ?? pictures?.first)?.url
        }
    }

    private struct Item: Decodable {
        struct Named: Decodable { let name: String }
        struct Album: Decodable { let name: String; let images: [Picture]? }
        let id: String?
        let name: String
        let duration_ms: Double
        let artists: [Named]?
        let album: Album?

        /// nil si es un podcast u otro contenido sin artista.
        var track: Track? {
            guard let artist = artists?.first?.name else { return nil }
            return Track(id: id ?? "\(artist)-\(name)", title: name, artist: artist,
                         album: album?.name ?? "", duration: duration_ms / 1000,
                         coverURL: Picture.best(album?.images))
        }
    }

    private struct Response: Decodable {
        let is_playing: Bool
        let progress_ms: Double?
        let item: Item?
    }

    /// Devuelve nil si no suena nada, o si suena un podcast o anuncio.
    static func currentPlayback() async throws -> Playback? {
        guard let data = try await get("me/player/currently-playing") else { return nil }
        let body = try JSONDecoder().decode(Response.self, from: data)
        guard let track = body.item?.track else { return nil }
        return Playback(track: track, progress: (body.progress_ms ?? 0) / 1000, isPlaying: body.is_playing)
    }

    /// nil = 204, sin contenido.
    private static func get(_ path: String, _ query: [String: String] = [:]) async throws -> Data? {
        let token = try await SpotifyAuth.shared.validToken()
        var parts = URLComponents(string: "https://api.spotify.com/v1/" + path)!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        switch http?.statusCode ?? 0 {
        case 200: return data
        case 204: return nil
        case 401:
            SpotifyAuth.shared.invalidateAccessToken()
            throw AppError.message("Renovando la sesión de Spotify…")
        case 403:
            throw AppError.message("Spotify negó el acceso. Revisa que tu cuenta esté en User Management y tenga Premium.")
        case 404: throw AppError.message("Spotify no comparte esta lista.")
        case 429:
            let wait = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30
            throw AppError.rateLimited(wait)
        case let code:
            throw AppError.message("Spotify respondió con error \(code).")
        }
    }

    // MARK: Biblioteca

    struct Playlist: Codable, Identifiable {
        let id: String
        let name: String
        let total: Int?
        let coverURL: String?
        /// Cambia cada vez que se modifica la playlist.
        let snapshot: String?
    }

    enum TrackList: Hashable {
        case liked
        case playlist(id: String, name: String)

        var key: String {
            switch self {
            case .liked: return "me-gusta"
            case .playlist(let id, _): return id
            }
        }

        var title: String {
            switch self {
            case .liked: return "Canciones que te gustan"
            case .playlist(_, let name): return name
            }
        }
    }

    /// Un elemento ilegible (por ejemplo, una canción retirada) no invalida toda la página.
    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    private struct Page<Element: Decodable>: Decodable {
        let items: [Lossy<Element>]
        let next: String?
    }

    /// Los Me gusta usan `track`; las playlists, `item`.
    private struct SavedItem: Decodable {
        let item: Lossy<Item>?
        let track: Lossy<Item>?
    }

    private struct PlaylistItem: Decodable {
        struct Owner: Decodable { let id: String }
        struct Count: Decodable { let total: Int? }
        let id: String
        let name: String
        let owner: Owner
        let collaborative: Bool?
        let items: Count?
        let images: [Picture]?
        let snapshot_id: String?
    }

    private struct User: Decodable { let id: String }

    /// Solo las propias y las colaborativas: Spotify no entrega las canciones de las demás.
    static func playlists() async throws -> [Playlist] {
        guard let data = try await getWaiting("me") else { return [] }
        let me = try JSONDecoder().decode(User.self, from: data).id
        let all: [PlaylistItem] = try await pages("me/playlists", limit: 50)
        return all.filter { $0.owner.id == me || $0.collaborative == true }
            .map { Playlist(id: $0.id, name: $0.name, total: $0.items?.total,
                            coverURL: Picture.best($0.images), snapshot: $0.snapshot_id) }
    }

    /// Canciones de la lista, sin repetidas ni podcasts.
    static func tracks(in list: TrackList) async throws -> [Track] {
        let saved: [SavedItem]
        switch list {
        case .liked: saved = try await pages("me/tracks", limit: 50)
        case .playlist(let id, _): saved = try await pages("playlists/\(id)/items", limit: 100)
        }
        var seen = Set<String>()
        var result: [Track] = []
        for entry in saved {
            guard let track = (entry.item?.value ?? entry.track?.value)?.track,
                  seen.insert(track.id).inserted else { continue }
            result.append(track)
        }
        return result
    }

    private static func pages<Element: Decodable>(_ path: String, limit: Int) async throws -> [Element] {
        var result: [Element] = []
        var offset = 0
        while true {
            try Task.checkCancellation()
            guard let data = try await getWaiting(path, ["limit": "\(limit)", "offset": "\(offset)"]) else {
                return result
            }
            let page = try JSONDecoder().decode(Page<Element>.self, from: data)
            result += page.items.compactMap { $0.value }
            guard page.next != nil, !page.items.isEmpty else { return result }
            offset += limit
        }
    }

    /// Ante un límite breve espera y reintenta; ante uno largo (cuota agotada) avisa.
    private static func getWaiting(_ path: String, _ query: [String: String] = [:]) async throws -> Data? {
        for _ in 0..<3 {
            do {
                return try await get(path, query)
            } catch AppError.rateLimited(let seconds) {
                guard seconds <= 15 else {
                    throw AppError.message("Spotify limitó las consultas. Intenta de nuevo en \(Int(seconds / 60) + 1) min.")
                }
                try await Task.sleep(for: .seconds(seconds + 0.5))
            }
        }
        throw AppError.message("Spotify pidió bajar el ritmo. Intenta de nuevo en un momento.")
    }
}
