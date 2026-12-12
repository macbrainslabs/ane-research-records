// independent-recompute: a second, independently written implementation that
// recomputes a cleanroom set's byte-reproducibility verdict and run accounting
// from the DATA formats only (cleanroom receipt, freeze manifest, frozen profile
// in git, baseline index.json, run dirs). Read-only on every input. Never runs a
// model. Never writes a log or ledger. Writes exactly one output file.
//
// Canonical JSON matches the definition used on the Dell (research-domain.mjs
// canonicalJSON): keys in the order JSON.stringify emits the key-sorted object (array-index
// keys first in ascending numeric order, then UTF-16 code-unit order), no whitespace,
// strings and numbers exactly as ECMAScript JSON.stringify writes them, -0 as 0,
// non-finite numbers and the keys __proto__/constructor/prototype refused.
// Numbers are written per ECMAScript Number::toString; each one is proven
// (round-trip, shortest, closest/even) before use, otherwise the hash is refused.

import Foundation
import CryptoKit

let SCHEMA = "macbrains.research.independent-recompute.v2"
let REPLICATED = "REPLICATED_SAME_CHIP_BYTE_IDENTICAL"
let NOT_BI = "NOT_BYTE_IDENTICAL"
let EXACT = "EXACT"
let NOT_EXACT = "NOT_EXACT"

struct Fail: Error { let reason: String }

// MARK: - JSON value model (strings kept as UTF-16 code units, as in ECMAScript)

indirect enum JV {
    case null
    case bool(Bool)
    case number(Double)
    case string([UInt16])
    case array([JV])
    case object([([UInt16], JV)])

    subscript(_ key: String) -> JV? {
        guard case .object(let m) = self else { return nil }
        let k = Array(key.utf16)
        for (kk, v) in m where kk == k { return v }
        return nil
    }
    var str: String? { if case .string(let u) = self { return String(decoding: u, as: UTF16.self) }; return nil }
    var num: Double? { if case .number(let d) = self { return d }; return nil }
    var int: Int? {
        guard let d = num, d.isFinite, d == d.rounded(), abs(d) < 9_007_199_254_740_992 else { return nil }
        return Int(d)
    }
    var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
    var arr: [JV]? { if case .array(let a) = self { return a }; return nil }
    var isObject: Bool { if case .object = self { return true }; return false }
    func removing(_ keys: [String]) -> JV {
        guard case .object(let m) = self else { return self }
        let ks = keys.map { Array($0.utf16) }
        return .object(m.filter { !ks.contains($0.0) })
    }
}

func S(_ s: String) -> JV { .string(Array(s.utf16)) }
func N(_ i: Int) -> JV { .number(Double(i)) }
func O(_ pairs: [(String, JV)]) -> JV { .object(pairs.map { (Array($0.0.utf16), $0.1) }) }
func optS(_ s: String?) -> JV { s.map(S) ?? .null }

// MARK: - Strict JSON parser (RFC 8259 / ECMAScript JSON.parse grammar, UTF-8 input)

func decimalToDouble(_ text: String) -> Double {
    // Correctly rounded decimal -> binary64 (overflow -> inf, underflow -> 0), like JSON.parse.
    if let d = Double(text) { return d }
    return text.withCString { strtod($0, nil) }
}

struct JSONParser {
    let b: [UInt8]
    var i = 0
    init(_ d: Data) { b = [UInt8](d) }

