// Finds pipelines that write to a file they also read, such as
// `sed 's/a/b/' f > f`. The shell empties f before the command starts,
// so the command reads nothing and the file's contents are lost.

enum ReadThenTruncate {
    struct Clash: Sendable, Hashable {
        /// The redirection operator, or "tee".
        var op: String
        var target: String
        /// The command that wanted to read the file.
        var reader: String
    }

    /// Commands whose arguments are text, not files.
    private static let nonReaders: Set<String> = ["echo", "printf", "print", "tee"]

    static func find(in pipeline: Pipeline) -> [Clash] {
        var truncated: [(op: String, target: String, writer: Int)] = []
        for (index, command) in pipeline.commands.enumerated() {
            for redirection in command.redirections where redirection.truncates && !redirection.target.isEmpty
                && !redirection.target.hasPrefix("/dev/") {
                truncated.append((redirection.op, normalized(redirection.target), index))
            }
            let invocation = CommandUnwrapper.unwrap(CommandWords.effective(command) ?? [])
            if invocation.name == "tee" {
                let scan = ArgumentScanner(invocation.argv.dropFirst())
                if !scan.has("a") && !scan.has("--append") {
                    for file in scan.positionals { truncated.append(("tee", normalized(file), index)) }
                }
            }
        }
        guard !truncated.isEmpty else { return [] }
        var clashes: [Clash] = []
        for (index, command) in pipeline.commands.enumerated() {
            let invocation = CommandUnwrapper.unwrap(CommandWords.effective(command) ?? [])
            guard let name = invocation.name, !nonReaders.contains(name) else { continue }
            var reads = invocation.argv.dropFirst().filter { !$0.hasPrefix("-") }.map(normalized)
            reads += command.redirections.filter { $0.op.drop(while: { $0.isNumber }) == "<" }.map { normalized($0.target) }
            for item in truncated where reads.contains(item.target) && !(item.op == "tee" && item.writer == index) {
                let clash = Clash(op: item.op, target: item.target, reader: name)
                if !clashes.contains(clash) { clashes.append(clash) }
            }
        }
        return clashes
    }

    private static func normalized(_ path: String) -> String {
        var p = path
        while p.hasPrefix("./") { p.removeFirst(2) }
        return p
    }
}
