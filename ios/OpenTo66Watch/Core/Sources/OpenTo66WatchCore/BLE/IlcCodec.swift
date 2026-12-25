public enum IlcAckState: UInt8, Sendable {
    case firstPackWaiting = 0
    case prePackReceived = 1
    case packComplete = 2
}

/// Sabit 8 baytlık kontrol mesajı: `[cmd, state, u16 LE, u32 LE]`.
public struct IlcMessage: Equatable, Sendable {
    public let command: UInt8
    public let ackState: IlcAckState
    public let u16: UInt16
    public let u32: UInt32

    public init(command: UInt8, ackState: IlcAckState, u16: UInt16, u32: UInt32) {
        self.command = command
        self.ackState = ackState
        self.u16 = u16
        self.u32 = u32
    }

    public static func request(_ command: UInt8, u32: UInt32 = 1) -> IlcMessage {
        IlcMessage(command: command, ackState: .firstPackWaiting, u16: 0, u32: u32)
    }

    public static func complete(_ command: UInt8, payloadLength: Int) -> IlcMessage {
        IlcMessage(command: command, ackState: .packComplete, u16: UInt16(clamping: payloadLength), u32: 0)
    }
}

public enum IlcCodec {
    public static let length = 8

    public static func encode(_ m: IlcMessage) throws -> Bytes {
        guard BleMsg.isIlc(m.command) else { throw BleProtocolError.ilc("Komut ILc aralığında değil.") }
        return [m.command, m.ackState.rawValue] + le16(Int(m.u16)) + le32(m.u32)
    }

    public static func decode(_ bytes: Bytes) throws -> IlcMessage {
        guard bytes.count == length else {
            throw BleProtocolError.ilc("Illegal Argument, Message not 8 Bytes long")
        }
        guard BleMsg.isIlc(bytes[0]) else {
            throw BleProtocolError.ilc("wrong Ble Message class: 0x\(String(bytes[0], radix: 16))")
        }
        guard let state = IlcAckState(rawValue: bytes[1]) else {
            throw BleProtocolError.ilc("Unknown Message Status")
        }
        return IlcMessage(
            command: bytes[0],
            ackState: state,
            u16: UInt16(readLe16(bytes, 2)),
            u32: readLe32(bytes, 4)
        )
    }
}
