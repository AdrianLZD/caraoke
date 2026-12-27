import SwiftUI

struct ContentView: View {
    @ObservedObject private var auth = SpotifyAuth.shared
    @ObservedObject private var engine = SyncEngine.shared
    @State private var error: String?

    var body: some View {
        Group {
            if auth.isLoggedIn {
                TabView {
                    Tab("Ahora suena", systemImage: "music.mic") { titled(player) }
                    Tab("Biblioteca", systemImage: "books.vertical") { LibraryView() }
                    Tab("Ajustes", systemImage: "slider.horizontal.3") { SettingsView() }
                }
            } else {
                titled(setup)
            }
        }
        .alert("Algo falló", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func titled(_ content: some View) -> some View {
        NavigationStack {
            content
                .navigationTitle("Caraoke")
                .navigationBarTitleDisplayMode(.inline)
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
    @ObservedObject private var auth = SpotifyAuth.shared
    @ObservedObject private var events = SpotifyEvents.shared
    @State private var error: String?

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
                eventsSection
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
                            Library.shared.clear()
                            await engine.stop()
                            SpotifyAuth.shared.logout()
                        }
                    }
                } footer: {
                    Text("Las letras descargadas se conservan.")
                }
            }
            .navigationTitle("Ajustes")
        }
    }

    private var eventsSection: some View {
        Section {
            Toggle("Usar avisos de Spotify", isOn: $events.isEnabled)
            if events.isEnabled {
                if auth.canReceiveEvents {
                    LabeledContent("Estado", value: eventsStatus)
                    if !events.isActive {
                        Button("Conectar con Spotify") {
                            Task { @MainActor in
                                error = nil
                                do {
                                    // Primero las letras: el audio mantiene viva la app durante el salto.
                                    if !engine.isRunning { try await engine.start() }
                                    events.authorize()
                                } catch { self.error = error.localizedDescription }
                            }
                        }
                    }
                    LabeledContent("Avisos en segundo plano", value: "\(events.backgroundEvents)")
                    LabeledContent("Cortes", value: "\(events.drops)")
                    if !events.problem.isEmpty {
                        Text(events.problem).font(.footnote).foregroundStyle(.orange).textSelection(.enabled)
                    }
                    LabeledContent("Bundle ID") {
                        Text(Bundle.main.bundleIdentifier ?? "").font(.footnote).textSelection(.enabled)
                    }
                } else {
                    Button("Dar permiso en Spotify") {
                        Task { @MainActor in
                            error = nil
                            do { try await auth.login() } catch { self.error = error.localizedDescription }
                        }
                    }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
            }
        } header: {
            Text("Cambios al instante")
        } footer: {
            Text("La app de Spotify avisa al cambiar de canción, pausar o adelantar. Conectar abre Spotify un momento, y hay que repetirlo si Spotify se reinicia. Sin conexión, se consulta cada 5 segundos.")
        }
    }

    private var eventsStatus: String {
        if !engine.isRunning { return "Letras detenidas" }
        return events.isActive ? "Conectado" : "Consultando"
    }
}
