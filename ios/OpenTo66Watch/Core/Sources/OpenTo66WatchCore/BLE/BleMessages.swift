import Foundation

public enum BleMessageSizes {
    public static let challenge = 10
    public static let signature = 64
    public static let counter = 6
    public static let cmdTime = 8
    public static let carStatus = 15

    public static let signedChallengeFromCar = challenge + counter + signature // 80
    public static let command = cmdTime + challenge + signature // 82
    public static let carStatusMessage = carStatus + counter + signature // 85
}

struct CarSignedChallenge {
    let signedData: Bytes
    let challenge: Bytes
    let counter: Int64
    let signature: Bytes
}

struct CarStatusMessage {
    let status: CarStatus
    let counter: Int64
    let signedData: Bytes
    let signature: Bytes
}

enum BleMessages {
    static func parseCarPublicKey(_ payload: Bytes) throws -> Bytes {
        try requireSize(payload, EcdsaP256.uncompressedPublicKeyLength, "0x21 payload")
        guard payload[0] == 0x04 else {
            throw BleProtocolError.message("0x21 public key 0x04 ile başlamalı.")
        }
        return payload
    }

    static func parseCarChallenge(_ payload: Bytes) throws -> Bytes {
        try requireSize(payload, BleMessageSizes.challenge, "0x27 payload")
        return payload
    }

    static func signedChallenge(challenge: Bytes, signature: Bytes) throws -> Bytes {
        try requireSize(challenge, BleMessageSizes.challenge, "challenge")
        try requireSize(signature, BleMessageSizes.signature, "imza")
        return challenge + signature
    }

    static func parseCarSignedChallenge(_ payload: Bytes) throws -> CarSignedChallenge {
        try requireSize(payload, BleMessageSizes.signedChallengeFromCar, "0x22 (car→app) payload")
        let signedEnd = BleMessageSizes.challenge + BleMessageSizes.counter
        return CarSignedChallenge(
            signedData: Bytes(payload[..<signedEnd]),
            challenge: Bytes(payload[..<BleMessageSizes.challenge]),
            counter: readCounter(payload, BleMessageSizes.challenge),
            signature: Bytes(payload[signedEnd...])
        )
    }

    static func parseCarStatus(_ payload: Bytes) throws -> CarStatusMessage {
        try requireSize(payload, BleMessageSizes.carStatusMessage, "0x26 payload")
        let signedEnd = BleMessageSizes.carStatus + BleMessageSizes.counter
        return CarStatusMessage(
            status: try CarStatus(bytes: Bytes(payload[..<BleMessageSizes.carStatus])),
            counter: readCounter(payload, BleMessageSizes.carStatus),
            signedData: Bytes(payload[..<signedEnd]),
            signature: Bytes(payload[signedEnd...])
        )
    }

    /// UTC: `[komut, yıl_hi, yıl_lo, ay, gün, saat, dk, sn]`.
    static func cmdTime(_ command: CarCommand, epochMs: Int64) throws -> Bytes {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let t = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: Date(timeIntervalSince1970: Double(epochMs) / 1000)
        )
        guard let year = t.year, let month = t.month, let day = t.day,
              let hour = t.hour, let minute = t.minute, let second = t.second,
              (0...0xffff).contains(year)
        else { throw BleProtocolError.message("Yıl 16 bit aralığı dışında.") }
        return [command.rawValue, UInt8(year >> 8), UInt8(year & 0xff)]
            + [month, day, hour, minute, second].map { UInt8($0) }
    }

    /// İmzalanan 18 bayt: `cmdTime(8) ‖ araç challenge(10)`.
    static func commandSignedData(_ command: CarCommand, epochMs: Int64, carChallenge: Bytes) throws -> Bytes {
        try requireSize(carChallenge, BleMessageSizes.challenge, "challenge")
        return try cmdTime(command, epochMs: epochMs) + carChallenge
    }

    static func randomChallenge() -> Bytes {
        // SystemRandomNumberGenerator Apple platformlarında kriptografik üreteçtir.
        (0..<BleMessageSizes.challenge).map { _ in UInt8.random(in: .min ... .max) }
    }

    private static func requireSize(_ data: Bytes, _ expected: Int, _ what: String) throws {
        guard data.count == expected else { throw BleProtocolError.message("\(what) \(expected) bayt olmalı.") }
    }

    private static func readCounter(_ data: Bytes, _ offset: Int) -> Int64 {
        (0..<BleMessageSizes.counter).reversed().reduce(Int64(0)) { $0 << 8 | Int64(data[offset + $1]) }
    }
}
