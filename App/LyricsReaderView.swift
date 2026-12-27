import SwiftUI

/// Lee una letra guardada sin reproducir la canción.
struct LyricsReaderView: View {
    let track: Track
    @Environment(\.openURL) private var openURL
    @State private var stored: StoredLyrics?
    @State private var showTimes = false
    @State private var isLoading = false
    @State private var error: String?

    private var lines: [LyricLine] { stored?.lines ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
                if lines.isEmpty { empty } else { lyrics }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle(track.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("Opciones", systemImage: "ellipsis") {
                if let spotifyURL {
                    Button("Abrir en Spotify", systemImage: "arrow.up.forward.app") { openURL(spotifyURL) }
                }
                if !lines.isEmpty {
                    Button("Buscar versión nueva", systemImage: "arrow.clockwise") { search() }
                    Button("Eliminar letra", systemImage: "trash", role: .destructive) {
                        LyricsDownloader.shared.delete(track.id)
                        stored = nil
                    }
                }
            }
        }
        .onAppear { stored = LyricsStore.shared.read(track.id) }
    }

    private var header: some View {
        HStack(spacing: 12) {
            CoverView(url: track.coverURL, size: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.headline)
                Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
                if let stored, !stored.lines.isEmpty {
                    Label("Guardada, revisada \(Self.relative(stored.checkedAt))", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
        }
    }

    @ViewBuilder private var lyrics: some View {
        Picker("Vista", selection: $showTimes) {
            Text("Texto").tag(false)
            Text("Con tiempos").tag(true)
        }
        .pickerStyle(.segmented)
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(lines.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if showTimes {
                        Text(Self.time(lines[index].time))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 40, alignment: .trailing)
                    }
                    Text(lines[index].text.isEmpty ? "♪" : lines[index].text).font(.title3.weight(.semibold))
                }
            }
        }
        .textSelection(.enabled)
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(stored == nil ? "Letra sin descargar" : "Sin letra sincronizada", systemImage: "text.quote")
        } description: {
            Text(stored == nil ? "Descárgala para leerla cuando quieras." : "No se encontró la última vez que se buscó.")
        } actions: {
            if isLoading {
                ProgressView()
            } else {
                Button(stored == nil ? "Descargar letra" : "Buscar de nuevo") { search() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func search() {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        Task { @MainActor in
            defer { isLoading = false }
            do {
                try await LyricsDownloader.shared.downloadNow(track)
                stored = LyricsStore.shared.read(track.id)
            } catch AppError.rateLimited(let seconds) {
                self.error = "LRCLIB pidió esperar \(Int(seconds.rounded(.up))) s. Inténtalo después."
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Los archivos locales no tienen un id de Spotify que se pueda abrir.
    private var spotifyURL: URL? {
        guard track.id.count == 22, track.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return URL(string: "https://open.spotify.com/track/" + track.id)
    }

    private static func time(_ seconds: Double) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }

    private static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "es")
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: min(date, Date()), relativeTo: Date())
    }
}
