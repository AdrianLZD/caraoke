import ActivityKit

/// Datos que la app envía a la tarjeta de CarPlay y la pantalla bloqueada.
struct LyricsAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var current: String
        var next: String
        var isPlaying: Bool
    }
}
