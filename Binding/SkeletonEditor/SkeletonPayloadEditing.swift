import Foundation
import CellBase

/// The value types the inspector offers for a Button payload. The web inspector infers
/// bool, number and string from the value (`porthole-webo.js` `inferInspectorValueKind`);
/// JSON covers objects and lists, which web reaches through the raw JSON of the draft.
enum SkeletonPayloadKind: String, CaseIterable, Identifiable {
    case bool
    case number
    case text
    case json

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bool: return "bool"
        case .number: return "tall"
        case .text: return "tekst"
        case .json: return "JSON"
        }
    }
}

enum SkeletonPayloadParseError: Error, Equatable {
    case notBool
    case notNumber
    case invalidJSON

    var message: String {
        switch self {
        case .notBool: return "Bool-felt må være true eller false."
        case .notNumber: return "Forventet tallverdi."
        case .invalidJSON: return "Ugyldig JSON."
        }
    }
}

enum SkeletonPayloadEditing {
    static func kind(of value: ValueType?) -> SkeletonPayloadKind {
        switch value {
        case .bool?: return .bool
        case .number?, .integer?, .float?: return .number
        case .string?: return .text
        case nil: return .bool
        default: return .json
        }
    }

    static func draftText(for value: ValueType?) -> String {
        switch value {
        case .bool(let flag)?: return flag ? "true" : "false"
        case .number(let number)?, .integer(let number)?: return String(number)
        case .float(let number)?: return String(number)
        case .string(let text)?: return text
        case nil: return ""
        case let other?:
            // Plain JSON, as web shows it (not the explicit-entries wire form of an Object).
            guard let plain = plainJSON(other),
                  let data = try? JSONSerialization.data(withJSONObject: plain, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]),
                  let text = String(data: data, encoding: .utf8) else {
                return ""
            }
            return text
        }
    }

    static func parse(_ text: String, as kind: SkeletonPayloadKind) -> Result<ValueType, SkeletonPayloadParseError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .bool:
            switch trimmed.lowercased() {
            case "true": return .success(.bool(true))
            case "false": return .success(.bool(false))
            default: return .failure(.notBool)
            }
        case .number:
            if let integer = Int(trimmed) {
                return .success(.integer(integer))
            }
            let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
            guard let number = Double(normalized), number.isFinite else {
                return .failure(.notNumber)
            }
            return .success(.float(number))
        case .text:
            return .success(.string(trimmed))
        case .json:
            guard let data = trimmed.data(using: .utf8),
                  let plain = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
                  let value = valueType(fromPlainJSON: plain) else {
                return .failure(.invalidJSON)
            }
            return .success(value)
        }
    }

    /// Plain JSON (JSONSerialization output) to ValueType: objects, lists, strings, numbers, bools, null.
    static func valueType(fromPlainJSON plain: Any) -> ValueType? {
        switch plain {
        case is NSNull:
            return .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            let double = number.doubleValue
            if double.rounded() == double, abs(double) < 9.0e15 { return .integer(number.intValue) }
            return .float(double)
        case let text as String:
            return .string(text)
        case let list as [Any]:
            var values: ValueTypeList = []
            for item in list {
                guard let value = valueType(fromPlainJSON: item) else { return nil }
                values.append(value)
            }
            return .list(values)
        case let dictionary as [String: Any]:
            var object: Object = [:]
            for (key, item) in dictionary {
                guard let value = valueType(fromPlainJSON: item) else { return nil }
                object[key] = value
            }
            return .object(object)
        default:
            return nil
        }
    }

    /// ValueType to plain JSON, or nil for values that have no plain JSON form (cells, identities…).
    static func plainJSON(_ value: ValueType) -> Any? {
        switch value {
        case .null: return NSNull()
        case .bool(let flag): return flag
        case .number(let number), .integer(let number): return number
        case .float(let number): return number
        case .string(let text): return text
        case .list(let list):
            var items: [Any] = []
            for item in list {
                guard let plain = plainJSON(item) else { return nil }
                items.append(plain)
            }
            return items
        case .object(let object):
            var dictionary: [String: Any] = [:]
            for (key, item) in object {
                guard let plain = plainJSON(item) else { return nil }
                dictionary[key] = plain
            }
            return dictionary
        default:
            return nil
        }
    }
}

enum SkeletonRawNodeError: Error, Equatable {
    case invalidJSON(String)
    case unsupportedElement
    case rejectedAtPath

    var message: String {
        switch self {
        case .invalidJSON(let detail): return "Ugyldig JSON for et skeleton-element: \(detail)"
        case .unsupportedElement: return "Elementtypen er ukjent for denne versjonen av appen."
        case .rejectedAtPath: return "Elementet kan ikke stå her (radmalen i en List må være en VStack)."
        }
    }
}

/// Raw JSON for one selected node, the same shape the web inspector shows under «Raw node».
enum SkeletonRawNodeEditing {
    static func encode(_ element: SkeletonElement) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(element), let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        return text
    }

    static func decode(_ text: String) -> Result<SkeletonElement, SkeletonRawNodeError> {
        guard let data = text.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8) else {
            return .failure(.invalidJSON("tom tekst"))
        }
        do {
            let element = try JSONDecoder().decode(SkeletonElement.self, from: data)
            if case .Unsupported = element {
                return .failure(.unsupportedElement)
            }
            return .success(element)
        } catch {
            return .failure(.invalidJSON(String(describing: error).prefix(160).description))
        }
    }
}
