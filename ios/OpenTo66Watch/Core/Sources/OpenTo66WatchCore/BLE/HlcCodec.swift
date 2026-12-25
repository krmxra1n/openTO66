public struct HlcHeader: Equatable, Sendable {
    public var command: UInt8
    public var currentBlock: Int
    public var dataLength: Int
    public var totalLength: Int
    public var totalBlocks: Int
}

public struct HlcPacket: Equatable, Sendable {
    public let header: HlcHeader
    public let data: Bytes
}

public struct HlcMessage: Equatable, Sendable {
    public let command: UInt8
    public let payload: Bytes
}

/// HLc çerçeveleme. Giden başlık `[cmd, blok, dataLen, totalLen, totalBlocks]`;
/// araçtan gelen başlıkta dataLen ile totalLen yer değiştirir (asimetrik).
public enum HlcCodec {
    public static let headerLength = BleGatt.hlcHeaderLength
    public static let maxBlocks = 0xff
    public static let maxLength = 0xffff
    public static let minMtu = 23

    public static func encode(command: UInt8, payload: Bytes, mtu: Int = BleGatt.attMtu) throws -> [Bytes] {
        guard BleMsg.isHlc(command) else { throw wrongClass(command) }
        guard mtu >= minMtu else { throw BleProtocolError.hlc("MTU \(minMtu) değerinden küçük olamaz.") }
        guard !payload.isEmpty else { throw BleProtocolError.hlc("Boş payload gönderilemez.") }
        guard payload.count <= maxLength else { throw BleProtocolError.hlc("Payload 65535 baytı aşamaz.") }
        let blockSize = mtu - headerLength
        let totalBlocks = (payload.count + blockSize - 1) / blockSize
        guard totalBlocks <= maxBlocks else { throw BleProtocolError.hlc("Blok sayısı 255 değerini aşıyor.") }
        return try (0..<totalBlocks).map { i in
            let start = i * blockSize
            let chunk = Bytes(payload[start..<min(start + blockSize, payload.count)])
            let header = HlcHeader(
                command: command,
                currentBlock: i + 1,
                dataLength: chunk.count,
                totalLength: payload.count,
                totalBlocks: totalBlocks
            )
            try validate(header, actualDataLength: chunk.count)
            return encodeHeader(header) + chunk
        }
    }

    static func encodeHeader(_ h: HlcHeader) -> Bytes {
        [h.command, UInt8(h.currentBlock)] + le16(h.dataLength) + le16(h.totalLength) + le16(h.totalBlocks)
    }

    public static func parsePacket(_ bytes: Bytes, fromCar: Bool = true) throws -> HlcPacket {
        guard bytes.count >= headerLength else {
            throw BleProtocolError.hlc("Illegal Argument, Message too short!")
        }
        let first = readLe16(bytes, 2)
        let second = readLe16(bytes, 4)
        let header = HlcHeader(
            command: bytes[0],
            currentBlock: Int(bytes[1]),
            dataLength: fromCar ? second : first,
            totalLength: fromCar ? first : second,
            totalBlocks: readLe16(bytes, 6)
        )
        let data = Bytes(bytes[headerLength...])
        try validate(header, actualDataLength: data.count)
        return HlcPacket(header: header, data: data)
    }

    static func validate(_ h: HlcHeader, actualDataLength: Int) throws {
        guard BleMsg.isHlc(h.command) else { throw wrongClass(h.command) }
        guard h.currentBlock >= 1, h.totalBlocks >= 1, h.dataLength >= 1, h.totalLength >= 1 else {
            throw BleProtocolError.hlc("Some values cant be so low or negative")
        }
        guard h.dataLength == actualDataLength else {
            throw BleProtocolError.hlc("Length of claimed Data and actual data don't match")
        }
        guard h.totalLength >= h.dataLength else {
            throw BleProtocolError.hlc("Total Length is below packet length")
        }
        guard h.totalBlocks >= h.currentBlock else {
            throw BleProtocolError.hlc("Total Blocks is below current block")
        }
        if h.totalBlocks == 1 && h.dataLength != h.totalLength {
            throw BleProtocolError.hlc("can't be only block with uncompleted data")
        }
        if h.dataLength == h.totalLength && h.currentBlock != h.totalBlocks {
            throw prematureCompletion
        }
    }

    static func wrongClass(_ id: UInt8) -> BleProtocolError {
        .hlc("wrong Ble Message class: 0x\(String(id, radix: 16))")
    }

    static let prematureCompletion = BleProtocolError.hlc(
        "Total length cannot be completed without this being the last packet and vice versa"
    )
}

/// Blokları sırayla birleştirir. Eksik, yinelenen veya uyumsuz blokta sıfırlanır.
public struct HlcReassembler: Sendable {
    private let fromCar: Bool
    private var first: HlcHeader?
    private var lastBlock = 0
    private var buffer = Bytes()

    public init(fromCar: Bool = true) { self.fromCar = fromCar }

    public var inProgress: Bool { lastBlock > 0 }

    public mutating func reset() {
        first = nil
        lastBlock = 0
        buffer.removeAll()
    }

    public mutating func add(_ raw: Bytes) throws -> HlcMessage? {
        do {
            return try append(try HlcCodec.parsePacket(raw, fromCar: fromCar))
        } catch {
            reset()
            throw error
        }
    }

    private mutating func append(_ packet: HlcPacket) throws -> HlcMessage? {
        let h = packet.header
        if let first {
            guard h.command == first.command, h.totalLength == first.totalLength,
                  h.totalBlocks == first.totalBlocks
            else { throw BleProtocolError.hlc("Packets are incompatible") }
            guard h.currentBlock <= lastBlock + 1 else {
                throw BleProtocolError.hlc("ERROR: missing Packet before")
            }
            guard h.currentBlock > lastBlock else {
                throw BleProtocolError.hlc("Packets are incompatible (tekrar/sıra dışı blok)")
            }
        } else {
            guard h.currentBlock == 1 else { throw BleProtocolError.hlc("ERROR: missing Packet before") }
            first = h
        }
        buffer += packet.data
        lastBlock = h.currentBlock
        guard buffer.count <= h.totalLength else {
            throw BleProtocolError.hlc("Total Length is below packet length")
        }
        let isLast = h.currentBlock == h.totalBlocks
        let complete = buffer.count == h.totalLength
        if isLast && !complete {
            throw BleProtocolError.hlc("messageAcknowledgment: last Block but not completed")
        }
        if complete && !isLast { throw HlcCodec.prematureCompletion }
        guard isLast else { return nil }
        let message = HlcMessage(command: h.command, payload: buffer)
        reset()
        return message
    }
}