    static func parse(_ d: Data) throws -> JV {
        var p = JSONParser(d)
        p.skipWS()
        let v = try p.value(0)
        p.skipWS()
        if p.i != p.b.count { throw Fail(reason: "json_trailing_data") }
        return v
    }
    mutating func skipWS() {
        while i < b.count, b[i] == 0x20 || b[i] == 0x09 || b[i] == 0x0A || b[i] == 0x0D { i += 1 }
    }
    mutating func literal(_ s: String) throws {
        let u = Array(s.utf8)
        guard i + u.count <= b.count, Array(b[i..<(i + u.count)]) == u else { throw Fail(reason: "json_bad_literal") }
        i += u.count
    }
    mutating func value(_ depth: Int) throws -> JV {
        guard depth < 1000 else { throw Fail(reason: "json_too_deep") }
        guard i < b.count else { throw Fail(reason: "json_unexpected_end") }
        switch b[i] {
        case 0x7B: return try object(depth)
        case 0x5B: return try array(depth)
        case 0x22: return .string(try string())
        case 0x74: try literal("true"); return .bool(true)
        case 0x66: try literal("false"); return .bool(false)
        case 0x6E: try literal("null"); return .null
        default: return try number()
        }
    }
    mutating func object(_ depth: Int) throws -> JV {
        i += 1
        var pairs: [([UInt16], JV)] = []
        var index: [[UInt16]: Int] = [:]
        skipWS()
        if i < b.count, b[i] == 0x7D { i += 1; return .object(pairs) }
        while true {
            skipWS()
            guard i < b.count, b[i] == 0x22 else { throw Fail(reason: "json_expected_key") }
            let k = try string()
            skipWS()
            guard i < b.count, b[i] == 0x3A else { throw Fail(reason: "json_expected_colon") }
            i += 1
            skipWS()
            let v = try value(depth + 1)
            // Duplicate keys: last value wins (JSON.parse semantics).
            if let at = index[k] { pairs[at].1 = v } else { index[k] = pairs.count; pairs.append((k, v)) }
            skipWS()
            guard i < b.count else { throw Fail(reason: "json_unexpected_end") }
            if b[i] == 0x2C { i += 1; continue }
            if b[i] == 0x7D { i += 1; return .object(pairs) }
            throw Fail(reason: "json_expected_comma_or_brace")
        }
    }
    mutating func array(_ depth: Int) throws -> JV {
        i += 1
        var items: [JV] = []
        skipWS()
        if i < b.count, b[i] == 0x5D { i += 1; return .array(items) }
        while true {
            skipWS()
            items.append(try value(depth + 1))
            skipWS()
            guard i < b.count else { throw Fail(reason: "json_unexpected_end") }
            if b[i] == 0x2C { i += 1; continue }
            if b[i] == 0x5D { i += 1; return .array(items) }
            throw Fail(reason: "json_expected_comma_or_bracket")
        }
    }
    mutating func string() throws -> [UInt16] {
        i += 1
        var out: [UInt16] = []
        while true {
            guard i < b.count else { throw Fail(reason: "json_unterminated_string") }
            let c = b[i]
            if c == 0x22 { i += 1; return out }
            if c == 0x5C {
                guard i + 1 < b.count else { throw Fail(reason: "json_unterminated_string") }
                let e = b[i + 1]
                i += 2
                switch e {
                case 0x22: out.append(0x22)
                case 0x5C: out.append(0x5C)
                case 0x2F: out.append(0x2F)
                case 0x62: out.append(0x08)
                case 0x66: out.append(0x0C)
                case 0x6E: out.append(0x0A)
                case 0x72: out.append(0x0D)
                case 0x74: out.append(0x09)
                case 0x75:
                    guard i + 4 <= b.count else { throw Fail(reason: "json_bad_unicode_escape") }
                    var v: UInt16 = 0
                    for j in 0..<4 {
                        let h = b[i + j]
                        let d: UInt16
                        switch h {
                        case 0x30...0x39: d = UInt16(h - 0x30)
                        case 0x41...0x46: d = UInt16(h - 0x41 + 10)
                        case 0x61...0x66: d = UInt16(h - 0x61 + 10)
                        default: throw Fail(reason: "json_bad_unicode_escape")
                        }
                        v = (v << 4) | d
                    }
                    i += 4
                    out.append(v)
                default: throw Fail(reason: "json_bad_escape")
                }
                continue
            }
            if c < 0x20 { throw Fail(reason: "json_control_char_in_string") }
            if c < 0x80 { out.append(UInt16(c)); i += 1; continue }
            var cp: UInt32
            let need: Int
            let minCp: UInt32
            if c & 0xE0 == 0xC0 { cp = UInt32(c & 0x1F); need = 1; minCp = 0x80 }
            else if c & 0xF0 == 0xE0 { cp = UInt32(c & 0x0F); need = 2; minCp = 0x800 }
            else if c & 0xF8 == 0xF0 { cp = UInt32(c & 0x07); need = 3; minCp = 0x10000 }
            else { throw Fail(reason: "json_invalid_utf8") }
            guard i + need < b.count else { throw Fail(reason: "json_invalid_utf8") }
            for j in 1...need {
                let cc = b[i + j]
                guard cc & 0xC0 == 0x80 else { throw Fail(reason: "json_invalid_utf8") }
                cp = (cp << 6) | UInt32(cc & 0x3F)
            }
            guard cp >= minCp, cp <= 0x10FFFF, !(0xD800...0xDFFF).contains(cp) else { throw Fail(reason: "json_invalid_utf8") }
            i += need + 1
            if cp >= 0x10000 {
                let v = cp - 0x10000
                out.append(UInt16(0xD800 + (v >> 10)))
                out.append(UInt16(0xDC00 + (v & 0x3FF)))
            } else {
                out.append(UInt16(cp))
            }
        }
    }
    mutating func digits() -> Int {
        let s = i
        while i < b.count, b[i] >= 0x30, b[i] <= 0x39 { i += 1 }
        return i - s
    }
    mutating func number() throws -> JV {
        let start = i
        if i < b.count, b[i] == 0x2D { i += 1 }
        guard i < b.count else { throw Fail(reason: "json_unexpected_end") }
        if b[i] == 0x30 { i += 1 }
        else if b[i] >= 0x31, b[i] <= 0x39 { _ = digits() }
        else { throw Fail(reason: "json_unexpected_char") }
        if i < b.count, b[i] == 0x2E {
            i += 1
            guard digits() > 0 else { throw Fail(reason: "json_bad_number") }
        }
        if i < b.count, b[i] == 0x65 || b[i] == 0x45 {
            i += 1
            if i < b.count, b[i] == 0x2B || b[i] == 0x2D { i += 1 }
            guard digits() > 0 else { throw Fail(reason: "json_bad_number") }
        }
        return .number(decimalToDouble(String(decoding: b[start..<i], as: UTF8.self)))
    }
}

