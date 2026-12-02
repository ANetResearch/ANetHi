import Foundation

/// A JSON Schema object (the subset Hi tools use): type, properties, required, enum, items, minimum/maximum,
/// minLength/maxLength, additionalProperties:false, description. Stored as plain JSON so it serializes exactly like pi's.
public struct JSONSchema: Sendable, Hashable, Codable {
    public var raw: JSONObject
    public init(_ raw: JSONObject) { self.raw = raw }
    public init(from decoder: any Decoder) throws { raw = try decoder.singleValueContainer().decode(JSONObject.self) }
    public func encode(to encoder: any Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(raw) }
    public var jsonValue: JSONValue { .object(raw) }

    // Builders
    public static func object(_ properties: [String: JSONSchema], required: [String] = [], description: String? = nil) -> JSONSchema {
        var o: JSONObject = ["type": "object", "properties": .object(properties.mapValues(\.jsonValue)), "additionalProperties": false]
        if !required.isEmpty { o["required"] = .array(required.map { .string($0) }) }
        if let description { o["description"] = .string(description) }
        return JSONSchema(o)
    }
    public static func string(_ description: String? = nil, maxLength: Int? = nil, minLength: Int? = nil, enumValues: [String]? = nil) -> JSONSchema {
        var o: JSONObject = ["type": "string"]
        if let description { o["description"] = .string(description) }
        if let maxLength { o["maxLength"] = .int(Int64(maxLength)) }
        if let minLength { o["minLength"] = .int(Int64(minLength)) }
        if let enumValues { o["enum"] = .array(enumValues.map { .string($0) }) }
        return JSONSchema(o)
    }
    public static func integer(_ description: String? = nil, minimum: Int? = nil, maximum: Int? = nil) -> JSONSchema {
        var o: JSONObject = ["type": "integer"]
        if let description { o["description"] = .string(description) }
        if let minimum { o["minimum"] = .int(Int64(minimum)) }
        if let maximum { o["maximum"] = .int(Int64(maximum)) }
        return JSONSchema(o)
    }
    public static func number(_ description: String? = nil) -> JSONSchema {
        var o: JSONObject = ["type": "number"]
        if let description { o["description"] = .string(description) }
        return JSONSchema(o)
    }
    public static func boolean(_ description: String? = nil) -> JSONSchema {
        var o: JSONObject = ["type": "boolean"]
        if let description { o["description"] = .string(description) }
        return JSONSchema(o)
    }
    public static func array(_ items: JSONSchema, maxItems: Int? = nil, description: String? = nil) -> JSONSchema {
        var o: JSONObject = ["type": "array", "items": items.jsonValue]
        if let maxItems { o["maxItems"] = .int(Int64(maxItems)) }
        if let description { o["description"] = .string(description) }
        return JSONSchema(o)
    }
}

public struct ValidationIssue: Sendable, Hashable { public var path: String; public var message: String }
public enum ValidationResult: Sendable { case ok(JSONObject), failed([ValidationIssue]) }

public enum JSONSchemaValidator {
    /// Coerces like pi's `validateToolArguments` (numeric strings, single value to one-item array, null for an omitted optional
    /// property is dropped), then checks. Returns the coerced object or every issue found.
    public static func validate(_ args: JSONObject, against schema: JSONSchema) -> ValidationResult {
        let coerced = coerce(.object(args), schema.raw, optional: false)
        var issues: [ValidationIssue] = []
        check(coerced, schema.raw, path: "", &issues)
        guard issues.isEmpty, case .object(let o) = coerced else { return .failed(issues.isEmpty ? [ValidationIssue(path: "root", message: "expected object")] : issues) }
        return .ok(o)
    }

    /// The text pi puts in the error tool result (agent-loop catch -> createErrorToolResult).
    public static func failureMessage(tool: String, issues: [ValidationIssue], received: JSONObject) -> String {
        let lines = issues.map { "  - \($0.path.isEmpty ? "root" : $0.path): \($0.message)" }.joined(separator: "\n")
        let json = JSONValue.object(received).prettyJS()
        return "Validation failed for tool \"\(tool)\":\n\(lines)\n\nReceived arguments:\n\(json)"
    }

    private static func typeName(_ v: JSONValue) -> String {
        switch v {
        case .string: "string"; case .int: "integer"; case .double: "number"; case .bool: "boolean"; case .null: "null"; case .object: "object"; case .array: "array"
        }
    }

    private static func types(_ s: JSONObject) -> [String] {
        switch s["type"] {
        case .string(let t)?: [t]
        case .array(let a)?: a.compactMap(\.stringValue)
        default: []
        }
    }

