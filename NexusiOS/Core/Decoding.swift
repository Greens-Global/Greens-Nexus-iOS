import Foundation

// Lenient decoding for the Nexus API. Server replies fill most fields with
// defaults, send `null` for blanks (`_nz`), and grow new keys over time, so
// a model's `init(from:)` reads each key with a fallback instead of failing
// the whole list over one missing or odd value.

extension KeyedDecodingContainer {
    /// The value at `key`, or `fallback` when it's missing, null, or the wrong type.
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }

    /// A string that may arrive as a string, number, or bool.
    func text(_ key: Key, _ fallback: String = "") -> String {
        if let s: String = ((try? decodeIfPresent(String.self, forKey: key)) ?? nil) { return s }
        if let n: Double = ((try? decodeIfPresent(Double.self, forKey: key)) ?? nil) {
            return n == n.rounded() ? String(Int(n)) : String(n)
        }
        if let b: Bool = ((try? decodeIfPresent(Bool.self, forKey: key)) ?? nil) { return b ? "true" : "false" }
        return fallback
    }

    /// A number that may arrive as a number, numeric string, or null.
    func number(_ key: Key, _ fallback: Double = 0) -> Double {
        if let n: Double = ((try? decodeIfPresent(Double.self, forKey: key)) ?? nil) { return n }
        if let s: String = ((try? decodeIfPresent(String.self, forKey: key)) ?? nil), let n = Double(s) { return n }
        return fallback
    }

    func integer(_ key: Key, _ fallback: Int = 0) -> Int {
        Int(number(key, Double(fallback)))
    }

    /// A date-only string trimmed to `YYYY-MM-DD`.
    func day(_ key: Key) -> String {
        String(text(key).prefix(10))
    }
}

/// A raw-value enum that falls back to a default for unknown server values,
/// so a new status added on the web doesn't break decoding here.
protocol LenientEnum: RawRepresentable, Decodable where RawValue == String {
    static var fallback: Self { get }
}

extension LenientEnum {
    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = Self(rawValue: raw) ?? Self.fallback
    }

    init(lenient raw: String?) {
        self = Self(rawValue: raw ?? "") ?? Self.fallback
    }
}

/// Dates and times as the Nexus backend sends them.
enum NexusTime {
    private static let utcNaive: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    private static let utcNaiveFraction: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSS"
        return f
    }()

    /// Parses server timestamps: ISO 8601 with a zone, or the time clock's
    /// naive `YYYY-MM-DDTHH:MM:SS` which is UTC without a `Z`.
    static func timestamp(_ raw: String) -> Date? {
        guard !raw.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: raw) { return d }
        let trimmed = raw.replacingOccurrences(of: " ", with: "T")
        return utcNaive.date(from: String(trimmed.prefix(19))) ?? utcNaiveFraction.date(from: trimmed)
    }

    /// Naive UTC `YYYY-MM-DDTHH:MM:SS`, what punch routes expect.
    static func naiveUTC(_ date: Date) -> String { utcNaive.string(from: date) }

    /// The JavaScript `getTimezoneOffset()` convention the server expects:
    /// UTC minus local, in minutes (New York in winter is +300).
    static var tzOffsetMinutes: Int { -TimeZone.current.secondsFromGMT() / 60 }

    /// `"HH:MM"` → "8:30a" / "5:30p", the web's compact clock format.
    static func clock(_ hhmm: String) -> String {
        let parts = hhmm.split(separator: ":")
        guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return hhmm }
        let hour12 = h % 12 == 0 ? 12 : h % 12
        let suffix = h < 12 ? "a" : "p"
        return m == 0 ? "\(hour12)\(suffix)" : "\(hour12):\(String(format: "%02d", m))\(suffix)"
    }

    /// "8:30a - 5:30p", with "+1" when the shift ends the next day.
    static func range(_ start: String, _ end: String) -> String {
        let overnight = !start.isEmpty && !end.isEmpty && end < start
        return "\(clock(start)) - \(clock(end))\(overnight ? " +1" : "")"
    }

    /// Minutes → "7h 45m" / "45m" / "0m".
    static func duration(minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// Minutes → "15.5 Hrs", the schedule's hours figure.
    static func hours(minutes: Int) -> String {
        let hrs = Double(minutes) / 60
        let text = hrs == hrs.rounded() ? String(Int(hrs)) : String(format: "%.1f", hrs)
        return "\(text) Hrs"
    }
}