// MARK: - Arbitrary-precision unsigned integer (only what the closeness proof needs)

struct Big {
    var l: [UInt32]
    init(_ v: UInt64) { l = [UInt32(v & 0xFFFF_FFFF), UInt32(v >> 32)]; trim() }
    mutating func trim() { while l.count > 1, l.last == 0 { l.removeLast() } }
    mutating func mul(_ m: UInt32) {
        var carry: UInt64 = 0
        for j in 0..<l.count {
            let p = UInt64(l[j]) * UInt64(m) + carry
            l[j] = UInt32(p & 0xFFFF_FFFF)
            carry = p >> 32
        }
        if carry > 0 { l.append(UInt32(carry)) }
        trim()
    }
    mutating func mulPow2(_ e: Int) { var e = e; while e >= 31 { mul(1 << 31); e -= 31 }; if e > 0 { mul(UInt32(1) << UInt32(e)) } }
    mutating func mulPow10(_ e: Int) { var e = e; while e >= 9 { mul(1_000_000_000); e -= 9 }; while e > 0 { mul(10); e -= 1 } }
    static func cmp(_ a: Big, _ b: Big) -> Int {
        if a.l.count != b.l.count { return a.l.count < b.l.count ? -1 : 1 }
        for j in stride(from: a.l.count - 1, through: 0, by: -1) where a.l[j] != b.l[j] { return a.l[j] < b.l[j] ? -1 : 1 }
        return 0
    }
}

/// Sign of (2*x - D*10^q), computed exactly. x must be finite and positive.
func compareTwiceXTo(_ x: Double, _ d: UInt64, _ q: Int) -> Int {
    let bits = x.bitPattern
    let expBits = Int((bits >> 52) & 0x7FF)
    let frac = bits & ((UInt64(1) << 52) - 1)
    let mant: UInt64
    let e2: Int
    if expBits == 0 { mant = frac; e2 = -1074 } else { mant = frac | (UInt64(1) << 52); e2 = expBits - 1075 }
    var lhs = Big(mant); lhs.mul(2)
    var rhs = Big(d)
    if e2 >= 0 { lhs.mulPow2(e2) } else { rhs.mulPow2(-e2) }
    if q >= 0 { rhs.mulPow10(q) } else { lhs.mulPow10(-q) }
    return Big.cmp(lhs, rhs)
}

// MARK: - ECMAScript Number::toString with a per-value proof

func esNumber(_ x: Double) throws -> String {
    guard x.isFinite else { throw Fail(reason: "nonfinite_json") }
    if x == 0 { return "0" } // covers -0 (canonicalJSON maps -0 to 0; JSON.stringify(-0) is "0")
    let neg = x < 0
    let ax = Swift.abs(x)
    // Candidate digits: Swift's description is the shortest round-trip decimal; it is
    // re-derived into (digits, n) and then proven below rather than trusted.
    var s = ax.description
    var exp10 = 0
    if let ei = s.firstIndex(where: { $0 == "e" || $0 == "E" }) {
        guard let e = Int(s[s.index(after: ei)...]) else { throw Fail(reason: "number_format_unverified") }
        exp10 = e
        s = String(s[..<ei])
    }
    var digits: [UInt8] = []
    var point = 0
    var seenPoint = false
    for ch in s.utf8 {
        if ch == 0x2E { seenPoint = true; continue }
        guard ch >= 0x30, ch <= 0x39 else { throw Fail(reason: "number_format_unverified") }
        digits.append(ch)
        if !seenPoint { point += 1 }
    }
    point += exp10
    while let f = digits.first, f == 0x30 { digits.removeFirst(); point -= 1 }
    while let l = digits.last, l == 0x30 { digits.removeLast() }
    let k = digits.count
    let n = point
    guard k >= 1, k <= 17 else { throw Fail(reason: "number_format_unverified") }
    let ds = String(decoding: digits, as: UTF8.self)
    var out: String
    if k <= n && n <= 21 {
        out = ds + String(repeating: "0", count: n - k)
    } else if 0 < n && n <= 21 {
        out = String(ds.prefix(n)) + "." + String(ds.dropFirst(n))
    } else if -6 < n && n <= 0 {
        out = "0." + String(repeating: "0", count: -n) + ds
    } else {
        let e = n - 1
        let es = e >= 0 ? "+\(e)" : "\(e)"
        out = k == 1 ? ds + "e" + es : String(ds.prefix(1)) + "." + String(ds.dropFirst(1)) + "e" + es
    }
    // Proof 1: round trip.
    guard decimalToDouble(out) == ax else { throw Fail(reason: "number_format_unverified") }
    guard let m = UInt64(ds) else { throw Fail(reason: "number_format_unverified") }
    let q = n - k
    // Proof 2: no shorter decimal maps to x (floor/ceil of m/10 bracket every shorter candidate).
    if k > 1 {
        let lo = m / 10
        for c in [lo, lo + 1] where c > 0 {
            if decimalToDouble("\(c)e\(q + 1)") == ax { throw Fail(reason: "number_format_unverified") }
        }
    }
    // Proof 3: among same-length candidates, m is the closest to x (ties: even).
    for nb in [m - 1, m + 1] where nb > 0 {
        if decimalToDouble("\(nb)e\(q)") != ax { continue }
        let c = compareTwiceXTo(ax, m + nb, q)
        let ok: Bool
        if nb > m { ok = c < 0 || (c == 0 && m % 2 == 0) } else { ok = c > 0 || (c == 0 && m % 2 == 0) }
        if !ok { throw Fail(reason: "number_format_unverified") }
    }
    if neg { out = "-" + out }
    return out
}

