import AVFoundation

/// Reproduce silencio mezclado con Spotify para que iOS no suspenda la app.
/// Válido para uso personal; no pasaría la revisión de la App Store.
@MainActor
final class SilentAudio {
    private var player: AVAudioPlayer?

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        let player = try AVAudioPlayer(data: Self.silence())
        player.numberOfLoops = -1
        guard player.play() else {
            throw AppError.message("No se pudo mantener la app activa. Ábrela e intenta de nuevo.")
        }
        self.player = player
    }

    /// Reanuda tras una llamada o un aviso de Siri.
    func keepAlive() {
        guard let player, !player.isPlaying else { return }
        try? start()
    }

    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    /// WAV de 1 segundo: mono, 16 bits, 8 kHz.
    private static func silence() -> Data {
        let rate: UInt32 = 8000
        let size: UInt32 = rate * 2
        var wav = Data()
        func text(_ value: String) { wav.append(contentsOf: Array(value.utf8)) }
        func u32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        func u16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        text("RIFF"); u32(36 + size); text("WAVE")
        text("fmt "); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        text("data"); u32(size)
        wav.append(Data(count: Int(size)))
        return wav
    }
}
