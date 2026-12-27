import Combine
import SpotifyiOS
import UIKit

/// Recibe avisos de la app de Spotify de este iPhone: cambios de canción, pausas y saltos.
/// Es una mejora opcional: si la conexión se corta, SyncEngine vuelve a consultar la Web API.
/// Spotify recomienda desconectarse en segundo plano; aquí se mantiene porque la app sigue activa.
@MainActor
final class SpotifyEvents: NSObject, ObservableObject {
    static let shared = SpotifyEvents()

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "spotifyEvents")
            nextAttempt = .distantPast
            if !isEnabled { close(notify: true) }
        }
    }
    /// Hay conexión y lo que suena en este iPhone coincide con la cuenta.
    @Published private(set) var isActive = false

    // Datos para saber si la conexión aguanta con el iPhone bloqueado.
    @Published private(set) var backgroundEvents = 0
    @Published private(set) var drops = 0
    @Published private(set) var problem = ""

    private(set) var lastEvent = Date.distantPast

    /// Indica si el primer estado recibido corresponde a lo que suena en la cuenta.
    var accepts: ((Playback?) -> Bool)?
    var onUpdate: ((Playback?) -> Void)?
    /// La conexión se cortó y hay que volver a consultar enseguida.
    var onDrop: (() -> Void)?

    private var remote: SPTAppRemote?
    private var attemptStarted = Date.distantPast
    private var nextAttempt = Date.distantPast
    private var failures = 0

    private override init() {
        isEnabled = UserDefaults.standard.object(forKey: "spotifyEvents") as? Bool ?? true
        super.init()
    }

    /// Pone a cero los contadores al iniciar las letras.
    func reset() {
        close(notify: false)
        backgroundEvents = 0
        drops = 0
        failures = 0
        problem = ""
        nextAttempt = .distantPast
    }

    /// Llamar solo mientras suena música: si no, iOS tiene suspendida la app de Spotify.
    func connectIfNeeded() async {
        guard isEnabled, SpotifyAuth.shared.canReceiveEvents, !isActive else { return }
        if remote != nil {
            guard Date().timeIntervalSince(attemptStarted) > 15 else { return }
            fail("Spotify no respondió")
        }
        guard Date() >= nextAttempt, let token = try? await SpotifyAuth.shared.validToken(),
              remote == nil, !Task.isCancelled else { return }

        let configuration = SPTConfiguration(clientID: SpotifyAuth.shared.clientID,
                                             redirectURL: URL(string: SpotifyAuth.redirectURI)!)
        let remote = SPTAppRemote(configuration: configuration, logLevel: .error)
        remote.connectionParameters.accessToken = token
        remote.delegate = self
        self.remote = remote
        attemptStarted = Date()
        remote.connect()
    }

    /// La consulta de respaldo encontró un cambio del que no llegó aviso.
    func missedChange() {
        drops += 1
        fail("Spotify dejó de avisar")
    }

    func close(notify: Bool) {
        let wasActive = isActive
        isActive = false
        let old = remote
        remote = nil
        // Sin delegado: esta desconexión es intencional y no cuenta como corte.
        old?.playerAPI?.delegate = nil
        old?.delegate = nil
        old?.disconnect()
        if notify && wasActive { onDrop?() }
    }

    /// Reintenta cada vez más espaciado, hasta 5 minutos.
    private func fail(_ reason: String) {
        close(notify: false)
        problem = reason
        failures += 1
        nextAttempt = Date().addingTimeInterval(min(300, 15 * pow(2, Double(failures - 1))))
    }

    private func receive(_ state: SPTAppRemotePlayerState) {
        let playback = Self.playback(from: state)
        if !isActive {
            guard accepts?(playback) == true else {
                fail("Lo que suena no coincide con este iPhone; quizá es otro dispositivo")
                return
            }
            isActive = true
            failures = 0
            problem = ""
        }
        lastEvent = Date()
        if UIApplication.shared.applicationState == .background { backgroundEvents += 1 }
        onUpdate?(playback)
    }

    /// nil si suena un podcast o un anuncio, igual que en SpotifyAPI.
    private static func playback(from state: SPTAppRemotePlayerState) -> Playback? {
        let item = state.track
        guard !item.isEpisode, !item.isPodcast, !item.isAdvertisement else { return nil }
        let prefix = "spotify:track:"
        let artist = item.artist.name
        let track = Track(
            id: item.uri.hasPrefix(prefix) ? String(item.uri.dropFirst(prefix.count)) : "\(artist)-\(item.name)",
            title: item.name,
            artist: artist,
            album: item.album.name,
            duration: Double(item.duration) / 1000,
            coverURL: nil)
        return Playback(track: track, progress: Double(state.playbackPosition) / 1000, isPlaying: !state.isPaused)
    }

    private static func describe(_ error: Error?) -> String {
        guard let error = error as NSError? else { return "sin detalle" }
        let cause = (error.userInfo[NSUnderlyingErrorKey] as? NSError).map { ", \($0.domain) \($0.code)" } ?? ""
        return "\(error.localizedDescription) (\(error.code)\(cause))"
    }
}

// El SDK entrega todos sus avisos en el hilo principal.
extension SpotifyEvents: @preconcurrency SPTAppRemoteDelegate, @preconcurrency SPTAppRemotePlayerStateDelegate {
    func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
        guard appRemote === remote else { return }
        appRemote.playerAPI?.delegate = self
        appRemote.playerAPI?.subscribe(toPlayerState: { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in
                guard let self, appRemote === self.remote else { return }
                let wasActive = self.isActive
                self.fail("No se pudo escuchar a Spotify: " + Self.describe(error))
                if wasActive { self.onDrop?() }
            }
        })
    }

    func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        guard appRemote === remote else { return }
        fail("No se pudo conectar: " + Self.describe(error))
    }

    func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: Error?) {
        guard appRemote === remote else { return }
        let wasActive = isActive
        if wasActive { drops += 1 }
        fail("Se cortó la conexión: " + Self.describe(error))
        if wasActive { onDrop?() }
    }

    func playerStateDidChange(_ playerState: SPTAppRemotePlayerState) {
        guard remote != nil else { return }
        receive(playerState)
    }
}
