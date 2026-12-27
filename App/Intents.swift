import AppIntents

/// Acciones para la app Atajos: permiten iniciar las letras al conectar CarPlay.
struct StartLyricsIntent: AudioPlaybackIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Iniciar letras"
    static let description = IntentDescription("Muestra la letra de lo que suena en Spotify.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SyncEngine.shared.start()
        return .result()
    }
}

struct StopLyricsIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Detener letras"
    static let description = IntentDescription("Quita la tarjeta de letras.")

    @MainActor
    func perform() async throws -> some IntentResult {
        await SyncEngine.shared.stop()
        return .result()
    }
}
