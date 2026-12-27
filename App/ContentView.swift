import SwiftUI

struct ContentView: View {
    @ObservedObject private var auth = SpotifyAuth.shared
    @ObservedObject private var engine = SyncEngine.shared
    @State private var showSettings = false
    @State private var showLibrary = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if auth.isLoggedIn { player } else { setup }
            }
            .navigationTitle("Letras")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if auth.isLoggedIn {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Descargar letras", systemImage: "arrow.down.circle") { showLibrary = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Ajustes", systemImage: "slider.horizontal.3") { showSettings = true }
                    }
                }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showLibrary) { LibraryView() }
        .alert("Algo falló", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var setup: some View {
        Form {
            Section {
                TextField("Client ID", text: $auth.clientID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Conectar Spotify") { run { try await auth.login() } }
                    .disabled(auth.clientID.isEmpty)
            } footer: {
                Text("Copia el Client ID de tu app en developer.spotify.com. No necesitas el Client Secret.")
            }
            Section("Redirect URI que debes registrar") {
                Text(SpotifyAuth.redirectURI).textSelection(.enabled)
            }
        }
    }

    private var player: some View {
        VStack(spacing: 0) {
            if let track = engine.track {
                VStack(spacing: 2) {
                    Text(track.title).font(.headline)
                    Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .padding()
            }
            if engine.lines.isEmpty {
                ContentUnavailableView(
                    engine.isRunning ? "Esperando letra" : "Letras detenidas",
                    systemImage: "music.mic",
                    description: Text(engine.isRunning
                        ? "Reproduce una canción en Spotify. Algunas no tienen letra sincronizada."
                        : "Inicia y luego vuelve a Spotify o a CarPlay."))
            } else {
                lyrics
            }
            if !engine.message.isEmpty {
                Text(engine.message).font(.footnote).foregroundStyle(.orange).padding(.horizontal)
            }
            Button {
                run { if engine.isRunning { await engine.stop() } else { try await engine.start() } }
            } label: {
                Text(engine.isRunning ? "Detener" : "Iniciar letras").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding()
        }
    }

    private var lyrics: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(engine.lines.indices, id: \.self) { index in
                        Text(engine.lines[index].text.isEmpty ? "♪" : engine.lines[index].text)
                            .font(.title2.bold())
                            .foregroundStyle(index == engine.currentIndex ? Color.primary : Color.gray.opacity(0.5))
                            .id(index)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .onChange(of: engine.currentIndex) { _, index in
                guard let index else { return }
                withAnimation { proxy.scrollTo(index, anchor: .center) }
            }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do { try await action() } catch { self.error = error.localizedDescription }
        }
    }
}

struct SettingsView: View {
    @ObservedObject private var engine = SyncEngine.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $engine.offset, in: -5...5, step: 0.1) {
                        Text("Adelanto: \(engine.offset, specifier: "%.1f") s")
                    }
                } footer: {
                    Text("Súbelo si la letra aparece tarde; bájalo si aparece antes que la voz.")
                }
                Section {
                    TextField("https://…", text: $engine.lyricaURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Servidor Lyrica (opcional)")
                } footer: {
                    Text("Se usa solo cuando LRCLIB no tiene la canción. Debe ser https.")
                }
                Section {
                    Button("Desconectar Spotify", role: .destructive) {
                        Task { @MainActor in
                            LyricsDownloader.shared.cancel()
                            await engine.stop()
                            SpotifyAuth.shared.logout()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Ajustes")
            .toolbar { Button("Listo") { dismiss() } }
        }
    }
}
