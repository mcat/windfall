import WindfallKit

// Rules for tools that mostly read but can write files or run other programs
// with some options, such as `rg --pre`, `man -P`, `xxd in out` or `tree -o`.

extension RiskRules {
    static let toolRuleNames: Set<String> = [
        "arch", "man", "less", "more", "bat", "ag", "rg", "xxd", "codesign", "lipo", "tree", "yq", "file", "gzip",
        "gunzip", "bzip2", "bunzip2", "xz", "unxz", "fdesetup", "fd", "say", "qlmanage", "networkQuality",
        "networkquality", "sips", "openssl", "ssh-keygen", "screencapture", "route", "arp", "ipconfig", "xcrun",
        "script", "zmv", "zcp", "zln", "autoload", "tldr", "print",
    ]

    static func evaluateToolRule(_ name: String, _ args: [String], _ ctx: inout RiskContext, _ depth: Int) -> Bool {
        switch name {
        case "arch":
            // Only reached when no command follows; arch then prints the architecture.
            ctx.readOnly("arch")
        case "xcrun":
            // Only reached for xcrun -f and --show-sdk-path style lookups.
            ctx.readOnly("xcrun")
        case "script":
            ctx.add(.caution, "script starts a new shell and records the session")
        case "man":
            let scan = ArgumentScanner(args, valueLetters: Set("CMmPSs"), valueLongs: ["--pager", "--html"])
            let pagers = (scan.shortValues["P"] ?? []) + (scan.shortValues["H"] ?? [])
                + (scan.longValues["--pager"] ?? []) + (scan.longValues["--html"] ?? [])
            if scan.has("P") || scan.has("H") || scan.has("--pager") || scan.has("--html") {
                ctx.add(.caution, "man -P or -H runs the program you name to show the page")
                for pager in pagers where !pager.isEmpty { ctx.classifyScript(pager, depth: depth + 1) }
            } else {
                ctx.readOnly("man")
            }
        case "less", "more":
            let scan = ArgumentScanner(args, valueLetters: Set("bhjkopOPtTxyz#"))
            if scan.has("o") || scan.has("O") || scan.longFlags.contains(where: { $0.lowercased().hasPrefix("--log-file") }) {
                ctx.add(.caution, "\(name) -o copies its input to a log file")
            } else {
                ctx.readOnly(name)
            }
        case "bat", "ag":
            let scan = ArgumentScanner(args, valueLongs: ["--pager"])
            let pagers = scan.longValues["--pager"] ?? []
            if scan.has("--pager") || !pagers.isEmpty {
                ctx.add(.caution, "\(name) --pager runs the program you name")
                for pager in pagers where !pager.isEmpty { ctx.classifyScript(pager, depth: depth + 1) }
            } else {
                ctx.readOnly(name)
            }
        case "rg":
            let scan = ArgumentScanner(args, valueLongs: ["--pre", "--hostname-bin"])
            let programs = (scan.longValues["--pre"] ?? []) + (scan.longValues["--hostname-bin"] ?? [])
            if scan.has("--pre") || scan.has("--hostname-bin") || !programs.isEmpty {
                ctx.add(.caution, "rg --pre runs a program on every file it searches")
                for program in programs where !program.isEmpty { ctx.classifyScript(program, depth: depth + 1) }
            } else {
                ctx.readOnly("rg")
            }
        case "xxd":
            let scan = ArgumentScanner(args, valueLetters: Set("cglnosR"))
            if scan.positionals.count >= 2 {
                let reverse = scan.has("r") ? " -r" : ""
                ctx.add(.caution, "xxd\(reverse) writes its output to \(scan.positionals[1]) and replaces what is there")
            } else {
                ctx.readOnly("xxd")
            }
        case "codesign":
            let scan = ArgumentScanner(args, valueLetters: Set("sR"), valueLongs: ["--sign", "--entitlements", "--options", "--prefix", "--identifier", "--keychain", "--requirements", "--timestamp", "--file-list"])
            let writes = scan.has("s") || scan.has("f") || scan.has("--sign") || scan.has("--force") || scan.has("--remove-signature")
            if !writes, scan.has("d") || scan.has("v") || scan.has("h") || scan.has("--display") || scan.has("--verify") {
                ctx.readOnly("codesign")
            } else {
                ctx.add(.caution, "codesign signs or changes the signature of \(list(scan.positionals))")
            }
        case "lipo":
            if args.contains(where: { ["-output", "-create", "-replace", "-remove", "-extract", "-extract_family", "-thin"].contains($0) }) {
                ctx.add(.caution, "lipo writes a new binary")
            } else {
                ctx.readOnly("lipo")
            }
        case "tree":
            let scan = ArgumentScanner(args, valueLetters: Set("LPIoHT"), valueLongs: ["--output"])
            if scan.hasAny("o", "--output") {
                ctx.add(.caution, "tree -o writes its output to a file")
            } else {
                ctx.readOnly("tree")
            }
        case "yq":
            let scan = ArgumentScanner(args, valueLetters: Set("Iop"), valueLongs: ["--indent", "--output-format", "--input-format"])
            if scan.has("i") || scan.longFlags.contains(where: { $0.hasPrefix("--inplace") }) {
                ctx.add(.caution, "yq -i edits \(list(Array(scan.positionals.dropFirst()))) in place")
            } else {
                ctx.readOnly("yq")
            }
        case "file":
            if ArgumentScanner(args, valueLetters: Set("fFmMP")).has("C") {
                ctx.add(.caution, "file -C writes a compiled magic file")
            } else {
                ctx.readOnly("file")
            }
        case "gzip", "gunzip", "bzip2", "bunzip2", "xz", "unxz":
            let scan = ArgumentScanner(args, valueLetters: Set("S"), valueLongs: ["--suffix"])
            if scan.hasAny("clt", "--stdout", "--to-stdout", "--list", "--test") {
                ctx.readOnly("\(name) -c")
            } else {
                ctx.add(.caution, "\(name) replaces \(list(scan.positionals)) with a compressed or decompressed copy")
            }
        case "fdesetup":
            let verb = args.first ?? ""
            if ["status", "list", "isactive", "haspersonalrecoverykey", "hasinstitutionalrecoverykey", "supportsauthrestart",
                "showdeferralinfo", "usingrecoverykey", "help", "version", ""].contains(verb) {
                ctx.readOnly("fdesetup \(verb)".trimmingTrailingSpace)
            } else {
                ctx.add(.destructive, "fdesetup \(verb) changes FileVault disk encryption")
            }
        case "fd":
            fd(args, &ctx, depth)
        case "say":
            if ArgumentScanner(args, valueLetters: Set("voafr"), valueLongs: ["--output-file"]).hasAny("o", "--output-file") {
                ctx.add(.caution, "say -o writes an audio file")
            } else {
                ctx.readOnly("say")
            }
        case "qlmanage":
            let scan = ArgumentScanner(args, valueLetters: Set("cgost"))
            if scan.has("r") || scan.has("t") || scan.has("o") {
                ctx.add(.caution, "qlmanage -t or -r writes thumbnails or resets Quick Look")
            } else {
                ctx.readOnly("qlmanage")
            }
        case "networkQuality", "networkquality":
            ctx.readOnly("networkQuality")
        case "sips":
            let readOptions: Set<String> = ["-g", "--getProperty", "-1", "--oneLine", "--debug"]
            let options = args.filter { $0.hasPrefix("-") }
            if !options.isEmpty, options.allSatisfy(readOptions.contains) {
                ctx.readOnly("sips -g")
            } else {
                ctx.add(.caution, "sips changes images in place unless you give --out")
            }
        case "openssl":
            openssl(args, &ctx)
        case "ssh-keygen":
            let scan = ArgumentScanner(args, valueLetters: Set("abCDEFfIJjKmNnOPrSstVwYzZ"))
            if scan.has("R") || scan.has("p") || scan.has("c") || scan.has("e") || scan.has("i") || scan.has("A") {
                ctx.add(.caution, "ssh-keygen changes a key file or known_hosts")
            } else if scan.has("l") || scan.has("F") || scan.has("B") || scan.has("y") || scan.has("L") || scan.has("Q") {
                ctx.readOnly("ssh-keygen -l")
            } else {
                ctx.add(.caution, "ssh-keygen creates a key file and replaces one with the same name if you agree")
            }
        case "screencapture":
            let scan = ArgumentScanner(args, valueLetters: Set("BbDJlRstTVvz"))
            if scan.has("c") && scan.positionals.isEmpty {
                ctx.readOnly("screencapture -c")
            } else {
                ctx.add(.caution, "screencapture writes an image to \(list(scan.positionals))")
            }
        case "route":
            let verb = args.first(where: { !$0.hasPrefix("-") }) ?? ""
            if ["get", "monitor", "show", ""].contains(verb) {
                ctx.readOnly("route \(verb)".trimmingTrailingSpace)
            } else {
                ctx.add(.caution, "route \(verb) changes the routing table")
            }
        case "arp":
            let scan = ArgumentScanner(args, valueLetters: Set("i"))
            if scan.hasAny("dsSf") {
                ctx.add(.caution, "arp -d or -s changes the ARP table")
            } else {
                ctx.readOnly("arp")
            }
        case "ipconfig":
            let verb = args.first ?? ""
            if verb.hasPrefix("get") || verb == "ifcount" || verb.isEmpty {
                ctx.readOnly("ipconfig \(verb)".trimmingTrailingSpace)
            } else {
                ctx.add(.caution, "ipconfig \(verb) changes network interface settings")
            }
        case "zmv", "zcp", "zln":
            if ArgumentScanner(args, valueLetters: Set("op")).has("n") {
                ctx.readOnly("\(name) -n")
            } else {
                ctx.add(.caution, "\(name) renames, copies or links files and can replace existing ones")
            }
        case "autoload":
            ctx.readOnly("autoload")
        case "tldr":
            let scan = ArgumentScanner(args)
            if scan.hasAny("uc", "--update", "--clear-cache") {
                ctx.add(.caution, "tldr --update downloads or clears the local page cache")
            } else {
                ctx.readOnly("tldr")
            }
        case "print":
            let scan = ArgumentScanner(args, valueLetters: Set("ufFC"), stopAtFirstPositional: true)
            if scan.has("z") {
                ctx.add(.caution, "print -z puts text on the zsh editing buffer stack for the next prompt")
            } else if scan.has("s") {
                ctx.add(.caution, "print -s adds arguments to the shell history")
            } else if scan.hasAny("pu") {
                ctx.add(.caution, "print -u or -p writes to a file descriptor or coprocess")
            } else {
                ctx.readOnly("print")
            }
        default:
            return false
        }
        return true
    }

