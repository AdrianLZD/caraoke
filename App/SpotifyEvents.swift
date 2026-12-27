import Combine
import SpotifyiOS
import UIKit

/// Recibe avisos de la app de Spotify de este iPhone: cambios de canción, pausas y saltos.
/// Es una mejora opcional: si la conexión se corta, SyncEngine vuelve a consultar la Web API.
/// Desde 2024 Spotify solo acepta conexiones después de abrir su app con `authorize()`,
/// y hay que repetirlo cuando la app de Spotify se reinicia.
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
    /// Spotify aceptó la conexión, aunque todavía no haya enviado nada.
    private var isConnected = false
    /// Se abrió Spotify y se espera que devuelva el permiso.
    private var isAuthorizing = false
    /// La conexión la pidió el usuario en este iPhone: no hace falta compararla con la cuenta.
    private var trustsFirstState = false
    private var remoteToken: (value: String, date: Date)?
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

    /// Con internet, llamar solo mientras suena música: si no, iOS tiene suspendida la app de Spotify.
    /// `offline`: no se puede saber si suena algo ni comparar con la cuenta, así que se acepta
    /// lo que diga Spotify. Si no coincide, la consulta lo corrige al volver internet.
    func connectIfNeeded(offline: Bool = false) async {
        guard isEnabled, SpotifyAuth.shared.canReceiveEvents, !isActive else { return }
        if remote != nil {
            // Al autorizar, el usuario puede tardar en la pantalla de Spotify.
            guard Date().timeIntervalSince(attemptStarted) > (isAuthorizing ? 120 : 15) else { return }
            fail(isConnected ? "Conectó, pero Spotify no envió ningún aviso" : "Spotify no respondió")
        }
        guard Date() >= nextAttempt, let token = await currentToken(),
              remote == nil, !Task.isCancelled else { return }
        let remote = makeRemote()
        trustsFirstState = offline
        remote.connectionParameters.accessToken = token
        remote.connect()
    }

    /// Abre la app de Spotify, que vuelve a esta con un permiso y queda lista para conectar.
    func authorize() {
        close(notify: true)
        problem = ""
        failures = 0
        isAuthorizing = true
        let remote = makeRemote()
        // Vacío: sigue con lo que suena o reanuda lo último.
        remote.authorizeAndPlayURI("") { [weak self] opened in
            Task { @MainActor in
                guard let self, !opened, remote === self.remote else { return }
                self.fail("No se pudo abrir la app de Spotify")
            }
        }
    }

    /// Recibe la vuelta desde la app de Spotify.
    func handle(_ url: URL) {
        guard isAuthorizing, let remote, let answer = remote.authorizationParameters(from: url) else { return }
        isAuthorizing = false
        guard let token = answer[SPTAppRemoteAccessTokenKey] else {
            fail("Spotify no dio permiso: " + (answer[SPTAppRemoteErrorDescriptionKey] ?? "sin detalle"))
            return
        }
        remoteToken = (token, Date())
        remote.connectionParameters.accessToken = token
        trustsFirstState = true
        attemptStarted = Date()
        Task { @MainActor in
            // Si se conecta antes de que la app termine de volver al frente, iOS lo rechaza.
            for _ in 0..<50 where UIApplication.shared.applicationState != .active {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard remote === self.remote else { return }
            remote.connect()
        }
    }

    /// Prefiere el permiso que dio la app de Spotify mientras siga vigente (dura una hora).
    private func currentToken() async -> String? {
        if let remoteToken, Date().timeIntervalSince(remoteToken.date) < 3000 { return remoteToken.value }
        if let token = try? await SpotifyAuth.shared.validToken() { return token }
        // Sin internet no se puede renovar: prueba con el último, aunque quizá haya vencido.
        return remoteToken?.value
    }

    private func makeRemote() -> SPTAppRemote {
        let configuration = SPTConfiguration(clientID: SpotifyAuth.shared.clientID,
                                             redirectURL: URL(string: SpotifyAuth.redirectURI)!)
        let new = SPTAppRemote(configuration: configuration, logLevel: .error)
        new.delegate = self
        remote = new
        attemptStarted = Date()
        return new
    }

    /// La consulta de respaldo encontró un cambio del que no llegó aviso.
    func missedChange() {
        drops += 1
        fail("Spotify dejó de avisar")
    }

    func close(notify: Bool) {
        let wasActive = isActive
        isActive = false
        isConnected = false
        isAuthorizing = false
        trustsFirstState = false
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
        // Mientras carga, Spotify puede enviar un estado sin canción.
        guard let item = Self.value(state, "track") as? SPTAppRemoteTrack else { return }
        let playback = Self.playback(from: state, item)
        if !isActive {
            guard trustsFirstState || accepts?(playback) == true else {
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
    private static func playback(from state: SPTAppRemotePlayerState, _ item: SPTAppRemoteTrack) -> Playback? {
        guard !item.isEpisode, !item.isPodcast, !item.isAdvertisement,
              let title = value(item, "name") as? String,
              let artist = value(value(item, "artist"), "name") as? String else { return nil }
        let prefix = "spotify:track:"
        let uri = value(item, "URI") as? String ?? ""
        let track = Track(
            id: uri.hasPrefix(prefix) ? String(uri.dropFirst(prefix.count)) : "\(artist)-\(title)",
            title: title,
            artist: artist,
            album: value(value(item, "album"), "name") as? String ?? "",
            duration: Double(item.duration) / 1000,
            coverURL: nil)
        return Playback(track: track, progress: Double(state.playbackPosition) / 1000, isPlaying: !state.isPaused)
    }

    /// El SDK declara estos campos como obligatorios, pero a veces llegan vacíos
    /// y leerlos directamente cerraría la app.
    private static func value(_ object: Any?, _ key: String) -> Any? {
        (object as? NSObject)?.value(forKey: key)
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
        isConnected = true
        attemptStarted = Date()
        appRemote.playerAPI?.delegate = self
        appRemote.playerAPI?.subscribe(toPlayerState: { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in
                guard let self, appRemote === self.remote else { return }
                let wasActive = self.isActive
                self.fail("Conectó, pero Spotify rechazó los avisos: " + Self.describe(error))
                if wasActive { self.onDrop?() }
            }
        })
    }

    func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        guard appRemote === remote else { return }
        fail("Spotify no está escuchando. Toca «Conectar con Spotify». " + Self.describe(error))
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
