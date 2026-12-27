import SwiftUI

/// Pestaña Biblioteca: letras guardadas, Me gusta y playlists propias.
struct LibraryView: View {
    private enum Route: Hashable { case savedLyrics }

    @ObservedObject private var auth = SpotifyAuth.shared
    @ObservedObject private var library = Library.shared
    @ObservedObject private var downloader = LyricsDownloader.shared
    @State private var query = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    Section {
                        NavigationLink(value: Route.savedLyrics) {
                            Label("Letras descargadas", systemImage: "arrow.down.circle.fill")
                        }
                    }
                    if auth.canReadLibrary { lists } else { reconnect }
                } else {
                    results
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
            }
            .navigationTitle("Biblioteca")
            .searchable(text: $query, prompt: "Playlist o canción")
            .navigationDestination(for: Route.self) { _ in SavedLyricsView() }
            .navigationDestination(for: SpotifyAPI.TrackList.self) { TracksView(list: $0) }
            .navigationDestination(for: Track.self) { LyricsReaderView(track: $0) }
            .task(id: auth.canReadLibrary) { await load() }
            // En una tarea aparte: actualizar la vista podría cancelar el gesto a medias.
            .refreshable { await Task { await load(force: true) }.value }
        }
    }

    private var reconnect: some View {
        Section {
            Button("Dar permiso en Spotify") {
                Task { @MainActor in
                    error = nil
                    do { try await auth.login() } catch { self.error = error.localizedDescription }
                }
            }
        } footer: {
            Text("Falta permiso para ver tus playlists y tus Me gusta. Es solo de lectura.")
        }
    }

    @ViewBuilder private var lists: some View {
        Section {
            NavigationLink(value: SpotifyAPI.TrackList.liked) {
                ListRow(title: SpotifyAPI.TrackList.liked.title, cover: nil, symbol: "heart.fill",
                        total: nil, progress: progress(SpotifyAPI.TrackList.liked.key))
            }
        }
        Section {
            if let playlists = library.playlists?.playlists {
                ForEach(playlists) { row($0) }
            } else if error == nil {
                ProgressView()
            }
        } header: {
            Text("Tus playlists")
        } footer: {
            Text("Spotify solo comparte las canciones de tus playlists. Para otra lista, copia sus canciones a una tuya.")
        }
    }

    /// Solo busca canciones en las listas que ya se abrieron.
    @ViewBuilder private var results: some View {
        let text = SearchableLyrics.normalize(query)
        let playlists = (library.playlists?.playlists ?? []).filter {
            SearchableLyrics.normalize($0.name).contains(text)
        }
        let tracks = library.allTracks.filter {
            SearchableLyrics.normalize($0.title + " " + $0.artist).contains(text)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        if !playlists.isEmpty {
            Section("Playlists") { ForEach(playlists) { row($0) } }
        }
        if !tracks.isEmpty {
            Section("Canciones") {
                ForEach(tracks.prefix(100)) { track in
                    NavigationLink(value: track) {
                        HStack {
                            TrackRow(track: track)
                            StatusIcon(status: downloader.status[track.id])
                        }
                    }
                }
            }
        }
        if playlists.isEmpty && tracks.isEmpty {
            Text("Sin resultados. Las canciones se buscan en las listas que ya abriste.").foregroundStyle(.secondary)
        }
    }

    private func row(_ playlist: SpotifyAPI.Playlist) -> some View {
        NavigationLink(value: SpotifyAPI.TrackList.playlist(id: playlist.id, name: playlist.name)) {
            ListRow(title: playlist.name, cover: playlist.coverURL, symbol: "music.note.list",
                    total: playlist.total, progress: progress(playlist.id))
        }
    }

    /// nil hasta abrir la lista por primera vez: antes no se sabe qué canciones tiene.
    private func progress(_ key: String) -> ListRow.Progress? {
        guard let tracks = library.lists[key]?.tracks else { return nil }
        var saved = 0
        var missing = 0
        for track in tracks {
            switch downloader.status[track.id] {
            case .saved: saved += 1
            case .missing: missing += 1
            case nil: break
            }
        }
        return ListRow.Progress(saved: saved, missing: missing, total: tracks.count)
    }

    private func load(force: Bool = false) async {
        guard auth.canReadLibrary else { return }
        error = nil
        do {
            try await library.loadPlaylists(force: force)
        } catch {
            guard !Task.isCancelled else { return }
            let prefix = library.playlists == nil ? "" : "Se muestra lo guardado. "
            self.error = prefix + error.localizedDescription
        }
    }
}

private struct ListRow: View {
    struct Progress {
        let saved: Int
        let missing: Int
        let total: Int
    }

    let title: String
    let cover: String?
    let symbol: String
    let total: Int?
    let progress: Progress?

