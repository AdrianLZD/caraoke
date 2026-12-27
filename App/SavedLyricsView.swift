import SwiftUI

/// Todas las letras guardadas, con búsqueda por título, artista o frase.
struct SavedLyricsView: View {
    private struct Result: Identifiable {
        let track: Track
        var line: String?
        var id: String { track.id }
    }

    @State private var items: [SearchableLyrics]?
    /// Letras de versiones anteriores de la app, guardadas sin título.
    @State private var unnamed = 0
    @State private var query = ""

    var body: some View {
        List {
            if let items {
                let results = search(items)
                Section {
                    ForEach(results) { result in
                        NavigationLink(value: result.track) {
                            TrackRow(track: result.track, detail: result.line)
                        }
                    }
                    .onDelete { offsets in delete(offsets.map { results[$0].id }) }
                } header: {
                    Text(results.count == 1 ? "1 letra" : "\(results.count) letras")
                } footer: {
                    if unnamed > 0 && query.isEmpty {
                        Text("Hay \(unnamed) más sin título. Aparecerán al abrir la playlist donde están o cuando suenen.")
                    }
                }
            } else {
                ProgressView()
            }
        }
        .overlay {
            if let items, items.isEmpty, unnamed == 0 {
                ContentUnavailableView("Aún no hay letras", systemImage: "text.quote",
                                       description: Text("Descárgalas desde una playlist o reproduce una canción."))
            }
        }
        .navigationTitle("Letras descargadas")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Título, artista o frase")
        .toolbar { EditButton() }
        .task { await load() }
    }

    private func search(_ items: [SearchableLyrics]) -> [Result] {
        let text = SearchableLyrics.normalize(query)
        guard !text.isEmpty else { return items.map { Result(track: $0.track) } }
        return items.compactMap { item -> Result? in
            switch item.match(text) {
            case .name: return Result(track: item.track)
            case .phrase(let line): return Result(track: item.track, line: line.map { "«\($0)»" })
            case nil: return nil
            }
        }
    }

    private func load() async {
        let (loaded, missingName) = await Task.detached { () -> ([SearchableLyrics], Int) in
            let all = LyricsStore.shared.all()
            let named = all.compactMap { stored in
                stored.track.map { SearchableLyrics(track: $0, lines: stored.lines) }
            }
            .sorted { $0.track.title.localizedStandardCompare($1.track.title) == .orderedAscending }
            return (named, all.count - named.count)
        }.value
        items = loaded
        unnamed = missingName
    }

    private func delete(_ ids: [String]) {
        for id in ids { LyricsDownloader.shared.delete(id) }
        items?.removeAll { ids.contains($0.id) }
    }
}
