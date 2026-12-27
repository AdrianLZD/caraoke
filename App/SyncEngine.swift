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
                self.warning = "Sin permiso de ubicación, la tarjeta se congela al bloquear el iPhone. Actívalo en Ajustes › Letras › Ubicación."
                self.message = self.warning
            }
        }
        location.start()
        lastActive = Date()
        lastState = nil
        for old in Activity<LyricsAttributes>.activities { await old.end(nil, dismissalPolicy: .immediate) }
        requestActivity()

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = await self?.poll() else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = await self?.tick() else { return }
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    func stop() async {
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
            message = "No se pudo crear la tarjeta. Activa «Actividades en vivo» en Ajustes › Letras. (\(error.localizedDescription))"
        }
    }

    // MARK: Spotify

    private func position(at date: Date = Date()) -> Double {
        anchorProgress + (isPlaying ? date.timeIntervalSince(anchorDate) : 0)
    }

    /// Consulta Spotify y devuelve cuántos segundos esperar hasta la siguiente vez.
    private func poll() async -> Double {
        audio.keepAlive()
        do {
            let sent = Date()
            let playback = try await SpotifyAPI.currentPlayback()
            guard isRunning else { return 1 }
            message = warning

            guard let playback else {
                isPlaying = false
                track = nil
                lines = []
                return await idleWait()
            }

            // Se asume que el dato corresponde a la mitad del viaje de red.
            let measured = sent.addingTimeInterval(Date().timeIntervalSince(sent) / 2)
            let changedTrack = playback.track.id != track?.id
            let drift = abs(position(at: measured) - playback.progress)
            // Ignora variaciones mínimas de red para que la letra no salte.
            if changedTrack || playback.isPlaying != isPlaying || drift > 0.35 {
                anchorProgress = playback.progress
                anchorDate = measured
            }
            isPlaying = playback.isPlaying
            if changedTrack {
                track = playback.track
                lines = []
                currentIndex = nil
                loadLyrics(playback.track)
            } else if let retry = retryLyricsAt, retry < Date() {
                loadLyrics(playback.track)
            }

            guard isPlaying else { return await idleWait() }
            lastActive = Date()
            // Consulta justo al terminar la canción para detectar pronto la siguiente.
            let remaining = playback.track.duration - position()
            return min(5, max(1, remaining + 0.5))
        } catch AppError.rateLimited(let seconds) {
            message = "Spotify pidió bajar el ritmo; reintentando en \(Int(seconds)) s."
            return max(seconds, 5)
        } catch {
            guard isRunning else { return 1 }
            message = error.localizedDescription
            if !SpotifyAuth.shared.isLoggedIn { await stop() }
            return 5
        }
    }

    /// Tras 30 minutos sin música se apaga solo para cuidar la batería.
    private func idleWait() async -> Double {
        if Date().timeIntervalSince(lastActive) > 1800 { await stop() }
        return 8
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
            return .init(title: "Letras", artist: "Spotify", current: "Reproduce algo en Spotify", next: "", isPlaying: false)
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