    private static func coerce(_ v: JSONValue, _ s: JSONObject, optional: Bool) -> JSONValue {
        let ts = types(s)
        if v.isNull, optional, !ts.contains("null") { return .null }   // caller drops it
        switch v {
        case .object(let o):
            guard ts.isEmpty || ts.contains("object") else { return v }
            let props = s["properties"]?.objectValue ?? [:]
            let req = Set((s["required"]?.arrayValue ?? []).compactMap(\.stringValue))
            var out: JSONObject = [:]
            for (k, x) in o {
                guard let ps = props[k]?.objectValue else { out[k] = x; continue }
                let c = coerce(x, ps, optional: !req.contains(k))
                if c.isNull, !req.contains(k), !types(ps).contains("null") { continue }
                out[k] = c
            }
            return .object(out)
        case .array(let a):
            guard ts.contains("array"), let items = s["items"]?.objectValue else { return v }
            return .array(a.map { coerce($0, items, optional: false) })
        case .string(let str):
            if ts.contains("string") || ts.isEmpty { return v }
            let t = str.trimmingCharacters(in: .whitespaces)
            if ts.contains("integer"), let i = Int64(t) { return .int(i) }
            if ts.contains("integer") || ts.contains("number"), let d = Double(t), d.isFinite {
                if ts.contains("integer") { if d == d.rounded() { return .int(Int64(d)) } } else { return d == d.rounded() && abs(d) < 9e15 ? .int(Int64(d)) : .double(d) }
            }
            if ts.contains("boolean") { if t == "true" { return .bool(true) }; if t == "false" { return .bool(false) } }
            return v
        case .int(let i):
            if ts.contains("string"), !ts.contains("integer"), !ts.contains("number") { return .string(String(i)) }
            if ts.contains("boolean"), !ts.contains("integer"), !ts.contains("number") { if i == 1 { return .bool(true) }; if i == 0 { return .bool(false) } }
            return v
        case .double(let d):
            if ts.contains("integer"), !ts.contains("number"), abs(d) < 9e15 { return .int(Int64(d.rounded(.towardZero))) }
            return v
        case .bool(let b):
            if ts.contains("string"), !ts.contains("boolean") { return .string(b ? "true" : "false") }
            return v
        case .null:
            return v
        }
    }

    private static func check(_ v: JSONValue, _ s: JSONObject, path: String, _ out: inout [ValidationIssue]) {
        func add(_ m: String) { out.append(ValidationIssue(path: path, message: m)) }
        let ts = types(s)
        if !ts.isEmpty {
            let ok = ts.contains { t in
                switch (t, v) {
                case ("object", .object), ("array", .array), ("string", .string), ("boolean", .bool), ("null", .null): true
                case ("integer", .int): true
                case ("integer", .double(let d)): d == d.rounded()
                case ("number", .int), ("number", .double): true
                default: false
                }
            }
            if !ok { add("expected \(ts.joined(separator: " or ")), got \(typeName(v))"); return }
        }
        if let e = s["enum"]?.arrayValue, !e.contains(where: { $0.semanticallyEqual(v) }) {
            add("expected one of " + JSONValue.array(e).canonicalString)
        }
        switch v {
        case .string(let str):
            if let m = s["minLength"]?.intValue, str.count < m { add("expected at least \(m) characters") }
            if let m = s["maxLength"]?.intValue, str.count > m { add("expected at most \(m) characters") }
        case .int, .double:
            if let x = v.doubleValue {
                if let m = s["minimum"]?.doubleValue, x < m { add("expected >= \(s["minimum"]!.canonicalString)") }
                if let m = s["maximum"]?.doubleValue, x > m { add("expected <= \(s["maximum"]!.canonicalString)") }
            }
        case .array(let a):
            if let m = s["maxItems"]?.intValue, a.count > m { add("expected at most \(m) items") }
            if let items = s["items"]?.objectValue { for (i, x) in a.enumerated() { check(x, items, path: path.isEmpty ? "\(i)" : "\(path).\(i)", &out) } }
        case .object(let o):
            let props = s["properties"]?.objectValue ?? [:]
            for r in (s["required"]?.arrayValue ?? []).compactMap(\.stringValue) where o[r] == nil {
                out.append(ValidationIssue(path: path.isEmpty ? r : "\(path).\(r)", message: "missing"))
            }
            for (k, x) in o.sorted(by: { $0.key < $1.key }) {
                let p = path.isEmpty ? k : "\(path).\(k)"
                if let ps = props[k]?.objectValue { check(x, ps, path: p, &out) }
                else if s["additionalProperties"]?.boolValue == false { out.append(ValidationIssue(path: p, message: "unknown field")) }
            }
        default: break
        }
    }
}
