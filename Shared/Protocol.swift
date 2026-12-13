import CryptoKit
import Foundation

enum TiltError: String, Error, LocalizedError {
    case invitation = "This isn’t a valid Tilt invitation. Create a new code on your Mac."
    case malformed = "Both devices need compatible versions of Tilt."
    case disconnected = "Connection ended. Check that both devices are online."
    case timeout = "No fresh response. Check the Mac and Tailscale, then reconnect."
    case storage = "Tilt couldn’t access this device’s Keychain."
    case video = "The video stream couldn’t start. Try another display or quality."
    case access = "Allow screen recording in System Settings and reopen Tilt."
    case missing = "That display or window is unavailable. Pick another source."
    var errorDescription: String? { L10n.text(rawValue) }
}

struct Invitation: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var addresses: [String]
    var port: UInt16
    var key: Data
    static let service = "_nanthaitilt._tcp"
    static var discoveryEpoch: Int { Int(Date().timeIntervalSince1970 / 3600) }
    func serviceName(_ epoch: Int) -> String {
        let payload = Data("Tilt v2 discovery \(id.uuidString) \(epoch)".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: payload, using: SymmetricKey(data: key))
        return mac.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
    static func newKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }
    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return "tilt2:" + ((try? encoder.encode(self)) ?? Data()).base64EncodedString()
    }
    static func parse(_ raw: String) throws -> Self {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("tilt2:"), s.utf8.count <= 4096,
            let d = Data(base64Encoded: String(s.dropFirst(6))),
            let v = try? JSONDecoder().decode(Self.self, from: d),
            v.key.count == 32, v.port > 1023, v.name.count <= 80,
            !v.name.isEmpty, v.addresses.count <= 12, v.addresses.allSatisfy(validAddress)
        else { throw TiltError.invitation }
        return v
    }
    static func validAddress(_ s: String) -> Bool {
        guard !s.isEmpty, s.utf8.count <= 253 else { return false }
        return s.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                || [45, 46, 58].contains($0)
        }
    }
}

struct Source: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let width: Int
    let height: Int
    // Older hosts omit this field. Sending those hosts a new input case would
    // close their session, so the Mac viewer falls back to point-and-click.
    var desktopPointer: Bool? = nil
    var window: Bool { id.hasPrefix("w:") }

    // Display titles come from the host in canonical form. Window titles
    // belong to the user and must never be treated as localisation keys.
    var displayName: String {
        guard !window else { return title }
        if title == "Main display" { return L10n.text(title) }
        if title.hasPrefix("Display "), let n = Int(title.dropFirst(8)) {
            return L10n.format("Display %@", String(n))
        }
        return title
    }
}
enum Quality: String, Codable, CaseIterable {
    case travel = "Travel"
    case balanced = "Balanced"
    case sharp = "Sharp"

    // Preserve the existing wire value and saved per-Mac preference.
    var label: String { L10n.text(self == .travel ? "Low bandwidth" : rawValue) }
    var pixels: Int {
        switch self {
        case .travel: 960
        case .balanced: 1440
        case .sharp: 1920
        }
    }
    var fps: Int {
        switch self {
        case .travel: 12
        case .balanced: 24
        case .sharp: 30
        }
    }
    var bitrate: Int {
        switch self {
        case .travel: 750_000
        case .balanced: 2_400_000
        case .sharp: 5_000_000
        }
    }
    func size(_ source: Source) -> (Int, Int) {
        let scale = Double(pixels) / Double(max(1, source.width, source.height))
        func even(_ length: Int) -> Int { max(16, Int(Double(length) * scale / 2) * 2) }
        return (even(source.width), even(source.height))
    }
}

enum Modifier: String, Codable, Hashable, CaseIterable {
    case shift = "⇧"
    case option = "⌥"
    case command = "⌘"
    case control = "⌃"
}
enum PointerPhase: String, Codable {
    case hover, down, drag, up, secondary
}

