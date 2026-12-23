import Foundation

/// Works out copied sums, percentages, unit and currency conversions, tips and bill splits, and times in other
/// zones (M6, row 8.8). Our own small parser; nothing here goes online (currency rates are passed in).
public enum Solver {
    public struct Solution: Equatable, Sendable {
        public enum Kind: String, Sendable { case math, percent, unit, tip, time, currency }
        public var kind: Kind
        /// The answer as shown, e.g. "92" or "3.11 mi".
        public var answer: String
        /// Extra lines (e.g. the tip and the share per person).
        public var details: [String] = []
        /// False for unclear text like "100/4" (a date? a fraction?): shown with a Solve button instead of at once.
        public var confident: Bool = true
    }

    /// Exchange rates against one base currency (e.g. ECB rates against EUR), when the user turned them on.
    public struct Rates: Codable, Equatable, Sendable {
        public var base: String
        public var rates: [String: Double]
        public var date: String
        public init(base: String, rates: [String: Double], date: String) { self.base = base; self.rates = rates; self.date = date }
        func rate(_ code: String) -> Double? { code == base ? 1 : rates[code] }
    }

    public static func solve(_ raw: String, rates: Rates? = nil, now: Date = Date(), timeZone: TimeZone = .current) -> Solution? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 200, !text.contains("\n") else { return nil }
        while text.hasSuffix("=") || text.hasSuffix("?") { text = String(text.dropLast()).trimmingCharacters(in: .whitespaces) }
        if text.lowercased().hasPrefix("what is ") { text = String(text.dropFirst(8)) }
        return tip(text) ?? percentOf(text) ?? currency(text, rates) ?? unit(text) ?? time(text, now: now, here: timeZone) ?? math(text)
    }

    // MARK: Formatting

    static func format(_ v: Double, decimals: Int = 6) -> String {
        if v.isNaN || v.isInfinite { return "—" }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US_POSIX")
        f.usesGroupingSeparator = abs(v) >= 10_000
        f.groupingSeparator = ","
        f.maximumFractionDigits = decimals
        f.minimumFractionDigits = 0
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    static func money(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US_POSIX")
        f.usesGroupingSeparator = abs(v) >= 10_000
        f.groupingSeparator = ","
        f.minimumFractionDigits = 2; f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    static func number(_ s: String) -> Double? {
        let t = s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "").trimmingCharacters(in: .whitespaces)
        return Double(t)
    }

    static func match(_ text: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "" }
    }

    static let num = #"(\$?\d[\d,]*(?:\.\d+)?|\.\d+)"#

    // MARK: Tips and splits

    /// "tip 18% on 64.20", "18% tip on $64.20 split 3", "64.20 split 4 ways", "64.20 + 20% tip split between 3".
    static func tip(_ t: String) -> Solution? {
        var bill: Double?, pct: Double = 0, people = 1
        if let m = match(t, #"^(?:tip\s+(\d+(?:\.\d+)?)\s?%|(\d+(?:\.\d+)?)\s?%\s*tip)\s+(?:on|of|for)\s+"# + num + #"(?:\s+split\s+(?:by\s+|between\s+|in\s+|among\s+)?(\d+)(?:\s+ways|\s+people)?)?$"#) {
            pct = Double(m[1].isEmpty ? m[2] : m[1]) ?? 0; bill = number(m[3]); people = Int(m[4]) ?? 1
        } else if let m = match(t, "^" + num + #"\s*(?:\+|with|plus)\s*(\d+(?:\.\d+)?)\s?%\s*tip(?:\s+split\s+(?:by\s+|between\s+|in\s+|among\s+)?(\d+)(?:\s+ways|\s+people)?)?$"#) {
            bill = number(m[1]); pct = Double(m[2]) ?? 0; people = Int(m[3]) ?? 1
        } else if let m = match(t, "^" + num + #"\s+split\s+(?:by\s+|between\s+|in\s+|among\s+)?(\d+)(?:\s+ways|\s+people)?$"#) {
            bill = number(m[1]); people = Int(m[2]) ?? 1
        }
        guard let bill, people >= 1, people <= 1000 else { return nil }
        let tipAmount = bill * pct / 100
        let total = bill + tipAmount
        var details: [String] = []
        if pct > 0 { details.append("Tip \(format(pct))%: \(money(tipAmount))"); details.append("Total: \(money(total))") }
        if people > 1 { details.append("Each of \(people): \(money(total / Double(people)))") }
        let answer = people > 1 ? money(total / Double(people)) + " each" : money(total)
        return Solution(kind: .tip, answer: answer, details: details)
    }

    // MARK: Percentages

    /// "15% of 80", "what is 15% of 80", "20 is what % of 80", "80 + 15%" is handled by `math`.
    static func percentOf(_ t: String) -> Solution? {
        if let m = match(t, #"^(\d+(?:\.\d+)?)\s?%\s+of\s+"# + num + "$"), let p = Double(m[1]), let v = number(m[2]) {
            return Solution(kind: .percent, answer: format(v * p / 100))
        }
        if let m = match(t, "^" + num + #"\s+(?:is\s+)?(?:what\s+)?(?:%|percent)\s+of\s+"# + num + "$"), let a = number(m[1]), let b = number(m[2]), b != 0 {
            return Solution(kind: .percent, answer: format(a / b * 100, decimals: 2) + "%")
        }
        return nil
    }

    // MARK: Units

    static let units: [String: Dimension] = {
        var u: [String: Dimension] = [:]
        func add(_ unit: Dimension, _ names: String...) { for n in names { u[n] = unit } }
        add(UnitLength.millimeters, "mm", "millimeter", "millimeters", "millimetre", "millimetres")
        add(UnitLength.centimeters, "cm", "centimeter", "centimeters", "centimetre", "centimetres")
        add(UnitLength.meters, "m", "meter", "meters", "metre", "metres")
        add(UnitLength.kilometers, "km", "kilometer", "kilometers", "kilometre", "kilometres")
        add(UnitLength.inches, "in", "inch", "inches", "\"")
        add(UnitLength.feet, "ft", "foot", "feet", "'")
        add(UnitLength.yards, "yd", "yard", "yards")
        add(UnitLength.miles, "mi", "mile", "miles")
        add(UnitLength.nauticalMiles, "nmi", "nautical mile", "nautical miles")
        add(UnitMass.milligrams, "mg", "milligram", "milligrams")
        add(UnitMass.grams, "g", "gram", "grams")
        add(UnitMass.kilograms, "kg", "kilo", "kilos", "kilogram", "kilograms")
        add(UnitMass.ounces, "oz", "ounce", "ounces")
        add(UnitMass.pounds, "lb", "lbs", "pound", "pounds")
        add(UnitMass.stones, "st", "stone", "stones")
        add(UnitMass.metricTons, "t", "tonne", "tonnes")
        add(UnitVolume.milliliters, "ml", "milliliter", "milliliters", "millilitre", "millilitres")
        add(UnitVolume.liters, "l", "liter", "liters", "litre", "litres")
        add(UnitVolume.cups, "cup", "cups")
        add(UnitVolume.fluidOunces, "fl oz", "floz", "fluid ounce", "fluid ounces")
        add(UnitVolume.gallons, "gal", "gallon", "gallons")
        add(UnitVolume.imperialGallons, "imperial gallon", "imperial gallons", "uk gallon", "uk gallons")
        add(UnitVolume.pints, "pt", "pint", "pints")
        add(UnitVolume.quarts, "qt", "quart", "quarts")
        add(UnitVolume.teaspoons, "tsp", "teaspoon", "teaspoons")
        add(UnitVolume.tablespoons, "tbsp", "tablespoon", "tablespoons")
        add(UnitInformationStorage.bytes, "b", "byte", "bytes")
        add(UnitInformationStorage.kilobytes, "kb", "kilobyte", "kilobytes")
        add(UnitInformationStorage.megabytes, "mb", "megabyte", "megabytes")
        add(UnitInformationStorage.gigabytes, "gb", "gigabyte", "gigabytes")
        add(UnitInformationStorage.terabytes, "tb", "terabyte", "terabytes")
        add(UnitInformationStorage.kibibytes, "kib", "kibibyte", "kibibytes")
        add(UnitInformationStorage.mebibytes, "mib", "mebibyte", "mebibytes")
        add(UnitInformationStorage.gibibytes, "gib", "gibibyte", "gibibytes")
        add(UnitInformationStorage.bits, "bit", "bits")
        add(UnitTemperature.celsius, "c", "°c", "celsius", "degrees c", "degrees celsius")
        add(UnitTemperature.fahrenheit, "f", "°f", "fahrenheit", "degrees f", "degrees fahrenheit")
        add(UnitTemperature.kelvin, "k", "kelvin")
        add(UnitSpeed.kilometersPerHour, "km/h", "kmh", "kph")
        add(UnitSpeed.milesPerHour, "mph")
        add(UnitSpeed.metersPerSecond, "m/s")
        return u
    }()

    /// "5 km in miles", "72f to c", "2.5 GB as MB".
    static func unit(_ t: String) -> Solution? {
        guard let m = match(t, #"^(-?\d[\d,]*(?:\.\d+)?|-?\.\d+)\s*([a-z°"'/ ]+?)\s+(?:in|to|as|into)\s+([a-z°"'/ ]+)$"#),
              let v = number(m[1]) else { return nil }
        let from = m[2].lowercased().trimmingCharacters(in: .whitespaces), to = m[3].lowercased().trimmingCharacters(in: .whitespaces)
        guard let a = units[from], let b = units[to], type(of: a) == type(of: b) else { return nil }
        let r = Measurement(value: v, unit: a).converted(to: b).value
        return Solution(kind: .unit, answer: format(r, decimals: abs(r) < 1 ? 6 : 3) + " " + b.symbol)
    }

    // MARK: Currency

    static let currencyNames: [String: String] = [
        "$": "USD", "dollar": "USD", "dollars": "USD", "usd": "USD", "€": "EUR", "euro": "EUR", "euros": "EUR", "eur": "EUR",
        "£": "GBP", "pound sterling": "GBP", "gbp": "GBP", "¥": "JPY", "yen": "JPY", "jpy": "JPY", "rupees": "INR", "inr": "INR",
    ]

    static func currencyCode(_ s: String) -> String? {
        let t = s.lowercased().trimmingCharacters(in: .whitespaces)
        if let c = currencyNames[t] { return c }
        return t.count == 3 && t.allSatisfy(\.isLetter) ? t.uppercased() : nil
    }

    /// "100 usd in eur", "$100 to GBP" (only with rates the user chose to fetch).
    static func currency(_ t: String, _ rates: Rates?) -> Solution? {
        guard let rates else { return nil }
        let m = match(t, #"^([$€£¥])?\s*(\d[\d,]*(?:\.\d+)?)\s*([a-z]{3}|[a-z ]+?)?\s+(?:in|to|as|into)\s+([a-z]{3}|[a-z ]+)$"#)
        guard let m, let v = number(m[2]), let to = currencyCode(m[4]),
              let from = (m[1].isEmpty ? nil : currencyCode(m[1])) ?? (m[3].isEmpty ? nil : currencyCode(m[3])),
              let rf = rates.rate(from), let rt = rates.rate(to), rf > 0 else { return nil }
        let r = v / rf * rt
        return Solution(kind: .currency, answer: money(r) + " " + to, details: ["Rates of \(rates.date)"])
    }

    // MARK: Time zones

    static func zone(_ s: String) -> TimeZone? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.count <= 5, let z = TimeZone(abbreviation: t.uppercased()) { return z }
        let key = t.lowercased().replacingOccurrences(of: " ", with: "_")
        if let id = TimeZone.knownTimeZoneIdentifiers.first(where: { $0.lowercased().split(separator: "/").last.map(String.init) == key }) {
            return TimeZone(identifier: id)
        }
        return TimeZone(identifier: t)
    }

    /// "3pm PST in Tokyo", "15:30 London to New York", "9am in Berlin" (from here).
    static func time(_ t: String, now: Date, here: TimeZone) -> Solution? {
        guard let m = match(t, #"^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*([a-z_ /]+?)?\s+(?:in|to)\s+([a-z_ /]+)$"#),
              var hour = Int(m[1]), hour <= 24 else { return nil }
        let minute = Int(m[2]) ?? 0
        let ampm = m[3].lowercased()
        if ampm.isEmpty && m[2].isEmpty { return nil }   // "5 in Paris" is too vague
        if ampm == "pm" && hour < 12 { hour += 12 }
        if ampm == "am" && hour == 12 { hour = 0 }
        guard let target = zone(m[5]) else { return nil }
        let source = m[4].isEmpty ? here : zone(m[4])
        guard let source else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = source
        var c = cal.dateComponents([.year, .month, .day], from: now)
        c.hour = hour; c.minute = minute
        guard let date = cal.date(from: c) else { return nil }
        var out = Calendar(identifier: .gregorian); out.timeZone = target
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = target; f.dateFormat = "h:mm a"
        func day(_ k: Calendar) -> Int { let d = k.dateComponents([.year, .month, .day], from: date); return d.year! * 10_000 + d.month! * 100 + d.day! }
        let shift = day(out) > day(cal) ? " (next day)" : day(out) < day(cal) ? " (day before)" : ""
        let place = m[5].trimmingCharacters(in: .whitespaces)
        let name = place.count <= 5 ? place.uppercased() : place.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return Solution(kind: .time, answer: f.string(from: date) + " in " + name + shift)
    }

    // MARK: Arithmetic

    /// "12*(3+4)", "80 + 15%", "2^10", "1,200 / 3", "sqrt(2)". Two bare numbers around / or - ("100/4", "10-12")
    /// are unclear (a date, a range, a phone number part) and come back not confident.
    static func math(_ t: String) -> Solution? {
        let s = t.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
        guard s.contains(where: { "+-*/^%".contains($0) }) || s.lowercased().contains("sqrt")
                || s.range(of: #"\dx\d"#, options: .regularExpression) != nil,
              s.allSatisfy({ $0.isNumber || " .,+-*/^%()x".contains($0) || "sqrt".contains($0.lowercased()) }) else { return nil }
        var p = Parser(Array(s.lowercased()))
        guard let v = p.parse(), v.isFinite else { return nil }
        // Numbers joined only by /, - or x with no spaces: a date, a phone number, a range or a size, maybe a sum.
        let bare = t.range(of: #"^\d+(?:[/x-]\d+)+$"#, options: .regularExpression) != nil
        // A single number alone ("-5", "42%") isn't a sum.
        guard p.operations > 0 else { return nil }
        return Solution(kind: .math, answer: format(v, decimals: 10), confident: !bare)
    }

    struct Parser {
        let c: [Character]
        var i = 0
        var operations = 0
        init(_ c: [Character]) { self.c = c }

        mutating func skip() { while i < c.count, c[i] == " " { i += 1 } }
        mutating func peek() -> Character? { skip(); return i < c.count ? c[i] : nil }

        mutating func parse() -> Double? {
            guard let v = expr(), peek() == nil else { return nil }
            return v
        }

        mutating func expr() -> Double? {
            guard var v = term() else { return nil }
            while let op = peek(), op == "+" || op == "-" {
                i += 1
                guard var r = term() else { return nil }
                // "80 + 15%" adds 15% of 80, as a calculator does.
                if lastWasPercent { r = v * r }
                v = op == "+" ? v + r : v - r
                operations += 1
            }
            return v
        }

        var lastWasPercent = false

        mutating func term() -> Double? {
            guard var v = power() else { return nil }
            while let op = peek(), op == "*" || op == "/" || op == "x" {
                i += 1
                guard let r = power() else { return nil }
                if op == "/" { guard r != 0 else { return .nan }; v /= r } else { v *= r }
                operations += 1
            }
            return v
        }

        mutating func power() -> Double? {
            guard let b = unary() else { return nil }
            if peek() == "^" {
                i += 1
                guard let e = power() else { return nil }
                operations += 1
                return pow(b, e)
            }
            return b
        }

        mutating func unary() -> Double? {
            if peek() == "-" { i += 1; return unary().map { -$0 } }
            if peek() == "+" { i += 1; return unary() }
            return postfix()
        }

        mutating func postfix() -> Double? {
            lastWasPercent = false
            guard var v = primary() else { return nil }
            if peek() == "%" { i += 1; v /= 100; lastWasPercent = true; operations += 1 }
            return v
        }

        mutating func primary() -> Double? {
            guard let ch = peek() else { return nil }
            if ch == "(" {
                i += 1
                guard let v = expr(), peek() == ")" else { return nil }
                i += 1
                return v
            }
            if ch == "s", i + 4 <= c.count, String(c[i..<i + 4]) == "sqrt" {
                i += 4
                guard let v = primary() else { return nil }
                operations += 1
                return v.squareRoot()
            }
            var digits = ""
            while i < c.count, c[i].isNumber || c[i] == "." || (c[i] == "," && groupFollows()) {
                if c[i] != "," { digits.append(c[i]) }
                i += 1
            }
            return Double(digits)
        }

        /// A comma is a thousands separator only when exactly three digits follow it.
        func groupFollows() -> Bool {
            guard i + 3 < c.count else { return false }
            let after: Character = i + 4 < c.count ? c[i + 4] : " "
            return c[(i + 1)...(i + 3)].allSatisfy(\.isNumber) && !after.isNumber
        }
    }
}

/// A copied list shown as a tickable checklist (row 8.9).
public enum Checklist {
    public struct Line: Equatable, Sendable {
        public var text: String
        /// Ticked in the copied text itself ("[x] milk", "✓ milk").
        public var tickedInText: Bool
    }

    static let marker = #"^\s*(?:[-*•◦▪‣–]|\d{1,3}[.)]|[a-z][.)]|\[[ xX✓]?\]|[☐☑✓✔✗])\s+"#
    static let box = #"^\[[ xX✓]?\]\s+"#

    static func isMarked(_ l: String) -> Bool { l.range(of: marker, options: [.regularExpression, .caseInsensitive]) != nil }

    /// A line without its bullet and box, and whether it was ticked in the text ("- [x] milk", "✓ milk").
    static func strip(_ l: String) -> Line {
        var ticked = l.range(of: #"^\s*(?:\[[xX✓]\]|[☑✓✔])"#, options: .regularExpression) != nil
        var t = l.replacingOccurrences(of: marker, with: "", options: [.regularExpression, .caseInsensitive])
        if t.range(of: box, options: .regularExpression) != nil {
            ticked = ticked || t.range(of: #"^\[[xX✓]\]"#, options: .regularExpression) != nil
            t = t.replacingOccurrences(of: box, with: "", options: .regularExpression)
        }
        return Line(text: t, tickedInText: ticked)
    }

    /// The list's lines when the text looks like a list: two or more lines that each start with a bullet, number
    /// or box (a heading line above them is left out), or three to 30 short lines (up to 50 characters) with no
    /// sentence ending. Else nil.
    public static func lines(_ text: String) -> [Line]? {
        var raw = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard raw.count >= 2, raw.count <= 100 else { return nil }
        if raw.count >= 3, !isMarked(raw[0]), raw.dropFirst().allSatisfy(isMarked) { raw.removeFirst() }
        if raw.allSatisfy(isMarked) { return raw.map(strip) }
        let short = raw.count >= 3 && raw.count <= 30 && raw.allSatisfy { $0.count <= 50 && !".!?:;,".contains($0.last!) }
        return short ? raw.map { Line(text: $0, tickedInText: false) } : nil
    }
}
