import AVFoundation
import AppKit
import ScreenCaptureKit

struct Target {
    let source: Source
    let bounds: CGRect
    let owner: pid_t?
    var displayID: CGDirectDisplayID? = nil
    let filter: SCContentFilter
    static func list() async throws -> [Target] {
        guard CGPreflightScreenCaptureAccess() else { throw TiltError.access }
        let c = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let main = CGMainDisplayID()
        let screens = c.displays.sorted { $0.displayID == main && $1.displayID != main }
        let monitors = screens.enumerated().map { i, d in
            let b = CGDisplayBounds(d.displayID)
            let id = CGDisplayCreateUUIDFromDisplayID(d.displayID)?.takeRetainedValue()
            let name = d.displayID == main ? "Main display" : "Display \(i+1)"
            return Target(
                source: .init(
                    id: "d:" + (id.map { CFUUIDCreateString(nil, $0) as String } ?? String(d.displayID)),
                    title: name, width: Int(b.width), height: Int(b.height), desktopPointer: true), bounds: b, owner: nil,
                displayID: d.displayID, filter: SCContentFilter(display: d, excludingWindows: []))
        }
        let windows = c.windows.compactMap { w -> Target? in
            guard w.windowLayer == 0, w.isOnScreen, w.frame.width >= 160, w.frame.height >= 100,
                let app = w.owningApplication, app.processID != getpid(), !app.applicationName.isEmpty
            else { return nil }
            let title = String((w.title ?? "").prefix(80))
            let label = String(app.applicationName.prefix(48)) + (title.isEmpty ? "" : " — " + title)
            return Target(
                source: .init(
                    id: "w:\(app.processID):\(w.windowID)", title: label, width: Int(w.frame.width),
                    height: Int(w.frame.height), desktopPointer: true), bounds: w.frame, owner: app.processID,
                filter: SCContentFilter(desktopIndependentWindow: w))
        }
        return (monitors + windows.prefix(80)).filter { $0.source.width > 0 && $0.source.height > 0 }
    }
}

// The capture queue is serial. The client returns one credit per decoded frame.
// When credits run out we replace an unencoded pixel buffer, never a delta frame.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    let target: Target
    private let queue = DispatchQueue(label: "tech.nanthai.tilt.encode", qos: .userInteractive)
    private var stream: SCStream?
    private let encoder: Encoder
    private var credits = Int(StreamGate.limit)
    private var newest: (CVPixelBuffer, CMTime)?
    private let size: (Int, Int)
    private let quality: Quality
    private let sound: Bool
    private var cancelled = false
    var video: ((Data) -> Void)?
    var audio: ((Data) -> Void)?
    var failed: ((String) -> Void)?
    init(target: Target, quality: Quality, sound: Bool) throws {
        self.target = target
        self.quality = quality
        self.sound = sound
        size = quality.size(target.source)
        encoder = try Encoder(width: size.0, height: size.1, quality: quality)
        super.init()
    }
    @MainActor func start() async throws {
        guard !cancelled else { return }
        let config = SCStreamConfiguration()
        config.width = size.0
        config.height = size.1
        config.queueDepth = 4
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(quality.fps))
        config.showsCursor = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.scalesToFit = true
        config.ignoreShadowsSingleWindow = true
        config.capturesAudio = sound
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 24000
        config.channelCount = 1
        let s = SCStream(filter: target.filter, configuration: config, delegate: self)
        self.stream = s
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if sound { try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        try await s.startCapture()
        if cancelled { try? await s.stopCapture() }
    }
    func stop() {
        cancelled = true
        video = nil
        audio = nil
        failed = nil
        if let s = stream {
            stream = nil
            s.stopCapture(completionHandler: { _ in })
        }
        queue.async { [weak self] in self?.newest = nil }
    }
    func release(_ n: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            self.credits = min(Int(StreamGate.limit), self.credits + n)
            self.drain()
        }
    }
    private func drain() {
        guard credits > 0, let (image, time) = newest else { return }
        newest = nil
        credits -= 1
        encoder.encode(image, at: time) { [weak self] bytes in
            DispatchQueue.main.async { [weak self] in
                guard let bytes else {
                    self?.failed?(TiltError.video.rawValue)
                    return
                }
                self?.video?(bytes)
            }
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.failed?(error.localizedDescription) }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio {
            guard let bytes = Self.pcm(sample) else { return }
            DispatchQueue.main.async { [weak self] in self?.audio?(bytes) }
            return
        }
        guard type == .screen, sample.isValid,
            let meta =
                (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first,
            let raw = meta[.status] as? Int, let status = SCFrameStatus(rawValue: raw)
        else { return }
        if status == .idle { return }
        if status == .blank || status == .suspended || status == .stopped {
            DispatchQueue.main.async { [weak self] in
                self?.failed?("Sharing paused on this Mac. Check the display and lock screen.")
            }
            return
        }
        guard status == .complete, let image = sample.imageBuffer else { return }
        newest = (image, sample.presentationTimeStamp)
        drain()
    }
    // ScreenCaptureKit mono float PCM to 24 kHz signed 16-bit little-endian.
    static func pcm(_ sample: CMSampleBuffer) -> Data? {
        guard let a = sample.formatDescription?.audioStreamBasicDescription,
            a.mSampleRate == 24000, a.mChannelsPerFrame == 1, a.mBitsPerChannel == 32,
            a.mFormatID == kAudioFormatLinearPCM, a.mFormatFlags & kAudioFormatFlagIsFloat != 0,
            let block = sample.dataBuffer
        else { return nil }
        let n = sample.numSamples
        guard (1...8192).contains(n), CMBlockBufferGetDataLength(block) >= 4 * n else { return nil }
        var values = [Float](repeating: 0, count: n)
        let result = values.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress!)
        }
        guard result == noErr else { return nil }
        return quantize(values)
    }
    static func quantize(_ values: [Float]) -> Data {
        let integers = values.map { Int16(max(-1, min(1, $0.isFinite ? $0 : 0)) * 32767).littleEndian }
        return integers.withUnsafeBytes { Data($0) }
    }
}
