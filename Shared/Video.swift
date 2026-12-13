import CoreMedia
import Foundation
import VideoToolbox

// One access unit per packet. The first two lengths prefix optional SPS/PPS.
// The remaining bytes are the original AVCC block with 4-byte NAL lengths.
enum VideoWire {
    static func pack(_ sample: CMSampleBuffer) throws -> Data {
        guard let block = sample.dataBuffer, let format = sample.formatDescription else {
            throw TiltError.video
        }
        let size = CMBlockBufferGetDataLength(block)
        guard size > 0 && size < Packet.maxBytes - 65536 else { throw TiltError.video }
        var packet = Data()
        for i in 0...1 {
            var ptr: UnsafePointer<UInt8>?
            var count = 0
            guard
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: i, parameterSetPointerOut: &ptr, parameterSetSizeOut: &count,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr,
                let ptr, (1...16384).contains(count)
            else { throw TiltError.video }
            packet.appendBE(UInt16(count))
            packet.append(ptr, count: count)
        }
        var bytes = Data(count: size)
        let status = bytes.withUnsafeMutableBytes { ptr in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: ptr.baseAddress!)
        }
        guard status == noErr else { throw TiltError.video }
        packet.append(bytes)
        return packet
    }

    static func unpack(_ bytes: Data) throws -> CMSampleBuffer {
        var offset = 0
        func parameter() throws -> Data {
            let length = Int(try bytes.readBE(offset, UInt16.self))
            offset += 2
            guard (1...16384).contains(length), offset + length < bytes.count else { throw TiltError.malformed }
            defer { offset += length }
            return bytes.subdata(in: offset..<(offset + length))
        }
        let sps = try parameter()
        let pps = try parameter()
        var desc: CMFormatDescription?
        let result = sps.withUnsafeBytes { s in
            pps.withUnsafeBytes { p in
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2,
                    parameterSetPointers: [
                        s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!,
                    ],
                    parameterSetSizes: [s.count, p.count], nalUnitHeaderLength: 4, formatDescriptionOut: &desc)
            }
        }
        guard result == noErr, let desc else { throw TiltError.video }
        let dimensions = CMVideoFormatDescriptionGetDimensions(desc)
        guard (1...1920).contains(dimensions.width), (1...1920).contains(dimensions.height) else {
            throw TiltError.video
        }
        let n = bytes.count - offset
        var block: CMBlockBuffer?
        guard n > 4,
            CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: n,
                blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: n,
                flags: 0, blockBufferOut: &block) == noErr,
            let block
        else { throw TiltError.video }
        let status = bytes.withUnsafeBytes { p in
            CMBlockBufferReplaceDataBytes(
                with: p.baseAddress!.advanced(by: offset), blockBuffer: block, offsetIntoDestination: 0,
                dataLength: n)
        }
        guard status == noErr else { throw TiltError.video }
        var sample: CMSampleBuffer?
        guard
            CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: desc, sampleCount: 1,
                sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
                sampleSizeArray: [n], sampleBufferOut: &sample) == noErr, let sample
        else { throw TiltError.video }
        return sample
    }
}

final class VideoDecoder {
    private var session: VTDecompressionSession?
    private var format: CMFormatDescription?
    deinit { if let session { VTDecompressionSessionInvalidate(session) } }
    // Runs on a dedicated serial queue. No reordering or independent frame dropping.
    func decode(_ bytes: Data) throws -> CVPixelBuffer {
        let sample = try VideoWire.unpack(bytes)
        guard let desc = sample.formatDescription else { throw TiltError.video }
        if let old = format, !CMFormatDescriptionEqual(old, otherFormatDescription: desc) {
            throw TiltError.video
        }
        if session == nil {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: String],
            ]
            guard
                VTDecompressionSessionCreate(
                    allocator: kCFAllocatorDefault, formatDescription: desc, decoderSpecification: nil,
                    imageBufferAttributes: attrs as CFDictionary, outputCallback: nil,
                    decompressionSessionOut: &session) == noErr
            else { throw TiltError.video }
            format = desc
        }
        guard let session else { throw TiltError.video }
        var output: CVPixelBuffer?
        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sample, flags: [], infoFlagsOut: nil
        ) { status, _, image, _, _ in
            if status == noErr { output = image }
        }
        guard status == noErr, let output else { throw TiltError.video }
        return output
    }
}
