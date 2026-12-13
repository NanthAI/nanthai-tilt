import Foundation
import VideoToolbox

final class Encoder {
    private var session: VTCompressionSession?
    init(width: Int, height: Int, quality: Quality) throws {
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault, width: Int32(width), height: Int32(height),
            codecType: kCMVideoCodecType_H264, encoderSpecification: nil, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &session)
        guard status == noErr, let session else { throw TiltError.video }
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_Main_AutoLevel,
            kVTCompressionPropertyKey_AverageBitRate: quality.bitrate,
            kVTCompressionPropertyKey_ExpectedFrameRate: quality.fps,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: quality.fps * 2,
        ]
        guard VTSessionSetProperties(session, propertyDictionary: properties as CFDictionary) == noErr,
            VTCompressionSessionPrepareToEncodeFrames(session) == noErr
        else { throw TiltError.video }
    }
    func encode(_ image: CVPixelBuffer, at time: CMTime, completion: @escaping (Data?) -> Void) {
        guard let session else {
            completion(nil)
            return
        }
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: image, presentationTimeStamp: time, duration: .invalid, frameProperties: nil,
            infoFlagsOut: nil
        ) { status, _, sample in
            guard status == noErr, let sample else {
                completion(nil)
                return
            }
            completion(try? VideoWire.pack(sample))
        }
        if status != noErr { completion(nil) }
    }
    func flush() {
        if let session { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) }
    }
    deinit { if let session { VTCompressionSessionInvalidate(session) } }
}
