//
//  JSONValue+Paths.swift
//  osaurus
//
//  The `JSONValue` helpers automations read payloads with. Upstream keeps
//  them in `WorkflowDefinition.swift`, which Intel doesn't have.
//

import Foundation

extension JSONValue {
    /// Dot-path lookup into objects and (numeric segments) arrays.
    public func value(atPath path: String) -> JSONValue? {
        var current: JSONValue = self
        for part in path.split(separator: ".").map(String.init) {
            switch current {
            case .object(let dict):
                guard let next = dict[part] else { return nil }
                current = next
            case .array(let list):
                guard let i = Int(part), list.indices.contains(i) else { return nil }
                current = list[i]
            default:
                return nil
            }
        }
        return current
    }

    /// Compact JSON text, keys sorted.
    public var compactJSONString: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }
}
