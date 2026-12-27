import Combine
import Foundation

/// Playlists y canciones guardadas en el iPhone: abren al instante, sin conexión
/// y con pocas consultas a Spotify, que limita su número.
@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    struct SavedPlaylists: Codable {
        let playlists: [SpotifyAPI.Playlist]
        let loadedAt: Date
    }

    struct SavedList: Codable {
        let tracks: [Track]
        /// Versión de la playlist en Spotify; si no cambia, no hace falta pedirla otra vez.
        let snapshot: String?
        let loadedAt: Date
    }

    @Published private(set) var playlists: SavedPlaylists?
    @Published private(set) var lists: [String: SavedList] = [:]

    private static let lifetime: TimeInterval = 3600
    private var restoreTask: Task<Void, Never>?

    private init() {}

    /// Todas las canciones conocidas, sin repetir.
    var allTracks: [Track] {
        var seen = Set<String>()
        return lists.values.flatMap(\.tracks).filter { seen.insert($0.id).inserted }
    }

    /// Consulta Spotify solo si lo guardado tiene más de una hora, o si se pide.
    func loadPlaylists(force: Bool = false) async throws {
        await restore()
        if let playlists, !force, Date().timeIntervalSince(playlists.loadedAt) < Self.lifetime { return }
        let loaded = SavedPlaylists(playlists: try await SpotifyAPI.playlists(), loadedAt: Date())
        playlists = loaded
        Self.write(loaded, to: "playlists")

        // Olvida las playlists que ya no existen. Sus letras se conservan.
        let current = Set(loaded.playlists.map(\.id) + [SpotifyAPI.TrackList.liked.key])
        for key in lists.keys where !current.contains(key) {
            lists[key] = nil
            try? FileManager.default.removeItem(at: Self.file("lista-" + key))
        }
    }

    func loadTracks(of list: SpotifyAPI.TrackList, force: Bool = false) async throws {
        await restore()
        let snapshot = playlists?.playlists.first { $0.id == list.key }?.snapshot
        if let saved = lists[list.key], !force {
            let fresh = snapshot.map { $0 == saved.snapshot }
                ?? (Date().timeIntervalSince(saved.loadedAt) < Self.lifetime)
            if fresh { return }
        }
        let tracks = try await SpotifyAPI.tracks(in: list)
        await LyricsDownloader.shared.refreshStatus(of: tracks)
        let loaded = SavedList(tracks: tracks, snapshot: snapshot, loadedAt: Date())
        lists[list.key] = loaded
        Self.write(loaded, to: "lista-" + list.key)
    }

    /// Al desconectar Spotify se borran las listas, no las letras.
    func clear() {
        playlists = nil
        lists = [:]
        try? FileManager.default.removeItem(at: Self.directory)
    }

    private func restore() async {
        if let restoreTask { return await restoreTask.value }
        let task = Task { await self.readFromDisk() }
        restoreTask = task
        await task.value
    }

    private func readFromDisk() async {
        let (saved, tracks) = await Task.detached { () -> (SavedPlaylists?, [String: SavedList]) in
            let saved = Self.read(SavedPlaylists.self, from: "playlists")
            var tracks: [String: SavedList] = [:]
            for key in (saved?.playlists.map(\.id) ?? []) + [SpotifyAPI.TrackList.liked.key] {
                tracks[key] = Self.read(SavedList.self, from: "lista-" + key)
            }
            return (saved, tracks)
        }.value
        playlists = saved
        lists = tracks
        await LyricsDownloader.shared.refreshStatus(of: allTracks)
    }

    // MARK: Archivos

    nonisolated private static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Biblioteca", isDirectory: true)
    }

    nonisolated private static func file(_ name: String) -> URL {
        directory.appendingPathComponent(name + ".json")
    }

    nonisolated private static func read<Value: Decodable>(_ type: Value.Type, from name: String) -> Value? {
        guard let data = try? Data(contentsOf: file(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    nonisolated private static func write<Value: Encodable>(_ value: Value, to name: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: file(name), options: .atomic)
    }
}
