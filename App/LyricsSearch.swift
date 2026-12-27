import Foundation

/// Letra guardada, preparada para buscar por título, artista o frase.
struct SearchableLyrics: Identifiable {
    enum Match: Equatable {
        case name
        /// La frase está en la letra; `line` es la línea donde aparece, si cabe en una sola.
        case phrase(line: String?)
    }

    let track: Track
    private let lines: [String]
    private let name: String
    private let text: String

    var id: String { track.id }

    init(track: Track, lines: [LyricLine]) {
        self.track = track
        self.lines = lines.map(\.text)
        name = Self.normalize(track.title + " " + track.artist)
        text = Self.normalize(self.lines.joined(separator: " "))
    }

    /// `query` ya debe venir normalizada.
    func match(_ query: String) -> Match? {
        if name.contains(query) { return .name }
        guard text.contains(query) else { return nil }
        return .phrase(line: lines.first { Self.normalize($0).contains(query) })
    }

    /// Ignora mayúsculas, acentos, puntuación y saltos de línea.
    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