// MARK: - Canonical JSON serializer

let unsafeKeys: Set<[UInt16]> = Set(["__proto__", "constructor", "prototype"].map { Array($0.utf16) })
let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

func appendUTF8(_ cp: UInt32, _ o: inout [UInt8]) {
    if cp < 0x80 { o.append(UInt8(cp)) }
    else if cp < 0x800 { o.append(UInt8(0xC0 | (cp >> 6))); o.append(UInt8(0x80 | (cp & 0x3F))) }
    else if cp < 0x10000 {
        o.append(UInt8(0xE0 | (cp >> 12))); o.append(UInt8(0x80 | ((cp >> 6) & 0x3F))); o.append(UInt8(0x80 | (cp & 0x3F)))
    } else {
        o.append(UInt8(0xF0 | (cp >> 18))); o.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
        o.append(UInt8(0x80 | ((cp >> 6) & 0x3F))); o.append(UInt8(0x80 | (cp & 0x3F)))
    }
}

func appendU4(_ u: UInt16, _ o: inout [UInt8]) {
    o.append(0x5C); o.append(0x75)
    for shift in stride(from: 12, through: 0, by: -4) { o.append(hexDigits[Int((u >> UInt16(shift)) & 0xF)]) }
}

func emitString(_ u: [UInt16], _ o: inout [UInt8]) {
    o.append(0x22)
    var j = 0
    while j < u.count {
        let c = u[j]
        switch c {
        case 0x22: o.append(0x5C); o.append(0x22)
        case 0x5C: o.append(0x5C); o.append(0x5C)
        case 0x08: o.append(0x5C); o.append(0x62)
        case 0x0C: o.append(0x5C); o.append(0x66)
        case 0x0A: o.append(0x5C); o.append(0x6E)
        case 0x0D: o.append(0x5C); o.append(0x72)
        case 0x09: o.append(0x5C); o.append(0x74)
        case 0x00..<0x20: appendU4(c, &o)
        case 0xD800...0xDBFF:
            if j + 1 < u.count, (0xDC00...0xDFFF).contains(u[j + 1]) {
                let cp = 0x10000 + ((UInt32(c) - 0xD800) << 10) + (UInt32(u[j + 1]) - 0xDC00)
                appendUTF8(cp, &o)
                j += 2
                continue
            }
            appendU4(c, &o) // lone high surrogate: well-formed JSON.stringify escapes it
        case 0xDC00...0xDFFF: appendU4(c, &o) // lone low surrogate
        default: appendUTF8(UInt32(c), &o)
        }
        j += 1
    }
    o.append(0x22)
}

/// ECMAScript "array index": canonical decimal integer in 0...2^32-2. OrdinaryOwnPropertyKeys
/// enumerates such keys first, ascending numerically, so JSON.stringify of the Dell's
/// key-sorted object emits them before every other key.
func arrayIndex(_ k: [UInt16]) -> UInt64? {
    guard !k.isEmpty, k.count <= 10, k.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
    if k.count > 1 && k[0] == 0x30 { return nil }
    let v = k.reduce(UInt64(0)) { $0 * 10 + UInt64($1 - 0x30) }
    return v <= 4_294_967_294 ? v : nil
}

func emit(_ v: JV, _ o: inout [UInt8]) throws {
    switch v {
    case .null: o += Array("null".utf8)
    case .bool(let b): o += Array((b ? "true" : "false").utf8)
    case .number(let d): o += Array(try esNumber(d).utf8)
    case .string(let u): emitString(u, &o)
    case .array(let a):
        o.append(0x5B)
        for (j, x) in a.enumerated() { if j > 0 { o.append(0x2C) }; try emit(x, &o) }
        o.append(0x5D)
    case .object(let m):
        for (k, _) in m where unsafeKeys.contains(k) { throw Fail(reason: "unsafe_object_key") }
        let sorted = m.sorted { a, b in
            switch (arrayIndex(a.0), arrayIndex(b.0)) {
            case let (x?, y?): return x < y
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return a.0.lexicographicallyPrecedes(b.0)
            }
        }
        o.append(0x7B)
        for (j, (k, x)) in sorted.enumerated() {
            if j > 0 { o.append(0x2C) }
            emitString(k, &o)
            o.append(0x3A)
            try emit(x, &o)
        }
        o.append(0x7D)
    }
}

