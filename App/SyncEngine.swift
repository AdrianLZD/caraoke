import ActivityKit
import Foundation

@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()

    @Published private(set) var track: Track?
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var currentIndex: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var isRunning = false
    @Published private(set) var message = ""
    /// Segundos que se adelanta la letra. Súbelo si aparece tarde.
    @Published var offset: Double {
        didSet { UserDefaults.standard.set(offset, forKey: "offset") }
    }
    @Published var lyricaURL: String {
        didSet { UserDefaults.standard.set(lyricaURL, forKey: "lyricaURL") }
    }

    private let audio = SilentAudio()
    private let location = LocationKeepAlive()
    private let events = SpotifyEvents.shared
    private var lastKeepAlive = Date.distantPast
    private var warning = ""
    private var activity: Activity<LyricsAttributes>?
    private var pollTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var lyricsStatus = ""
    private var retryLyricsAt: Date?

    private var anchorProgress = 0.0
    private var anchorDate = Date()
    private var lastActive = Date()
    private var lastState: LyricsAttributes.ContentState?
    private var lastPush = Date.distantPast

    private init() {
        offset = UserDefaults.standard.object(forKey: "offset") as? Double ?? 0.3
        lyricaURL = UserDefaults.standard.string(forKey: "lyricaURL") ?? ""
    }

    func start() async throws {
        guard SpotifyAuth.shared.isLoggedIn else { throw AppError.message("Primero conecta Spotify en la app.") }
        guard !isRunning else { return }
        try audio.start()
        isRunning = true
        warning = ""
        message = ""
        location.onDenied = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.warning = "Sin permiso de ubicación, la tarjeta se congela al bloquear el iPhone. Actívalo en Ajustes › Caraoke › Ubicación."
                self.message = self.warning
            }
        }
        location.start()
        lastActive = Date()
        lastState = nil
        for old in Activity<LyricsAttributes>.activities { await old.end(nil, dismissalPolicy: .immediate) }
        requestActivity()

        events.reset()
        events.accepts = { [weak self] in self?.agrees(with: $0) ?? false }
        events.onUpdate = { [weak self] in self?.apply($0, measured: Date()) }
        events.onDrop = { [weak self] in self?.startPolling() }
        startPolling()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = await self?.tick() else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// Consulta enseguida y luego al ritmo que indique `poll()`.
    private func startPolling() {
        guard isRunning else { return }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = await self?.poll() else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    func stop() async {
        events.close(notify: false)
        pollTask?.cancel()
        tickTask?.cancel()
        lyricsTask?.cancel()
        isRunning = false
        isPlaying = false
        track = nil
        lines = []
        currentIndex = nil
        let ending = activity
        activity = nil
        await ending?.end(nil, dismissalPolicy: .immediate)
        audio.stop()
        location.stop()
    }

    /// iOS cierra la tarjeta tras varias horas; al abrir la app se vuelve a crear.
    func restoreActivityIfNeeded() {
        guard isRunning else { return }
        if let activity, activity.activityState == .active || activity.activityState == .stale { return }
        requestActivity()
    }

    private func requestActivity() {
        do {
            activity = try Activity.request(
                attributes: LyricsAttributes(),
                content: ActivityContent(state: makeState(), staleDate: Date().addingTimeInterval(90)))
        } catch {
            message = "No se pudo crear la tarjeta. Activa «Actividades en vivo» en Ajustes › Caraoke. (\(error.localizedDescription))"
        }
    }

    // MARK: Spotify

    private func position(at date: Date = Date()) -> Double {
        anchorProgress + (isPlaying ? date.timeIntervalSince(anchorDate) : 0)
    }

    /// Consulta Spotify y devuelve cuántos segundos esperar hasta la siguiente vez.
    private func poll() async -> Double {
        do {
            let sent = Date()
            let playback = try await SpotifyAPI.currentPlayback()
            guard isRunning, !Task.isCancelled else { return 1 }
            message = warning

            if events.isActive {
                if agrees(with: playback) {
                    addCover(from: playback?.track)
                    // Un salto dentro de la canción cuyo aviso se perdió.
                    if let playback, isPlaying, events.lastEvent < sent.addingTimeInterval(-10),
                       abs(position(at: sent) - playback.progress) > 3 {
                        apply(playback, measured: sent)
                    }
                } else if events.lastEvent > sent.addingTimeInterval(-10) {
                    // Tras un cambio, la Web API puede tardar en enterarse: manda el aviso.
                    return 5
                } else {
                    events.missedChange()
                }
            }
            if !events.isActive {
                // Se asume que el dato corresponde a la mitad del viaje de red.
                apply(playback, measured: sent.addingTimeInterval(Date().timeIntervalSince(sent) / 2))
                if isPlaying { await events.connectIfNeeded() }
            }

            guard isPlaying, let track else { return await idleWait() }
            lastActive = Date()
            // Con avisos, la consulta solo comprueba que no se haya perdido ninguno.
            if events.isActive { return 30 }
            // Consulta justo al terminar la canción para detectar pronto la siguiente.
            let remaining = track.duration - position()
            return min(5, max(1, remaining + 0.5))
        } catch AppError.rateLimited(let seconds) {
            message = "Spotify pidió bajar el ritmo; reintentando en \(Int(seconds)) s."
            return max(seconds, 5)
        } catch {
            guard isRunning, !Task.isCancelled else { return 1 }
            message = error.localizedDescription
            if !SpotifyAuth.shared.isLoggedIn {
                await stop()
            } else if error is URLError {
                // Sin internet, los avisos son la única forma de seguir los cambios.
                await events.connectIfNeeded(offline: true)
            }
            return 5
        }
    }

    /// Actualiza el reloj y la canción con un dato de la Web API o un aviso de Spotify.
    private func apply(_ playback: Playback?, measured: Date) {
        guard isRunning else { return }
        guard let playback else {
            isPlaying = false
            track = nil
            lines = []
            currentIndex = nil
            return
        }
        let changedTrack = track.map { !$0.isSameSong(as: playback.track) } ?? true
        let drift = abs(position(at: measured) - playback.progress)
        // Ignora variaciones mínimas para que la letra no salte.
        if changedTrack || playback.isPlaying != isPlaying || drift > 0.35 {
            anchorProgress = playback.progress
            anchorDate = measured
        }
        isPlaying = playback.isPlaying
        if isPlaying { lastActive = Date() }
        if changedTrack {
            track = playback.track
            lines = []
            currentIndex = nil
            loadLyrics(playback.track)
        } else {
            addCover(from: playback.track)
        }
    }

    /// Si nada suena, la canción da igual: Spotify la olvida tras una pausa larga.
    private func agrees(with playback: Playback?) -> Bool {
        guard (playback?.isPlaying ?? false) == isPlaying else { return false }
        guard isPlaying, let track, let playback else { return true }
        return track.isSameSong(as: playback.track)
    }

    /// Los avisos no traen portada; la Web API sí.
    private func addCover(from other: Track?) {
        guard let track, track.coverURL == nil, let other, other.id == track.id, other.coverURL != nil else { return }
        self.track = other
        LyricsStore.shared.identify(other)
    }

    /// Tras 30 minutos sin música se apaga solo para cuidar la batería.
    private func idleWait() async -> Double {
        if Date().timeIntervalSince(lastActive) > 1800 { await stop() }
        return events.isActive ? 30 : 8
    }

    private func loadLyrics(_ track: Track) {
        lyricsTask?.cancel()
        retryLyricsAt = nil
        LyricsStore.shared.identify(track)
        let stored = LyricsStore.shared.read(track.id)
        // Muestra al instante la copia guardada; con Wi-Fi se actualiza por detrás.
        if let stored, !stored.lines.isEmpty { show(stored.lines) }
        guard LyricsStore.needsFetch(stored, onWiFi: Connection.isWiFi) else {
            if lines.isEmpty { lyricsStatus = "Sin letra sincronizada" }
            return
        }
        if lines.isEmpty { lyricsStatus = "Buscando letra…" }
        let server = lyricaURL.trimmingCharacters(in: .whitespacesAndNewlines)
        lyricsTask = Task { [weak self] in
            do {
                let found = try await LyricsService.fetch(track, lyricaURL: server)
                LyricsDownloader.shared.mark(track.id, hasLyrics: !found.isEmpty)
                guard let self, !Task.isCancelled, self.track?.id == track.id else { return }
                self.show(found)
            } catch {
                // Si ya se ve la copia guardada, no hace falta avisar ni reintentar.
                guard let self, !Task.isCancelled, self.track?.id == track.id, self.lines.isEmpty else { return }
                self.lyricsStatus = "No se pudo cargar la letra"
                var wait = 15.0
                if case AppError.rateLimited(let seconds) = error { wait = max(wait, seconds) }
                self.retryLyricsAt = Date().addingTimeInterval(wait)
            }
        }
    }

    private func show(_ new: [LyricLine]) {
        lyricsStatus = new.isEmpty ? "Sin letra sincronizada" : ""
        guard new != lines else { return }
        // El índice anterior puede no existir en la letra nueva; tick() lo recalcula.
        currentIndex = nil
        lines = new
    }

    // MARK: Letra

    private func tick() async -> Double {
        if Date().timeIntervalSince(lastKeepAlive) >= 5 {
            lastKeepAlive = Date()
            audio.keepAlive()
            if let track, let retry = retryLyricsAt, retry < Date() { loadLyrics(track) }
        }
        let now = position() + offset
        let index = LRC.index(in: lines, at: now)
        if index != currentIndex { currentIndex = index }
        await push(makeState())

        // Duerme hasta la siguiente línea, sin pasar de medio segundo.
        let next = (index ?? -1) + 1
        guard isPlaying, next < lines.count else { return 0.5 }
        return min(0.5, max(0.03, lines[next].time - now))
    }

    private func makeState() -> LyricsAttributes.ContentState {
        guard let track else {
            return .init(title: "Caraoke", artist: "Spotify", current: "Reproduce algo en Spotify", next: "", isPlaying: false)
        }
        var current = lyricsStatus
        var next = ""
        if !lines.isEmpty {
            current = currentIndex.map { lines[$0].text } ?? ""
            if current.isEmpty { current = "♪" }
            let following = (currentIndex ?? -1) + 1
            if following < lines.count { next = lines[following].text }
        }
        return .init(title: track.title, artist: track.artist, current: current, next: next, isPlaying: isPlaying)
    }

    private func push(_ state: LyricsAttributes.ContentState) async {
        guard let activity else { return }
        // Refresca cada 30 s aunque no cambie; si la app muere, la tarjeta caduca sola.
        guard state != lastState || Date().timeIntervalSince(lastPush) > 30 else { return }
        // Máximo una actualización por segundo: iOS descarta las ráfagas.
        // Si se omite, el siguiente ciclo envía el estado más reciente.
        guard Date().timeIntervalSince(lastPush) >= 1 else { return }
        lastState = state
        lastPush = Date()
        await activity.update(ActivityContent(state: state, staleDate: Date().addingTimeInterval(90)))
    }
}
