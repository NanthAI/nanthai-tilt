import AVFAudio

final class Sound {
    private var player: AVAudioPlayerNode?
    private var engine: AVAudioEngine?
    private var scheduled = 0
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    func start() throws {
        stop()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        #endif
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        self.engine = engine
        self.player = player
        engine.attach(player)
        do {
            if #available(macOS 27, iOS 27, *) {
                try engine.connectNode(player, to: engine.mainMixerNode, format: format)
                try engine.start()
                try player.playAudio()
            } else {
                engine.connect(player, to: engine.mainMixerNode, format: format)
                try engine.start()
                player.play()
            }
        } catch {
            stop()
            throw error
        }
    }
    func stop() {
        guard engine != nil else { return }
        player?.stop()
        engine?.stop()
        engine = nil
        player = nil
        scheduled = 0
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
    func enqueue(_ bytes: Data) {
        let n = bytes.count / 2
        guard let player, n > 0, n <= 8192, scheduled < 7200, bytes.count == 2 * n,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)),
            let dst = buffer.floatChannelData?[0]
        else { return }
        buffer.frameLength = AVAudioFrameCount(n)
        bytes.withUnsafeBytes { src in
            for i in 0..<n {
                dst[i] =
                    Float(Int16(littleEndian: src.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768
            }
        }
        scheduled += n
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self, weak player] _ in
            DispatchQueue.main.async { [weak self, weak player] in
                if let player, self?.player === player { self?.scheduled -= n }
            }
        }
    }
}