func canonicalBytes(_ v: JV) throws -> [UInt8] { var o: [UInt8] = []; try emit(v, &o); return o }

// MARK: - Hashing and file helpers

func hex(_ d: some Sequence<UInt8>) -> String { d.map { String(format: "%02x", $0) }.joined() }
func sha256Hex(_ bytes: [UInt8]) -> String { hex(SHA256.hash(data: bytes)) }
func sha256Hex(_ data: Data) -> String { hex(SHA256.hash(data: data)) }

func sha256File(_ path: String) -> String? {
    guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? fh.close() }
    var h = SHA256()
    while true {
        let chunk: Data?
        do { chunk = try fh.read(upToCount: 1 << 20) } catch { return nil }
        guard let chunk, !chunk.isEmpty else { break } // nil or empty = end of file
        h.update(data: chunk)
    }
    return hex(h.finalize())
}

func lstatKind(_ path: String) -> mode_t? {
    var st = stat()
    guard lstat(path, &st) == 0 else { return nil }
    return st.st_mode & S_IFMT
}
func isRegularFile(_ p: String) -> Bool { lstatKind(p) == S_IFREG }
func isDirectory(_ p: String) -> Bool { lstatKind(p) == S_IFDIR }

func readFile(_ path: String) -> Data? {
    guard isRegularFile(path) || lstatKind(path) == S_IFLNK else { return nil }
    return FileManager.default.contents(atPath: path)
}

func runTool(_ exe: String, _ args: [String], cwd: String? = nil) -> (Int32, Data) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
    var env: [String: String] = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0",
                                 "GIT_TERMINAL_PROMPT": "0", "GIT_PAGER": "cat"]
    if let home = ProcessInfo.processInfo.environment["HOME"] { env["HOME"] = home }
    p.environment = env
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, Data()) }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, data)
}

func trimmedString(_ d: Data) -> String {
    String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
    return String(cString: buf)
}

func parseISO(_ s: String) -> Date? {
    let f1 = ISO8601DateFormatter()
    f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f1.date(from: s) { return d }
    let f2 = ISO8601DateFormatter()
    f2.formatOptions = [.withInternetDateTime]
    return f2.date(from: s)
}

func isHex(_ s: String?, _ len: Int) -> Bool {
    guard let s, s.utf8.count == len else { return false }
    return s.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
}

func safeRelPath(_ p: String) -> Bool {
    if p.isEmpty || p.hasPrefix("/") || p.contains("\0") { return false }
    return p.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
}

func runDirName(_ index: Int) -> String { String(format: "run-%03d", index) }

// MARK: - CLI

let usageText = """
usage: independent-recompute --receipt <cleanroom-receipt.json> --set-dir <dir> --profile <profile.json> --out <path>
       independent-recompute --canonical <file.json>     (test aid: print canonical JSON of a file)
"""

func die(_ code: Int32, _ msg: String) -> Never {
    FileHandle.standardError.write(Data(("independent-recompute: " + msg + "\n").utf8))
    exit(code)
}

func canonicalMode(_ path: String) -> Never {
    guard let d = readFile(path) else { die(2, "input_unreadable") }
    let v: JV
    do { v = try JSONParser.parse(d) } catch let f as Fail { die(2, f.reason) } catch { die(2, "json_parse_error") }
    do {
        let bytes = try canonicalBytes(v)
        FileHandle.standardOutput.write(Data(bytes))
        exit(0)
    } catch let f as Fail { die(3, f.reason) } catch { die(3, "canonical_failed") }
}

var argv = Array(CommandLine.arguments.dropFirst())
if argv.count == 2 && argv[0] == "--canonical" { canonicalMode(argv[1]) }

var opts: [String: String] = [:]
let known: Set<String> = ["--receipt", "--set-dir", "--profile", "--out"]
var ai = 0
while ai < argv.count {
    let a = argv[ai]
    guard known.contains(a) else { die(2, "usage: unknown argument\n" + usageText) }
    guard opts[a] == nil else { die(2, "usage: duplicate argument \(a)\n" + usageText) }
    guard ai + 1 < argv.count, !argv[ai + 1].isEmpty else { die(2, "usage: missing value for \(a)\n" + usageText) }
    opts[a] = argv[ai + 1]
    ai += 2
}
guard let receiptPath = opts["--receipt"], var setDir = opts["--set-dir"],
      let profilePath = opts["--profile"], let outPath = opts["--out"] else { die(2, "usage: missing argument\n" + usageText) }
for p in [receiptPath, setDir, profilePath, outPath] where !p.hasPrefix("/") { die(2, "usage: paths must be absolute") }
while setDir.count > 1 && setDir.hasSuffix("/") { setDir.removeLast() }

