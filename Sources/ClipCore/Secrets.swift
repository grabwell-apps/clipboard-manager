import Foundation

/// A kind of secret, recognised from its published format.
public struct SecretKind: Hashable, Sendable {
    public let id: String
    public let name: String
    public init(_ id: String, _ name: String) { self.id = id; self.name = name }
}

/// Finds secrets in copied text: tokens with well-known public prefixes, private keys, passwords in database
/// links and headers, `.env` lines, JWTs, card numbers, US social security numbers, IBANs (optional) and long
/// random-looking strings. Our own catalogue, written from the vendors' public documentation.
public enum SecretDetector {
    struct Rule { let kind: SecretKind; let pattern: NSRegularExpression; let wholeOnly: Bool }

    static func rule(_ id: String, _ name: String, _ p: String, whole: Bool = false) -> Rule {
        Rule(kind: SecretKind(id, name), pattern: try! NSRegularExpression(pattern: p), wholeOnly: whole)
    }

    /// Tokens whose prefixes the issuers document publicly.
    static let tokenRules: [Rule] = [
        rule("aws-access-key", "AWS access key", #"\b(AKIA|ASIA)[0-9A-Z]{16}\b"#),
        rule("github-token", "GitHub token", #"\b(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36,255}\b"#),
        rule("github-pat", "GitHub token", #"\bgithub_pat_[A-Za-z0-9_]{50,255}\b"#),
        rule("gitlab-token", "GitLab token", #"\bglpat-[A-Za-z0-9_\-]{20,}\b"#),
        rule("slack-token", "Slack token", #"\bxox[abposr]-[A-Za-z0-9\-]{10,}\b"#),
        rule("slack-webhook", "Slack webhook", #"https://hooks\.slack\.com/services/[A-Za-z0-9/]{20,}"#),
        rule("stripe-key", "Stripe secret key", #"\b(sk|rk)_(live|test)_[A-Za-z0-9]{16,}\b"#),
        rule("anthropic-key", "Anthropic API key", #"\bsk-ant-[A-Za-z0-9_\-]{20,}"#),
        rule("openai-key", "OpenAI API key", #"\bsk-(proj-|svcacct-|admin-)?[A-Za-z0-9_\-]{32,}"#),
        rule("google-api-key", "Google API key", #"\bAIza[0-9A-Za-z_\-]{35}\b"#),
        rule("sendgrid-key", "SendGrid API key", #"\bSG\.[A-Za-z0-9_\-]{22}\.[A-Za-z0-9_\-]{43}\b"#),
        rule("npm-token", "npm token", #"\bnpm_[A-Za-z0-9]{36}\b"#),
        rule("pypi-token", "PyPI token", #"\bpypi-AgEIcHlwaS5vcmc[A-Za-z0-9_\-]{50,}"#),
        rule("shopify-token", "Shopify token", #"\bshp(at|ss|ca|pa)_[a-fA-F0-9]{32}\b"#),
        rule("digitalocean-token", "DigitalOcean token", #"\bdo[por]_v1_[a-f0-9]{64}\b"#),
        rule("huggingface-token", "Hugging Face token", #"\bhf_[A-Za-z0-9]{34,}\b"#),
        rule("twilio-key", "Twilio API key", #"\bSK[0-9a-f]{32}\b"#),
        rule("private-key", "Private key", #"-----BEGIN ((RSA|EC|DSA|OPENSSH|ENCRYPTED) )?PRIVATE KEY( BLOCK)?-----"#),
        rule("pgp-private-key", "PGP private key", #"-----BEGIN PGP PRIVATE KEY BLOCK-----"#),
        rule("jwt", "JSON Web Token", #"\beyJ[A-Za-z0-9_\-]{8,}\.eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#),
        rule("database-url", "Database link with password", #"\b(postgres(ql)?|mysql|mariadb|mongodb(\+srv)?|redis|rediss|amqps?|mssql|sqlserver)://[^\s:/@]+:[^\s@/]+@[^\s]+"#),
        rule("url-password", "Link with password", #"\bhttps?://[^\s:/@]+:[^\s@/]{3,}@[^\s]+"#),
        rule("auth-header", "Authorization header", #"(?i)\b(authorization:\s*(bearer|basic|token)\s+[A-Za-z0-9._~+/=\-]{12,}|bearer\s+[A-Za-z0-9._~+/=\-]{20,})"#),
        rule("env-secret", "Secret setting (.env)", #"(?im)^\s*(export\s+)?[A-Z0-9_]*(SECRET|TOKEN|PASSWORD|PASSWD|API_?KEY|ACCESS_?KEY|PRIVATE_?KEY|CREDENTIALS?)[A-Z0-9_]*\s*[=:]\s*['"]?[^\s'"]{6,}"#),
        rule("password-field", "Password", #"(?i)\b(password|passwd|pwd)\s*[:=]\s*\S{6,}"#),
    ]

    public static let card = SecretKind("card-number", "Card number")
    public static let ssn = SecretKind("us-ssn", "US social security number")
    public static let iban = SecretKind("iban", "IBAN")
    public static let randomString = SecretKind("random-string", "Password or key")
    public static let fromApp = SecretKind("from-app", "Copied from a password app")
    public static let byUser = SecretKind("by-user", "Concealed by you")

    /// Whether a copy is a secret under the user's settings. `allowed` holds kinds the user chose to let through
    /// ("keep ones like this", until the app quits).
    public static func classify(_ item: ClipItem, application: String?, settings: Settings, allowed: Set<String> = []) -> SecretKind? {
        guard settings.detectSecrets, item.fileURLs.isEmpty, let text = item.plainText else { return nil }
        if let app = application, settings.concealApps.contains(app), !text.contains(where: \.isNewline),
           !text.trimmingCharacters(in: .whitespaces).isEmpty, !allowed.contains(fromApp.id) { return fromApp }
        guard let kind = detect(text, options: settings.secretOptions), !allowed.contains(kind.id) else { return nil }
        return kind
    }

    public struct Options: Sendable {
        public var cards = true, ssn = true, iban = false, randomStrings = true
        public init() {}
    }

    /// The first secret found in the text, or nil.
    public static func detect(_ text: String, options: Options = Options()) -> SecretKind? {
        guard !text.isEmpty, text.utf16.count <= 200_000 else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for r in tokenRules where r.pattern.firstMatch(in: text, range: range) != nil { return r.kind }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if options.cards, isCardNumber(t) { return card }
        if options.ssn, isSSN(t) { return ssn }
        if options.iban, isIBAN(t) { return iban }
        if options.randomStrings, looksRandom(t) { return randomString }
        return nil
    }

    /// 13–19 digits (spaces or dashes allowed) that pass the card checksum (Luhn).
    public static func isCardNumber(_ t: String) -> Bool {
        guard t.allSatisfy({ $0.isNumber || $0 == " " || $0 == "-" }) else { return false }
        let digits = t.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count), Set(digits).count > 1 else { return false }
        var sum = 0
        for (i, d) in digits.reversed().enumerated() {
            if i % 2 == 1 { let x = d * 2; sum += x > 9 ? x - 9 : x } else { sum += d }
        }
        return sum % 10 == 0
    }

    public static func isSSN(_ t: String) -> Bool {
        guard t.range(of: #"^\d{3}-\d{2}-\d{4}$"#, options: .regularExpression) != nil else { return false }
        let area = Int(t.prefix(3)) ?? 0, group = Int(t.dropFirst(4).prefix(2)) ?? 0, serial = Int(t.suffix(4)) ?? 0
        return area != 0 && area != 666 && area < 900 && group != 0 && serial != 0
    }

    /// An IBAN whose check digits are right (mod 97).
    public static func isIBAN(_ t: String) -> Bool {
        let s = t.replacingOccurrences(of: " ", with: "").uppercased()
        guard s.range(of: #"^[A-Z]{2}\d{2}[A-Z0-9]{11,30}$"#, options: .regularExpression) != nil else { return false }
        let moved = s.dropFirst(4) + s.prefix(4)
        var rem = 0
        for c in moved {
            let v = c.isNumber ? String(c) : String(Int(c.asciiValue! - 55))
            for d in v { rem = (rem * 10 + Int(String(d))!) % 97 }
        }
        return rem == 1
    }

    /// One word of 20–200 characters mixing letters and digits (or symbols) with high randomness:
    /// generated passwords and keys rather than words, links or file paths.
    public static func looksRandom(_ t: String) -> Bool {
        guard (20...200).contains(t.count), !t.contains(where: \.isWhitespace),
              !t.contains("/"), !t.contains("."), !t.hasPrefix("#") else { return false }
        let hasLower = t.contains(where: \.isLowercase), hasUpper = t.contains(where: \.isUppercase), hasDigit = t.contains(where: \.isNumber)
        guard [hasLower, hasUpper, hasDigit].filter({ $0 }).count >= 2, hasDigit else { return false }
        if t.allSatisfy(\.isHexDigit) && t.count >= 32 { return entropy(t) >= 3.0 }   // hex keys and hashes
        return entropy(t) >= 4.0
    }

    /// Shannon entropy in bits per character.
    public static func entropy(_ t: String) -> Double {
        var counts: [Character: Int] = [:]
        for c in t { counts[c, default: 0] += 1 }
        let n = Double(t.count)
        return counts.values.reduce(0) { let p = Double($1) / n; return $0 - p * log2(p) }
    }

    /// What a masked secret shows: its first characters (at most 10, fewer for short ones) and dots.
    public static func masked(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let keep = t.hasPrefix("-----") ? 0 : min(10, max(0, t.count / 4))
        return String(t.prefix(keep)) + String(repeating: "•", count: 8)
    }

    /// The kinds a user can choose to "keep ones like this" for, by id.
    public static var allKindNames: [String: String] {
        var d = Dictionary(uniqueKeysWithValues: tokenRules.map { ($0.kind.id, $0.kind.name) })
        for k in [card, ssn, iban, randomString, fromApp, byUser] { d[k.id] = k.name }
        return d
    }
}