enum Input: Codable, Equatable {
    case move(Double, Double)
    case click(Bool)
    case drag(Bool)
    case scroll(Double, Double)
    case point(Double, Double, Bool)
    case pointer(Double, Double, PointerPhase, Set<Modifier>, Int)
    case key(String, Set<Modifier>)
    case insert(String)
    case release
    var valid: Bool {
        switch self {
        case .move(let x, let y), .scroll(let x, let y): return abs(x) <= 8192 && abs(y) <= 8192
        case .point(let x, let y, _): return (0...1).contains(x) && (0...1).contains(y)
        case .pointer(let x, let y, _, _, let clicks):
            return (0...1).contains(x) && (0...1).contains(y) && (1...3).contains(clicks)
        case .key(let k, _): return (1...24).contains(k.utf8.count)
        case .insert(let s):
            return !s.isEmpty && s.utf8.count <= 8192 && s.allSatisfy { $0.utf16.count <= 20 }
                && !s.unicodeScalars.contains {
                    $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029
                }
        default: return true
        }
    }
    static func singleLine(_ s: String) -> String {
        s.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
    }
}
enum Message: Codable, Equatable {
    case hello(Int, UUID)
    case paired(UUID)
    case accepted
    case catalog([Source], Bool)
    case refresh, wakeDisplay
    case select(String, Quality, Bool, UUID)
    case streaming(UUID, Source, Bool)
    case viewed(UUID, UInt64)
    case pulse(UInt64)
    case reply(UInt64)
    // Older Duo versions opened a visible draft on a positive "focus" reply.
    // A distinct optional key keeps mixed-version clicks working without opening an editor.
    // Mark events sent from a Mac viewer to avoid feeding them back into
    // another viewer. Duo and existing clients omit this optional field.
    case input(UUID, UInt64, Input, directFocus: UUID? = nil, viewer: Bool? = nil)
    case textFocus(UUID, UUID, Bool)
    case problem(String)
    case notice(String)
    case stop
}

// Host timestamps never depend on the phone clock. An old control message expires
// even on a connection whose TCP buffers are still draining.
struct StreamGate {
    var token = UUID()
    var sent: UInt64 = 0
    var seen: UInt64 = 0
    var oldest: UInt64?
    static let limit: UInt64 = 4
    var available: Bool { sent - seen < Self.limit }
    mutating func queued(at time: UInt64) -> UInt64 {
        if seen == sent { oldest = time }
        sent += 1
        return sent
    }
    mutating func acknowledge(_ id: UUID, _ count: UInt64, now: UInt64) {
        guard token == id, count > seen, count <= sent else { return }
        seen = count
        oldest = seen < sent ? now : nil
    }
    func stalled(at now: UInt64) -> Bool { oldest.map { now >= $0 && now - $0 > 2000 } ?? false }
    func permits(_ id: UUID, pulse: UInt64, now: UInt64) -> Bool {
        token == id && seen > 0 && pulse > 0 && pulse <= now && now - pulse <= 1600 && !stalled(at: now)
    }
}
func millis() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1_000_000 }

extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ n: T) {
        Swift.withUnsafeBytes(of: n.bigEndian) { append(contentsOf: $0) }
    }
    func readBE<T: FixedWidthInteger>(_ offset: Int, _: T.Type) throws -> T {
        guard offset >= 0, count >= offset + MemoryLayout<T>.size else { throw TiltError.malformed }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self).bigEndian }
    }
}
enum Packet {
    case message(Message)
    case video(UUID, UInt64, Data)
    case audio(UUID, Data)
    static let maxBytes = 6 * 1024 * 1024
    static let controlLimit = 128 * 1024
    func frame() throws -> Data {
        var content = Data()
        switch self {
        case .message(let m):
            content.append(1)
            content.append(try JSONEncoder().encode(m))
            guard content.count <= Self.controlLimit else { throw TiltError.malformed }
        case .video(let id, let count, let bytes):
            content.append(2)
            withUnsafeBytes(of: id.uuid) { content.append(contentsOf: $0) }
            content.appendBE(count)
            content.append(bytes)
        case .audio(let id, let bytes):
            guard bytes.count <= 16384 else { throw TiltError.malformed }
            content.append(3)
            withUnsafeBytes(of: id.uuid) { content.append(contentsOf: $0) }
            content.append(bytes)
        }
        guard content.count <= Self.maxBytes else { throw TiltError.malformed }
        var result = Data()
        result.appendBE(UInt32(content.count))
        result.append(content)
        return result
    }
    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw TiltError.malformed }
        switch data.first {
        case 1:
            guard data.count <= controlLimit else { throw TiltError.malformed }
            return .message(try JSONDecoder().decode(Message.self, from: data.dropFirst()))
        case 2, 3:
            guard data.count > 17 else { throw TiltError.malformed }
            let id = UUID(uuid: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 1, as: uuid_t.self) })
            if data.first == 3 {
                guard data.count <= 16401 else { throw TiltError.malformed }
                return .audio(id, Data(data.dropFirst(17)))
            }
            guard data.count > 25 else { throw TiltError.malformed }
            return .video(id, try data.readBE(17, UInt64.self), Data(data.dropFirst(25)))
        default: throw TiltError.malformed
        }
    }
}

extension Invitation {
    static func tailAddress(_ s: String) -> Bool {
        let fields = s.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 4 else { return false }
        let parts = fields.compactMap { UInt8($0) }
        return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
    }
}