// Required inputs.
guard let receiptData = readFile(receiptPath) else { die(2, "receipt_unreadable") }
let receipt: JV
do { receipt = try JSONParser.parse(receiptData) } catch { die(2, "receipt_not_json") }
guard receipt.isObject else { die(2, "receipt_not_json_object") }
guard isDirectory(setDir) else { die(2, "set_dir_not_a_directory") }
guard let profileFileData = readFile(profilePath) else { die(2, "profile_unreadable") }
if lstatKind(outPath) != nil { die(2, "out_exists_refusing_to_overwrite") }
let outParent = (outPath as NSString).deletingLastPathComponent
guard isDirectory(outParent) else { die(2, "out_parent_not_a_directory") }
if outPath.hasPrefix(setDir + "/") { die(2, "out_inside_set_dir") }

var reasons: [String] = []

// Host.
let osBuild = trimmedString(runTool("/usr/bin/sw_vers", ["-buildVersion"]).1)
let hwModel = sysctlString("hw.model") ?? ""
if osBuild.isEmpty { reasons.append("host_os_build_unavailable") }
if let ro = receipt["device"]?["osBuild"]?.str, ro != osBuild { reasons.append("host_os_build_differs_from_receipt_device") }

// Receipt self-hash and (extra) receiptSha256.
var receiptSelfHash: String? = nil
var receiptSha256Recomputed: String? = nil
do { receiptSelfHash = sha256Hex(try canonicalBytes(receipt.removing(["receiptSelfHash"]))) }
catch let f as Fail { reasons.append("receipt_self_hash_not_computable:" + f.reason) }
do { receiptSha256Recomputed = sha256Hex(try canonicalBytes(receipt.removing(["receiptSelfHash", "receiptSha256"]))) }
catch let f as Fail { reasons.append("receipt_sha256_not_computable:" + f.reason) }

// Frozen profile from git at the receipt's freeze.profileCommit.
let freeze = receipt["freeze"]
let profileCommit = freeze?["profileCommit"]?.str
let profileDir = (profilePath as NSString).deletingLastPathComponent
let profileBase = (profilePath as NSString).lastPathComponent
var repoRoot: String? = nil
var relPath: String? = nil
do {
    let (c1, top) = runTool("/usr/bin/git", ["-C", profileDir, "rev-parse", "--show-toplevel"])
    let (c2, pre) = runTool("/usr/bin/git", ["-C", profileDir, "rev-parse", "--show-prefix"])
    if c1 == 0 && c2 == 0 {
        repoRoot = trimmedString(top)
        relPath = String(decoding: pre, as: UTF8.self).trimmingCharacters(in: .newlines) + profileBase
    } else { reasons.append("profile_not_in_git_repo") }
}
var frozenProfile: JV? = nil
var profileHash: String? = nil
var profileBound = true
if let rp = repoRoot, let rel = relPath, isHex(profileCommit, 40) {
    let (code, blob) = runTool("/usr/bin/git", ["-C", rp, "show", "\(profileCommit!):\(rel)"])
    if code == 0 {
        do {
            let v = try JSONParser.parse(blob)
            frozenProfile = v
            profileHash = sha256Hex(try canonicalBytes(v))
        } catch let f as Fail { reasons.append("frozen_profile_not_hashable:" + f.reason) }
        catch { reasons.append("frozen_profile_not_hashable") }
    } else { reasons.append("frozen_profile_not_in_git_at_receipt_profile_commit") }
} else if !isHex(profileCommit, 40) { reasons.append("receipt_freeze_profile_commit_invalid") }
if profileHash == nil { profileBound = false }
if let pub = freeze?["committedProfileBlobSha256"]?.str, pub != profileHash {
    profileBound = false; reasons.append("receipt_committed_profile_blob_sha_differs")
}

// Freeze manifest: integrity and binding to the receipt and the profile.
let fmPath = setDir + "/freeze-manifest.json"
var fmSha: String? = nil
if let fmData = readFile(fmPath), let fm = try? JSONParser.parse(fmData), fm.isObject {
    fmSha = sha256Hex(fmData)
    let fmSelf = try? canonicalBytes(fm.removing(["freezeManifestSha256"]))
    let fmSelfHex = fmSelf.map { sha256Hex($0) }
    if fmSelfHex == nil || fmSelfHex != fm["freezeManifestSha256"]?.str {
        profileBound = false; reasons.append("freeze_manifest_self_hash_mismatch")
    }
    if fm["freezeManifestSha256"]?.str != freeze?["freezeManifestSha256"]?.str {
        profileBound = false; reasons.append("freeze_manifest_sha_differs_from_receipt")
    }
    if fm["profileGit"]?["commit"]?.str != profileCommit {
        profileBound = false; reasons.append("freeze_manifest_commit_differs_from_receipt")
    }
    if fm["profileHash"]?.str != receipt["profileHash"]?.str {
        profileBound = false; reasons.append("freeze_manifest_profile_hash_differs_from_receipt")
    }
    if fm["profilePath"]?.str != profilePath {
        profileBound = false; reasons.append("freeze_manifest_profile_path_differs_from_profile_arg")
    }
} else {
    profileBound = false; reasons.append("freeze_manifest_unreadable")
}

