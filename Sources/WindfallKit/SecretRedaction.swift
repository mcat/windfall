import Foundation

/// Replaces secrets in text with a placeholder such as `<redacted-github-token>`.
///
/// The placeholder has the `<name>` shape that the linter's placeholder rule
/// already flags, so a redacted command that comes back from history as an
/// example and is copied into an answer gets a "looks like a placeholder"
/// warning. A colon (`<redacted:kind>`) would hide it from that rule, and zsh
/// would read either form as two redirections.
///
/// windfall redacts (behind `HarnessFeatures.redactSecrets`, roadmap item 11)
/// the request and command it stores in personal history, and every message
/// it sends to a remote model. It never redacts the command the user is about
/// to run: that string is only ever read here, never replaced.
///
/// The rules look for a known token shape (a fixed prefix, or a JWT's three
/// dotted parts) or for a value next to a name that marks it as a secret
/// (`password=`, `Authorization: Bearer`, `mysql -p...`, `https://user:pass@`,
/// `echo pass | sudo -S`). A value after a name and a space counts only when
/// it is quoted or the name starts a line or a quoted field (YAML, JSON,
/// headers), so `grep password: config.yml` keeps its file name; a value that
/// reads as a path is never taken.
/// A long random string with neither is left alone, so git SHAs, UUIDs and
/// base64 data stay readable. A bare 40-character AWS secret key is therefore
/// redacted only when a name such as `aws_secret_access_key` is next to it.
///
/// Values that are already placeholders or shell expansions (`<token>`,
/// `$TOKEN`, `${TOKEN}`) are left as they are.
public enum SecretRedaction {
    /// The placeholder for one secret of `kind`.
    public static func placeholder(_ kind: String) -> String { "<redacted-\(kind)>" }

    /// `text` with every secret the rules find replaced by its placeholder.
    /// Text with no secret comes back unchanged, byte for byte.
    public static func redact(_ text: String) -> String {
        var out = text
        for rule in rules {
            out = rule.apply(to: out)
        }
        return out
    }

    /// The kinds of secret found in `text`, in rule order, for tests and reports.
    public static func kinds(in text: String) -> [String] {
        var out = text
        var found: [String] = []
        for rule in rules {
            let next = rule.apply(to: out)
            if next != out { found.append(rule.kind) }
            out = next
        }
        return found
    }

    /// One pattern and the capture groups that may hold the secret.
    struct Rule: Sendable {
        let kind: String
        let regex: NSRegularExpression
        /// Capture groups that may hold the secret; the first one that took
        /// part in the match is replaced. [0] is the whole match.
        let groups: [Int]
        /// Extra check on the captured value. Nil accepts any value.
        let accepts: (@Sendable (String) -> Bool)?

        init(_ kind: String, _ pattern: String, groups: [Int] = [0], caseInsensitive: Bool = false, accepts: (@Sendable (String) -> Bool)? = nil) {
            var options: NSRegularExpression.Options = [.dotMatchesLineSeparators]
            if caseInsensitive { options.insert(.caseInsensitive) }
            self.kind = kind
            // The patterns are constants that the tests compile, so a failure here is a programming error.
            self.regex = try! NSRegularExpression(pattern: pattern, options: options)
            self.groups = groups
            self.accepts = accepts
        }

        func apply(to text: String) -> String {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { return text }
            let result = NSMutableString(string: ns)
            // A value that overlaps a placeholder an earlier rule wrote is
            // part of it, so a later rule leaves it alone.
            let placeholders = SecretRedaction.placeholderPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
            for match in matches.reversed() {
                guard let range = groups.lazy.map({ match.range(at: $0) }).first(where: { $0.location != NSNotFound }),
                      range.length > 0,
                      !placeholders.contains(where: { NSIntersectionRange($0, range).length > 0 }) else { continue }
                let value = ns.substring(with: range)
                guard !SecretRedaction.isPlaceholder(value), accepts?(value) ?? true else { continue }
                result.replaceCharacters(in: range, with: SecretRedaction.placeholder(kind))
            }
            return result as String
        }
    }