    private static func fd(_ args: [String], _ ctx: inout RiskContext, _ depth: Int) {
        let execFlags: Set<String> = ["-x", "--exec", "-X", "--exec-batch"]
        guard let index = args.firstIndex(where: execFlags.contains) else {
            ctx.readOnly("fd")
            return
        }
        let inner = Array(args[(index + 1)...].prefix(while: { $0 != ";" }))
        guard !inner.isEmpty else {
            ctx.add(.caution, "fd \(args[index]) runs a command on every match")
            return
        }
        let invocation = CommandUnwrapper.unwrap(inner)
        let level = ctx.measure { context in context.classifyInvocation(invocation, depth: depth + 1) }
        ctx.add(max(level ?? .caution, .caution), "fd \(args[index]) runs \(invocation.name ?? inner[0]) on every match")
    }

    private static func openssl(_ args: [String], _ ctx: inout RiskContext) {
        let sub = args.first ?? ""
        let writes = args.contains(where: { ["-out", "-keyout", "-writerand"].contains($0) })
        let alwaysReads: Set<String> = ["s_client", "version", "ciphers", "list", "help", "dgst", "sha256", "sha1",
                                        "md5", "verify", "speed", "errstr", "rand", ""]
        let readsWithNoOut: Set<String> = ["x509", "req", "rsa", "ec", "pkey", "crl", "pkcs7", "pkcs12", "asn1parse"]
        if !writes, alwaysReads.contains(sub) || (readsWithNoOut.contains(sub) && args.contains("-noout")) {
            ctx.readOnly("openssl \(sub)".trimmingTrailingSpace)
        } else {
            ctx.add(.caution, "openssl \(sub) can write keys, certificates or other files")
        }
    }
}