// Baseline index named by the frozen profile (fallback: the receipt's comparison.baselineIndex).
let receiptBaselinePath = receipt["comparison"]?["baselineIndex"]?.str
let profileBaselinePath = frozenProfile?["baseline"]?["indexJson"]?.str
let publishedBaselineSha = frozenProfile?["baseline"]?["indexJsonSha256"]?.str
var baselineBound = true
if frozenProfile == nil { baselineBound = false; reasons.append("baseline_published_sha_unavailable_without_frozen_profile") }
if profileBaselinePath != nil && receiptBaselinePath != profileBaselinePath {
    baselineBound = false; reasons.append("receipt_baseline_index_differs_from_frozen_profile")
}
guard let baselinePath = profileBaselinePath ?? receiptBaselinePath, baselinePath.hasPrefix("/") else {
    die(2, "baseline_index_path_unavailable")
}
guard let baselineData = readFile(baselinePath) else { die(2, "baseline_index_unreadable") }
let baselineSha = sha256Hex(baselineData)
guard let baselineIndex = try? JSONParser.parse(baselineData), let bfiles = baselineIndex["files"]?.arr, !bfiles.isEmpty else {
    die(2, "baseline_index_invalid")
}
var baseline: [(String, String)] = []
for f in bfiles {
    guard let p = f["path"]?.str, safeRelPath(p), let h = f["sha256"]?.str, isHex(h, 64) else { die(2, "baseline_index_invalid_entry") }
    guard !baseline.contains(where: { $0.0 == p }) else { die(2, "baseline_index_duplicate_path") }
    baseline.append((p, h))
}
let baselinePaths = Set(baseline.map { $0.0 })

// Run accounting: run dirs on disk, counted = receipt run started at/after the freeze.
let fm = FileManager.default
var diskRuns: Set<Int> = []
for name in (try? fm.contentsOfDirectory(atPath: setDir)) ?? [] where name.hasPrefix("run-") {
    let tail = name.dropFirst(4)
    guard tail.count >= 3, tail.allSatisfy({ $0.isASCII && $0.isNumber }), let idx = Int(tail), runDirName(idx) == name else {
        reasons.append("unrecognized_run_entry:" + name); continue
    }
    if isDirectory(setDir + "/" + name) { diskRuns.insert(idx) } else { reasons.append("run_entry_not_a_directory:" + name) }
}
let freezeTime = freeze?["freezeTime"]?.str.flatMap(parseISO)
if freezeTime == nil { reasons.append("receipt_freeze_time_unparseable") }
var countedDisagree = false
var seenIdx: Set<Int> = []
var countedSet: Set<Int> = []
var hashSet: Set<Int> = []
let receiptRuns = receipt["runs"]?.arr
if receiptRuns == nil { reasons.append("receipt_runs_missing"); countedDisagree = true }
for r in receiptRuns ?? [] {
    guard let idx = r["index"]?.int, idx >= 1 else { reasons.append("receipt_run_bad_index"); countedDisagree = true; continue }
    if !seenIdx.insert(idx).inserted { reasons.append("receipt_run_duplicate_index:\(idx)"); countedDisagree = true; continue }
    let started = r["runStartedAt"]?.str.flatMap(parseISO)
    let afterFreeze = (started != nil && freezeTime != nil) ? started! >= freezeTime! : false
    let dirExists = diskRuns.contains(idx)
    let recounted = afterFreeze && dirExists
    let published = r["counted"]?.boolValue == true
    if recounted != published {
        countedDisagree = true
        reasons.append("run_\(idx)_counted_flag_disagrees:" + (dirExists ? "" : "dir_missing,") + (afterFreeze ? "after_freeze" : "not_after_freeze"))
    }
    if recounted { countedSet.insert(idx) }
    if recounted || published { hashSet.insert(idx) }
}
for idx in diskRuns where !seenIdx.contains(idx) { reasons.append("run_dir_not_in_receipt:\(idx)") }
let totalRuns = diskRuns.count
let countedRuns = countedSet.count

// Re-hash every counted run's output files against the frozen baseline index.
var runEntries: [JV] = []
var allIdentical = !hashSet.isEmpty
var identicalTotal = 0, differingTotal = 0, missingTotal = 0, extraTotal = 0
for idx in hashSet.sorted() {
    let runDir = setDir + "/" + runDirName(idx)
    let dumpDir = runDir + "/dump"
    var identical = 0, differing = 0, missing = 0, extra = 0
    for (p, want) in baseline {
        let fp = dumpDir + "/" + p
        guard isRegularFile(fp), let got = sha256File(fp) else { missing += 1; continue }
        if got == want { identical += 1 } else { differing += 1 }
    }
    if isDirectory(dumpDir), let en = fm.enumerator(atPath: dumpDir) {
        while let rel = en.nextObject() as? String {
            if isRegularFile(dumpDir + "/" + rel) && !baselinePaths.contains(rel) { extra += 1 }
        }
    }
    let byteIdentical = differing == 0 && missing == 0 && extra == 0
    if !byteIdentical { allIdentical = false }
    identicalTotal += identical; differingTotal += differing; missingTotal += missing; extraTotal += extra
    runEntries.append(O([("index", N(idx)), ("runDir", S(runDir)), ("files", N(baseline.count)),
                         ("identical", N(identical)), ("differing", N(differing)), ("missing", N(missing)),
                         ("extra", N(extra)), ("byteIdentical", .bool(byteIdentical))]))
}
let verdict = allIdentical ? REPLICATED : NOT_BI

