public struct SplitMix64: Equatable, Codable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var x = state
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        return x ^ (x >> 31)
    }

    public mutating func index(_ count: Int) -> Int {
        precondition(count > 0)
        let n = UInt64(count)
        let threshold = (0 &- n) % n
        var draw = next()
        while draw < threshold {
            draw = next()
        }
        return Int(draw % n)
    }

    public mutating func shuffle<T>(_ array: inout [T]) {
        for i in stride(from: array.count - 1, through: 1, by: -1) {
            array.swapAt(i, index(i + 1))
        }
    }
}

public struct Streams: Equatable, Codable {
    public var board: SplitMix64
    public var orders: SplitMix64
    public var shop: SplitMix64

    public init(seed: UInt16) {
        var root = SplitMix64(seed: UInt64(seed))
        board = SplitMix64(seed: root.next())
        orders = SplitMix64(seed: root.next())
        shop = SplitMix64(seed: root.next())
    }
}

public struct ChallengeCode: Equatable, Codable {
    public enum CodeError: Error, Equatable {
        case outOfRange, format, checksum
    }

    public let seed: UInt16
    public let version: UInt8
    public let location: UInt8

    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ".utf8)

    public init(seed: UInt16, version: UInt8 = 2, location: UInt8 = 0) throws {
        guard version < 16, location < 32 else { throw CodeError.outOfRange }
        self.seed = seed
        self.version = version
        self.location = location
    }

    public init(_ text: String) throws {
        guard text.utf8.count == 6 else { throw CodeError.format }
        var bits: UInt32 = 0
        for byte in text.utf8 {
            guard let digit = Self.alphabet.firstIndex(of: byte) else { throw CodeError.format }
            bits = (bits << 5) | UInt32(digit)
        }
        let payload = bits >> 5
        guard Self.checksum(payload) == (bits & 31) else { throw CodeError.checksum }
        try self.init(
            seed: UInt16(payload & 0xFFFF),
            version: UInt8(payload >> 21),
            location: UInt8((payload >> 16) & 31)
        )
    }

    public var text: String {
        let payload = (UInt32(version) << 21) | (UInt32(location) << 16) | UInt32(seed)
        let bits = (payload << 5) | Self.checksum(payload)
        let bytes = stride(from: 25, through: 0, by: -5).map { shift in
            Self.alphabet[Int((bits >> shift) & 31)]
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func checksum(_ payload: UInt32) -> UInt32 {
        var crc: UInt32 = 0
        for i in stride(from: 24, through: 0, by: -1) {
            let feedback = (crc >> 4) ^ ((payload >> i) & 1)
            crc = ((crc << 1) & 31) ^ (feedback == 1 ? 5 : 0)
        }
        return crc
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        try self.init(container.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}
