import Foundation

/// WatchConnectivity sözlüğünün tipli, `Sendable` karşılığı.
///
/// Android'deki Java serileştirmesi iOS'ta yoktur; `WCSession` property-list
/// türleri taşır. Bool/sayı ayrımı `NSNumber` üzerinde korunur.
public enum WireValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([WireValue])
    case map([String: WireValue])

    public init(native raw: Any?) {
        guard let raw, !(raw is NSNull) else {
            self = .null
            return
        }
        if let value = raw as? WireValue {
            self = value
            return
        }
        if let s = raw as? String {
            self = .string(s)
            return
        }
        if let number = WireValue.number(raw) {
            self = number
            return
        }
        if let m = raw as? [String: Any] {
            self = .map(m.mapValues { WireValue(native: $0) })
            return
        }
        if let m = raw as? [AnyHashable: Any] {
            var out: [String: WireValue] = [:]
            for (key, value) in m {
                if let key = key.base as? String { out[key] = WireValue(native: value) }
            }
            self = .map(out)
            return
        }
        if let a = raw as? [Any] {
            self = .array(a.map { WireValue(native: $0) })
            return
        }
        self = .null
    }

    private static func number(_ raw: Any) -> WireValue? {
        #if canImport(Darwin)
        guard let n = raw as? NSNumber else { return nil }
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
        return CFNumberIsFloatType(n) ? .double(n.doubleValue) : .int(n.int64Value)
        #else
        switch raw {
        case let v as Bool: return .bool(v)
        case let v as Int: return .int(Int64(v))
        case let v as Int64: return .int(v)
        case let v as Int32: return .int(Int64(v))
        case let v as Double: return .double(v)
        case let v as Float: return .double(Double(v))
        default: return nil
        }
        #endif
    }

    /// `null` taşınamaz: `NSNull` property-list türü değildir ve WCSession reddeder.
    public var propertyList: Any? {
        switch self {
        case .null: return nil
        case .bool(let v): return v
        case .int(let v): return Int(v)
        case .double(let v): return v
        case .string(let v): return v
        case .array(let v): return v.compactMap(\.propertyList)
        case .map(let v): return v.compactMapValues(\.propertyList)
        }
    }

    var map: [String: WireValue]? {
        if case .map(let v) = self { return v }
        return nil
    }

    var string: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    var bool: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    var finiteDouble: Double? {
        switch self {
        case .int(let v): return Double(v)
        case .double(let v): return v.isFinite ? v : nil
        default: return nil
        }
    }
}

extension WireValue: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "WireValue(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}
