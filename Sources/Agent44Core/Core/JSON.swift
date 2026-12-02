import Foundation

/// A JSON value. API responses are read into this and then through forgiving readers
/// (`string`, `int`, `bool`…): a missing or wrongly typed field becomes nil (or a
/// fallback) instead of a failure, so a server that adds or changes a field never
/// breaks an app.
public enum JSONValue: Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(_ value: String) { self = .string(value) }
    public init(_ value: Int) { self = .number(Double(value)) }
    public init(_ value: Double) { self = .number(value) }
    public init(_ value: Bool) { self = .bool(value) }

    public subscript(key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    public var string: String? { if case .string(let v) = self { return v }; return nil }
    public var bool: Bool? { if case .bool(let v) = self { return v }; return nil }
    public var double: Double? { if case .number(let v) = self { return v }; return nil }

    /// A whole number (a fractional one is truncated, as Dart's `num.toInt()` does).
    public var int: Int? {
        guard case .number(let v) = self, v.isFinite, abs(v) < 9.0e15 else { return nil }
        return Int(v)
    }

    public var object: [String: JSONValue]? { if case .object(let v) = self { return v }; return nil }
    public var array: [JSONValue]? { if case .array(let v) = self { return v }; return nil }
    public var isNull: Bool { if case .null = self { return true }; return false }

    /// Strings in an array; other items are skipped.
    public var strings: [String] { array?.compactMap(\.string) ?? [] }
}

extension JSONValue: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let v): try container.encode(v)
        case .number(let v):
            // Whole numbers go out without a fraction (`3`, not `3.0`).
            if v.rounded() == v, abs(v) < 9.0e15 { try container.encode(Int64(v)) } else { try container.encode(v) }
        case .string(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        }
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral
{
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
    public init(nilLiteral: ()) { self = .null }
}

public typealias JSONObject = [String: JSONValue]

package enum JSONCoding {
    /// Decodes [data] as JSON, or nil when it isn't (HTML, bytes that aren't UTF-8).
    package static func decode(_ data: Data) -> JSONValue? {
        guard String(data: data, encoding: .utf8) != nil else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    package static func encode(_ value: JSONValue) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // JSONValue can always be encoded: a non-finite number becomes null first.
        return (try? encoder.encode(value.finite)) ?? Data("null".utf8)
    }

    package static func encodeString(_ value: JSONValue) -> String { String(decoding: encode(value), as: UTF8.self) }
}

extension JSONValue {
    /// Non-finite numbers (which JSON can't hold) as null.
    var finite: JSONValue {
        switch self {
        case .number(let v) where !v.isFinite: return .null
        case .array(let items): return .array(items.map(\.finite))
        case .object(let object): return .object(object.mapValues(\.finite))
        default: return self
        }
    }
}

// MARK: - Readers

package func str(_ value: JSONValue?) -> String? { value?.string }
package func strOr(_ value: JSONValue?, _ fallback: String) -> String { value?.string ?? fallback }
package func integer(_ value: JSONValue?) -> Int? { value?.int }
package func boolean(_ value: JSONValue?, _ fallback: Bool = false) -> Bool { value?.bool ?? fallback }
package func obj(_ value: JSONValue?) -> JSONObject? { value?.object }
package func date(_ value: JSONValue?) -> Date? { value?.string.flatMap(ISODate.parse) }

/// The objects in [value] read with [read]; items that aren't objects, or that [read]
/// turns down, are skipped.
package func list<T>(_ value: JSONValue?, _ read: (JSONObject) -> T?) -> [T] {
    guard let items = value?.array else { return [] }
    return items.compactMap { $0.object.flatMap(read) }
}
