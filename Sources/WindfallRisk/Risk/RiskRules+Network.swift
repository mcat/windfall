import WindfallKit

// Rules for network tools.

extension RiskRules {
    /// Commands whose output is a download. Piping them into an interpreter is destructive.
    static let downloaders: Set<String> = ["curl", "wget", "fetch", "http", "https", "aria2c"]

    static func evaluateNetworkRule(_ name: String, _ args: [String], _ ctx: inout RiskContext) -> Bool {
        switch name {
        case "curl":
            curl(args, &ctx)
        case "wget":
            wget(args, &ctx)
        case "ping":
            if ArgumentScanner(args, valueLetters: Set("cisSWtmpIgGhlT")).has("c") {
                ctx.readOnly("ping -c")
            } else {
                ctx.add(.caution, "ping runs until you stop it; add -c 4 to send a few packets")
            }
        case "nc", "netcat":
            if ArgumentScanner(args, valueLetters: Set("GIiOpsTVwXx")).has("z") {
                ctx.readOnly("nc -z")
            } else {
                ctx.add(.caution, "nc opens a raw network connection and can send data")
            }
        case "ifconfig":
            let scan = ArgumentScanner(args)
            let listingOnly = scan.positionals.count <= 1 && scan.shortFlags.isSubset(of: Set("aludLmrv"))
            if listingOnly {
                ctx.readOnly("ifconfig")
            } else {
                ctx.add(.caution, "ifconfig with settings changes a network interface")
            }
        default:
            return false
        }
        return true
    }

    private static func curl(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(
            args,
            valueLetters: Set("oXdFTHAeEKmruUwxyYzbcDQ"),
            valueLongs: ["--output", "--request", "--data", "--data-raw", "--data-binary", "--data-urlencode",
                         "--form", "--upload-file", "--header", "--user-agent", "--referer", "--config", "--user",
                         "--proxy", "--output-dir", "--cookie", "--cookie-jar", "--dump-header", "--max-time"])
        if let out = scan.shortValues["o"]?.first ?? scan.longValues["--output"]?.first, out != "-", out != "/dev/null" {
            ctx.add(.caution, "curl -o writes the download to \(out)")
        } else if scan.has("O") || scan.has("--remote-name") || scan.has("--remote-name-all") {
            ctx.add(.caution, "curl -O saves the download to a file in the current directory")
        } else if scan.hasAny("cD", "--cookie-jar", "--dump-header") {
            ctx.add(.caution, "curl writes cookies or headers to a file")
        } else if scan.hasAny("dFT", "--data", "--data-raw", "--data-binary", "--data-urlencode", "--form", "--upload-file", "--json") {
            ctx.add(.caution, "curl sends data to the server, which may change something there")
        } else if let method = scan.shortValues["X"]?.first ?? scan.longValues["--request"]?.first,
                  !["GET", "HEAD", "OPTIONS"].contains(method.uppercased()) {
            ctx.add(.caution, "curl -X \(method) asks the server to change something")
        } else {
            ctx.readOnly("curl")
        }
    }

    private static func wget(_ args: [String], _ ctx: inout RiskContext) {
        let scan = ArgumentScanner(args, valueLetters: Set("OoaPt"), valueLongs: ["--output-document", "--directory-prefix"])
        let out = scan.shortValues["O"]?.first ?? scan.longValues["--output-document"]?.first
        if out == "-" || scan.has("--spider") {
            ctx.readOnly("wget")
        } else if let out {
            ctx.add(.caution, "wget -O writes the download to \(out)")
        } else {
            ctx.add(.caution, "wget saves the download to a file in the current directory")
        }
    }
}
