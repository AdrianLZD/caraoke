import Foundation

struct Track: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let coverURL: String?

    /// Spotify puede dar ids distintos a la misma grabación según de dónde venga el dato.
    func isSameSong(as other: Track) -> Bool {
        id == other.id || (title == other.title && abs(duration - other.duration) < 2)
    }
}