    /// A placeholder this type wrote.
    static let placeholderPattern = try! NSRegularExpression(pattern: #"<redacted-[a-z0-9-]+>"#)

    /// True for values that name a secret instead of holding one.
    static func isPlaceholder(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        return trimmed.isEmpty || trimmed.hasPrefix("<") || trimmed.hasPrefix("$") || trimmed.hasPrefix("%")
    }

    /// A value after "Bearer" that looks like a token rather than a word:
    /// 16 or more characters, not all lowercase letters.
    static func looksLikeToken(_ value: String) -> Bool {
        value.count >= 16 && !value.allSatisfy { $0.isLowercase && $0.isLetter }
    }

    /// A value after a name: double quoted, single quoted or bare, as three
    /// capture groups that hold what is inside the quotes. A quoted value must
    /// not start with a space, so `grep 'password=' a && grep 'b' c` does not
    /// read `' a && grep '` as a value.
    static let value = #"(?:"([^"\s][^"]*)"|'([^'\s][^']*)'|([^\s"'&;|,)}\]]+))"#

    /// A value attached to a flag, as in `-pS3cret` or `-p'S3 cret'`: three capture groups.
    static let attached = #"(?:"([^"]*)"|'([^']*)'|([^\s'"]+))"#

    /// A quoted value only, as two capture groups.
    static let quotedValue = #"(?:"([^"\s][^"]*)"|'([^'\s][^']*)')"#

    /// The value capture groups when `value` or `attached` is the pattern's only group.
    static let valueGroups = [1, 2, 3]

    /// The lines of a private key that has no END line, as when an excerpt was
    /// cut: base64 lines, PEM headers, and an empty line before more base64.
    /// The match stops at the first other line, such as a cut marker, a
    /// delimiter or the request, so that text after the key is kept.
    static let keyLines = #"(?:\n(?:[A-Za-z0-9+/=]+(?=\n|\z)|(?:Proc-Type|DEK-Info|Comment):[^\n]*|(?=\n[A-Za-z0-9+/=]+(?:\n|\z))))*"#

    /// False for a value that reads as a path, such as `src/` in
    /// `grep -rn token= src/` or `/p` in `sed -n '/token=/p'`.
    static func notAPath(_ value: String) -> Bool {
        !(value.hasPrefix("/") || value.hasPrefix("~") || value.hasPrefix("./") || value.hasPrefix("../") || value.hasSuffix("/"))
    }

    /// Random keys such as OpenAI's have digits and capitals; a word with a
    /// prefix, such as `sk-learn-notes-for-week-2`, does not.
    static func mixedCase(_ token: String) -> Bool {
        token.contains(where: \.isNumber) && token.contains(where: \.isUppercase)
    }

    /// Prefix of a command, so that a rule for `mysql -p` also finds
    /// `sudo mysql -u root -p...` but not `mysql-notes -p`.
    static func command(_ names: String) -> String {
        #"(?<![A-Za-z0-9_-])(?:"# + names + #")(?![A-Za-z0-9_.-])[^|;&\n]*?"#
    }

    /// Names whose value is a secret, matched at the end of a longer name
    /// (`GITHUB_TOKEN`, `db.password`, `X-Api-Key`).
    static let secretNames = #"(?:password|passwd|passphrase|secret|secret[_-]?key|token|api[_-]?key|apikey|access[_-]?key|private[_-]?key|auth[_-]?key|client[_-]?secret)"#

    /// Applied in order. Specific token shapes come first, so their kind is
    /// the one reported; the rules by name come after and skip placeholders.
    static let rules: [Rule] = [
        Rule("private-key", #"-----BEGIN[A-Z ]*PRIVATE KEY(?: BLOCK)?-----(?:.*?-----END[A-Z ]*PRIVATE KEY(?: BLOCK)?-----|"# + keyLines + ")"),
        Rule("aws-access-key", #"(?<![A-Za-z0-9])(?:AKIA|ASIA)[A-Z0-9]{16}(?![A-Za-z0-9])"#),
        Rule("github-token", #"(?<![A-Za-z0-9_])(?:gh[pousr]_[A-Za-z0-9]{36,255}|github_pat_[A-Za-z0-9_]{22,255})(?![A-Za-z0-9_])"#),
        Rule("gitlab-token", #"(?<![A-Za-z0-9_-])gl(?:pat|dt|rt|ptt|cbt|soat|ffct|imt|oas)-[A-Za-z0-9_-]{20,}"#),
        Rule("slack-token", #"(?<![A-Za-z0-9])(?:xox[abposr]-[A-Za-z0-9-]{10,}|xapp-[0-9]-[A-Za-z0-9-]{10,})"#),
        Rule("slack-webhook", #"hooks\.slack\.com/services/([A-Za-z0-9/]+)"#, groups: [1]),
        Rule("anthropic-key", #"(?<![A-Za-z0-9])sk-ant-[A-Za-z0-9_-]{20,}"#),
        Rule("openai-key", #"(?<![A-Za-z0-9_-])sk-(?:proj-|svcacct-|admin-)?[A-Za-z0-9_-]{20,}"#, accepts: mixedCase),
        Rule("stripe-key", #"(?<![A-Za-z0-9])(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}"#),
        Rule("google-api-key", #"(?<![A-Za-z0-9])AIza[0-9A-Za-z_-]{35}(?![A-Za-z0-9_-])"#),
        Rule("npm-token", #"(?<![A-Za-z0-9])npm_[A-Za-z0-9]{36}(?![A-Za-z0-9])"#),
        Rule("docker-token", #"(?<![A-Za-z0-9_])dckr_pat_[A-Za-z0-9_-]{20,}"#),
        Rule("huggingface-token", #"(?<![A-Za-z0-9])hf_[A-Za-z0-9]{30,}(?![A-Za-z0-9])"#, accepts: mixedCase),
        Rule("jwt", #"(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{5,}\.eyJ[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]*"#),
        Rule("authorization", #"authorization["']?\s*:\s*(?:bearer|basic|token|bot)\s+([^\s"']{8,})"#, groups: [1], caseInsensitive: true),
        Rule("bearer-token", #"(?<![A-Za-z0-9])bearer\s+([A-Za-z0-9._~+/-]+=*)"#, groups: [1], caseInsensitive: true, accepts: looksLikeToken),
        Rule("aws-secret-key", #"aws_?secret_?access_?key["']?\s*[:=]?\s*["']?([A-Za-z0-9/+=]{40})(?![A-Za-z0-9/+=])"#, groups: [1], caseInsensitive: true),
        Rule("url-password", #"(?<![A-Za-z0-9+.-])[A-Za-z][A-Za-z0-9+.-]*://[^\s/:@]*:([^\s/@]+)@"#, groups: [1]),
        Rule("cookie", #"(?<![A-Za-z0-9])cookie["']?\s*:\s*([^\s"'][^\n"']*)"#, groups: [1], caseInsensitive: true,
             accepts: { $0.contains("=") }),
        Rule("password", #"(?<![A-Za-z0-9-])--(?:password|passwd|passphrase|pass|token|secret|api-key|apikey|access-token|auth-token|client-secret|secret-key)(?:=|\s+)"# + value, groups: valueGroups, caseInsensitive: true),
        Rule("password", command("mysql|mysqldump|mysqladmin|mysqlimport|mysqlcheck|mysqlshow|mariadb|mariadb-dump") + #"\s-p"# + attached, groups: valueGroups),
        Rule("password", command("sshpass") + #"\s-p\s*"# + attached, groups: valueGroups),
        Rule("password", command("zip|unzip") + #"\s-P\s+"# + attached, groups: valueGroups),
        Rule("password", command("7z|7zz|7za") + #"\s-p"# + attached, groups: valueGroups),
        Rule("password", command("redis-cli") + #"\s-a\s+"# + attached, groups: valueGroups),
        Rule("password", command(#"docker\s+login|podman\s+login"#) + #"\s-p\s+"# + attached, groups: valueGroups),
        Rule("password", command(#"security\s+add-(?:generic|internet)-password"#) + #"\s-w\s+"# + attached, groups: valueGroups),
        Rule("password", command("curl") + #"\s(?:-u|--user)\s*['"]?[^\s:'"]*:([^\s'"@]+)"#, groups: [1]),
        Rule("cookie", command("curl") + #"\s(?:-b|--cookie)\s+"# + attached, groups: valueGroups, accepts: { $0.contains("=") }),
        Rule("password", #"-pass(?:in|out)?\s+pass:(\S+)"#, groups: [1]),
        Rule("password", command("openssl") + #"\s-k\s+"# + attached, groups: valueGroups),
        Rule("password", command("htpasswd") + #"\s-[A-Za-z]*b[A-Za-z]*(?:\s+-[A-Za-z]+)*\s+[^\s|;&]+\s+[^\s|;&]+\s+"# + attached, groups: valueGroups),
        Rule("password", command("smbclient|rpcclient|smbutil") + #"\s(?:-U|--user(?:=|\s+))\s*['"]?[^\s%'"]+%([^\s'"]+)"#, groups: [1]),
        Rule("password", #"(?<![A-Za-z0-9_-])(?:echo|printf)(?:\s+-[A-Za-z]+)*(?:\s+(?:'[^']*%s[^']*'|"[^"]*%s[^"]*"))?\s+"# + attached
            + #"\s*\|\s*sudo(?:\s+-[ugpCh]\s+[^\s-]\S*|\s+-[A-Za-z]+)*\s+-[A-Za-z]*S"#, groups: valueGroups),
        // A name and a value with nothing between them but the separator, anywhere.
        Rule("secret", #"(?<![A-Za-z0-9])[A-Za-z0-9_.-]*?"# + secretNames + #"["']?[:=]"# + value, groups: valueGroups,
             caseInsensitive: true, accepts: notAPath),
        // A field that starts a line or follows a quote, brace or comma, as in YAML, JSON and headers: spaces may follow the separator.
        Rule("secret", #"(?:^|(?<=[\n"'{,]))[ \t]*["']?[A-Za-z0-9_.-]*?"# + secretNames + #"["']?[ \t]*[:=][ \t]*"# + value,
             groups: valueGroups, caseInsensitive: true, accepts: notAPath),
        // A quoted value after spaces, anywhere: `password = "x"`.
        Rule("secret", #"(?<![A-Za-z0-9])[A-Za-z0-9_.-]*?"# + secretNames + #"["']?\s*[:=]\s*"# + quotedValue, groups: [1, 2],
             caseInsensitive: true, accepts: notAPath),
    ]
}
