import SwiftUI

/// Me gusta y playlists propias, para descargar sus letras por adelantado.
struct LibraryView: View {
    @ObservedObject private var auth = SpotifyAuth.shared
    @Environment(\.dismiss) private var dismiss
    @State private var playlists: [SpotifyAPI.Playlist]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if auth.canReadLibrary { library } else { reconnect }
                if let error { Text(error).foregroundStyle(.orange) }
            }
            .navigationTitle("Descargar letras")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Listo") { dismiss() } }
            .navigationDestination(for: SpotifyAPI.TrackList.self) { TracksView(list: $0) }
            .task(id: auth.canReadLibrary) { if playlists == nil { await load() } }
            .refreshable { await load() }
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

    @ViewBuilder private var library: some View {
        Section {
            NavigationLink(value: SpotifyAPI.TrackList.liked) {
                Label("Canciones que te gustan", systemImage: "heart.fill")
            }
        }
        Section {
            if let playlists {
                ForEach(playlists) { playlist in
                    NavigationLink(value: SpotifyAPI.TrackList.playlist(id: playlist.id, name: playlist.name)) {
                        LabeledContent(playlist.name, value: playlist.total.map { "\($0)" } ?? "")
                    }
                }
            } else if error == nil {
                ProgressView()
            }
        } header: {
            Text("Tus playlists")
        } footer: {
            Text("Spotify solo comparte las canciones de tus playlists. Para otra lista, copia sus canciones a una tuya.")
        }
    }

    private func load() async {
        guard auth.canReadLibrary else { return }
        error = nil
        do {
            playlists = try await SpotifyAPI.playlists()
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

struct TracksView: View {
    let list: SpotifyAPI.TrackList
    @ObservedObject private var downloader = LyricsDownloader.shared
    @State private var tracks: [Track]?
    @State private var error: String?

    var body: some View {
        List {
            Section { summary }
            if let tracks {
                Section {
                    ForEach(tracks, id: \.id) { row($0) }
                }
            }
        }
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if tracks == nil { await load() } }
        .refreshable { await load() }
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
                Button("Descargar letras (\(pending))", systemImage: "arrow.down.circle") {
                    downloader.start(tracks, title: list.title)
                }
            }
        } else if error == nil {
            HStack {
                ProgressView()
                Text("Cargando canciones…")
            }
        }
        if !downloader.message.isEmpty && downloader.title == list.title {
            Text(downloader.message).font(.footnote)
        }
        if let error { Text(error).foregroundStyle(.orange) }
    }

    private func row(_ track: Track) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(track.title)
                Text(track.artist).font(.footnote).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer()
            if let status = downloader.status[track.id] {
                if status == .saved {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel("Descargada")
                } else {
                    Text("Sin letra").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func load() async {
        error = nil
        do {
            let loaded = try await SpotifyAPI.tracks(in: list)
            await downloader.refreshStatus(of: loaded)
            tracks = loaded
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