// Compare to what the receipt publishes.
func pubInt(_ v: JV?) -> Int? { v?.int }
func mark(_ ok: Bool) -> JV { S(ok ? EXACT : NOT_EXACT) }
let ra = receipt["runAccounting"]
let mVerdict = receipt["verdict"]?.str == verdict
let mCounted = pubInt(ra?["countedRuns"]) == countedRuns && !countedDisagree
let mTotal = pubInt(ra?["totalRuns"]) == totalRuns
let mProfile = profileHash != nil && receipt["profileHash"]?.str == profileHash && profileBound
let mSelf = receiptSelfHash != nil && receipt["receiptSelfHash"]?.str == receiptSelfHash
let mBaseline = baselineBound && publishedBaselineSha == baselineSha
let mIdentical = pubInt(receipt["comparison"]?["identical"]) == identicalTotal
if !mVerdict { reasons.append("verdict_differs_from_published") }
if !mCounted { reasons.append("counted_runs_differs_from_published") }
if !mTotal { reasons.append("total_runs_differs_from_published") }
if !mProfile { reasons.append("profile_hash_not_exact") }
if !mSelf { reasons.append("receipt_self_hash_differs_from_published") }
if !mBaseline { reasons.append("baseline_index_sha_not_exact") }
if !mIdentical { reasons.append("identical_file_count_differs_from_published") }
let allExact = mVerdict && mCounted && mTotal && mProfile && mSelf && mBaseline && mIdentical

let publishedReceiptSha = receipt["receiptSha256"]?.str
let receiptShaCheck: JV = O([
    ("definition", S("sha256 of canonical JSON of the receipt without receiptSelfHash and receiptSha256")),
    ("published", optS(publishedReceiptSha)),
    ("recomputed", optS(receiptSha256Recomputed)),
    ("match", publishedReceiptSha == nil ? S("NOT_PUBLISHED") : mark(receiptSha256Recomputed != nil && publishedReceiptSha == receiptSha256Recomputed)),
])

let output: JV = O([
    ("schema", S(SCHEMA)),
    ("method", S("Second, independently written implementation (Swift, from the data formats only): re-hashes every counted run's output files against the frozen baseline index, recomputes run accounting, profile hash and receipt self-hash.")),
    ("host", O([("osBuild", S(osBuild)), ("hwModel", S(hwModel))])),
    ("osBuild", S(osBuild)),
    ("profileHash", optS(profileHash)),
    ("cleanroomReceiptSelfHash", optS(receiptSelfHash)),
    ("baselineIndexSha256", S(baselineSha)),
    ("runs", .array(runEntries)),
    ("recomputed", O([("verdict", S(verdict)), ("countedRuns", N(countedRuns)), ("totalRuns", N(totalRuns)),
                      ("identicalFileCount", N(identicalTotal)), ("differingFileCount", N(differingTotal)),
                      ("missingFileCount", N(missingTotal)), ("extraFileCount", N(extraTotal))])),
    ("matchesPublished", O([("verdict", mark(mVerdict)), ("countedRuns", mark(mCounted)), ("totalRuns", mark(mTotal)),
                            ("profileHash", mark(mProfile)), ("receiptSelfHash", mark(mSelf)),
                            ("baselineIndexSha256", mark(mBaseline)), ("identicalFileCount", mark(mIdentical))])),
    ("status", S(allExact ? EXACT : NOT_EXACT)),
    ("scope", O([("label", S("implementation-independent recomputation on the run host; NOT cross-device replication")),
                 ("doesNotCover", S("metric values; model execution; ANE execution (INFERRED)"))])),
    ("receiptSha256Check", receiptShaCheck),
    ("inputs", O([
        ("receipt", O([("path", S(receiptPath)), ("sha256", S(sha256Hex(receiptData)))])),
        ("profile", O([("path", S(profilePath)), ("fileSha256", S(sha256Hex(profileFileData))),
                       ("repoRoot", optS(repoRoot)), ("relPath", optS(relPath)), ("commit", optS(profileCommit))])),
        ("setDir", S(setDir)),
        ("freezeManifest", O([("path", S(fmPath)), ("sha256", optS(fmSha))])),
        ("baselineIndex", O([("path", S(baselinePath))])),
    ])),
    ("reasons", .array(reasons.map(S))),
])

let outBytes: [UInt8]
do { outBytes = try canonicalBytes(output) + [0x0A] } catch { die(2, "output_not_serializable") }
let tmpPath = outPath + ".tmp-\(getpid())"
guard fm.createFile(atPath: tmpPath, contents: Data(outBytes), attributes: [.posixPermissions: 0o444]) else {
    die(2, "out_write_failed")
}
guard rename(tmpPath, outPath) == 0 else { unlink(tmpPath); die(2, "out_rename_failed") }
exit(0)