    var body: some View {
        HStack(spacing: 12) {
            CoverView(url: cover, symbol: symbol, size: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).lineLimit(1)
                if let progress, progress.total > 0 {
                    Text("\(progress.saved) de \(progress.total) letras")
                        .font(.footnote).foregroundStyle(.secondary)
                    if progress.saved + progress.missing < progress.total {
                        ProgressView(value: Double(progress.saved + progress.missing), total: Double(progress.total))
                    }
                } else if let total {
                    Text(total == 1 ? "1 canción" : "\(total) canciones")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let progress, progress.total > 0, progress.saved + progress.missing == progress.total {
                Spacer()
                StatusIcon(status: .saved)
            }
        }
    }
}

struct TrackRow: View {
    let track: Track
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            CoverView(url: track.coverURL)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                Text(track.artist).font(.footnote).foregroundStyle(.secondary)
                if let detail { Text(detail).font(.footnote).foregroundStyle(.green) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

struct StatusIcon: View {
    let status: LyricsDownloader.Status?

    var body: some View {
        switch status {
        case .saved:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Descargada")
        case .missing:
            Text("Sin letra").font(.footnote).foregroundStyle(.secondary)
        case nil:
            Image(systemName: "circle.dashed").foregroundStyle(.secondary).accessibilityLabel("Falta descargar")
        }
    }
}

/// Canciones de una lista, con filtros y descarga.
struct TracksView: View {
    private enum Filter: String, CaseIterable {
        case all = "Todas", saved = "Con letra", pending = "Faltan", missing = "Sin letra"
    }

    let list: SpotifyAPI.TrackList
    @ObservedObject private var library = Library.shared
    @ObservedObject private var downloader = LyricsDownloader.shared
    @State private var filter = Filter.all
    @State private var query = ""
    @State private var error: String?

    private var tracks: [Track]? { library.lists[list.key]?.tracks }

    var body: some View {
        List {
            Section { summary }
            if let tracks, !tracks.isEmpty {
                Section {
                    Picker("Mostrar", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    let visible = filtered(tracks)
                    ForEach(visible) { row($0) }
                    if visible.isEmpty { Text("No hay canciones aquí.").foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Título o artista")
        .task { await load() }
        .refreshable { await Task { await load(force: true) }.value }
    }

    @ViewBuilder private var summary: some View {
        if downloader.isRunning {
            ProgressView(value: Double(downloader.done), total: Double(max(downloader.total, 1))) {
                Text("Descargando «\(downloader.title)»")
            } currentValueLabel: {
                Text("\(downloader.done) de \(downloader.total)")
            }
            Text("Deja la app abierta. Si se interrumpe, después continúa donde quedó.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("Detener descarga", role: .destructive) { downloader.cancel() }
        } else if let tracks {
            let pending = downloader.pending(in: tracks).count
            if tracks.isEmpty {
                Text("Esta lista no tiene canciones.")
            } else if pending == 0 {
                Label("Todo descargado", systemImage: "checkmark.circle.fill")
            } else {
                Button(pending == 1 ? "Descargar la que falta" : "Descargar las \(pending) que faltan",
                       systemImage: "arrow.down.circle") {
                    downloader.start(tracks, title: list.title)
                }
            }
        } else if error == nil {
            HStack(spacing: 8) {
                ProgressView()
                Text("Cargando canciones…")
            }
        }
        if !downloader.message.isEmpty && downloader.title == list.title {
            Text(downloader.message).font(.footnote)
        }
        if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
    }

    private func row(_ track: Track) -> some View {
        NavigationLink(value: track) {
            HStack {
                TrackRow(track: track)
                if downloader.status[track.id] == nil && !downloader.isRunning {
                    Button("Descargar", systemImage: "arrow.down.circle") {
                        downloader.start([track], title: list.title)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                } else {
                    StatusIcon(status: downloader.status[track.id])
                }
            }
        }
    }

    private func filtered(_ tracks: [Track]) -> [Track] {
        let text = SearchableLyrics.normalize(query)
        return tracks.filter { track in
            let status = downloader.status[track.id]
            switch filter {
            case .all: break
            case .saved: guard status == .saved else { return false }
            case .pending: guard status == nil else { return false }
            case .missing: guard status == .missing else { return false }
            }
            return text.isEmpty || SearchableLyrics.normalize(track.title + " " + track.artist).contains(text)
        }
    }

    private func load(force: Bool = false) async {
        error = nil
        do {
            try await library.loadTracks(of: list, force: force)
        } catch {
            guard !Task.isCancelled else { return }
            self.error = (tracks == nil ? "" : "Se muestra lo guardado. ") + error.localizedDescription
        }
    }
}
