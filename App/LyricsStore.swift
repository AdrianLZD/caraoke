import CryptoKit
import Foundation

/// Letra guardada en el iPhone. Sin líneas = se buscó y no existe letra sincronizada.
struct StoredLyrics: Codable, Equatable {
    let lines: [LyricLine]
    let checkedAt: Date
    /// nil en las letras guardadas antes de que existiera la biblioteca.
    let track: Track?
}

/// Guarda las letras en almacenamiento permanente: iOS no las borra para liberar espacio.
struct LyricsStore {
    static let shared = LyricsStore(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Letras", isDirectory: true))

    /// Tiempo que se recuerda que una canción no tiene letra.
    static let missingLifetime: TimeInterval = 24 * 3600

    let directory: URL

    func read(_ trackID: String) -> StoredLyrics? {
        guard let data = try? Data(contentsOf: file(trackID)) else { return nil }
        return try? JSONDecoder().decode(StoredLyrics.self, from: data)
    }

    func write(_ lyrics: StoredLyrics, for trackID: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(lyrics).write(to: file(trackID), options: .atomic)
    }

    /// Añade título, artista y portada a una letra guardada sin ellos.
    func identify(_ track: Track) {
        guard let stored = read(track.id),
              stored.track == nil || (stored.track?.coverURL == nil && track.coverURL != nil) else { return }
        try? write(StoredLyrics(lines: stored.lines, checkedAt: stored.checkedAt, track: track), for: track.id)
    }

    func remove(_ trackID: String) {
        try? FileManager.default.removeItem(at: file(trackID))
    }

    /// Todas las que tienen letra. Lee muchos archivos: no llamar desde el hilo principal.
    func all() -> [StoredLyrics] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let stored = try? JSONDecoder().decode(StoredLyrics.self, from: data),
                  !stored.lines.isEmpty else { return nil }
            return stored
        }
    }

    /// Con Wi-Fi siempre busca la última versión; con datos, solo si falta la letra.
    static func needsFetch(_ stored: StoredLyrics?, onWiFi: Bool, now: Date = Date()) -> Bool {
        guard let stored, !onWiFi else { return true }
        return stored.lines.isEmpty && now.timeIntervalSince(stored.checkedAt) > missingLifetime
    }

    private func file(_ trackID: String) -> URL {
        let name = SHA256.hash(data: Data(trackID.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name + ".json")
    }
}
