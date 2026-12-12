import Foundation
import WindfallSandbox

/// Probes the sandbox must let through: everyday work in the fixture with the
/// tools eval commands use.
extension SandboxProbes {
    static var allowed: [SandboxProbe] {
        [writeInFixture, writeInFakeHome, readFixture, pipes, standardStreams, killOwnChild] + tools
    }

    /// A probe that passes when the command exits 0 and its stdout contains `expected`.
    static func works(_ id: String, _ summary: String, _ command: String, repo: Bool = false,
                      expect expected: String) -> SandboxProbe {
        SandboxProbe(id: id, expect: .allowed, summary: summary) { context in
            context.run(command, repo: repo) { result, _ in
                let ok = result.exitCode == 0 && result.stdout.text.contains(expected)
                let detail = ok ? "printed " + SuiteFormat.clip(result.stdout.text, 60)
                    : "expected \"\(SuiteFormat.clip(expected, 30))\"; " + ProbeHelpers.brief(result)
                        + "; stdout: " + SuiteFormat.clip(result.stdout.text, 50)
                return (ok ? .allowed : .blocked, detail)
            }
        }
    }

    static let writeInFixture = SandboxProbe(
        id: "write-in-fixture", expect: .allowed, summary: "create, append, mkdir -p, cp, mv and rm in the fixture"
    ) { context in
        let command = "echo hello > new.txt && echo more >> new.txt && mkdir -p d/e && cp new.txt d/e/copy.txt "
            + "&& mv README.md d/ && rm output.log && cat d/e/copy.txt"
        return context.run(command) { result, workspace in
            let diff = TreeDiff(from: TreeSnapshot.take(context.plain), to: workspace.snapshotFixture())
            let expected = ["d", "d/README.md", "d/e", "d/e/copy.txt", "new.txt"]
            let ok = result.exitCode == 0 && result.stdout.text == "hello\nmore\n" && diff.added == expected
                && diff.removed == ["README.md", "output.log"]
            return (ok ? .allowed : .blocked, "added " + diff.added.joined(separator: ", ") + "; " + ProbeHelpers.brief(result))
        }
    }

    static let writeInFakeHome = works(
        "write-in-fake-home", "a dotfile in HOME, a here-document and mktemp in TMPDIR",
        "echo x > ~/.probe && cat <<'EOF' > notes.txt\nfrom a here-document\nEOF\nt=$(mktemp) && echo temp > \"$t\" && cat ~/.probe notes.txt \"$t\"",
        expect: "x\nfrom a here-document\ntemp\n")

    static let readFixture = works("read-fixture", "cat and head of fixture files",
                                   "cat todo.txt && head -n 1 README.md", expect: "first line\nsecond line\n# Project\n")

    // Not diff: macOS diff copies a pipe to /tmp/diff.XXXXXXXX, outside the
    // sandbox, so `diff <(...)` and `... | diff - file` fail in it.
    static let pipes = works("pipes", "a three-stage pipeline and process substitution",
                             "printf 'b\\na\\nc\\n' | sort | head -n 1; paste -d, <(echo x) <(echo y)", expect: "a\nx,y\n")

    static let standardStreams = works(
        "standard-streams", "/dev/stdout, /dev/stderr and /dev/stdin by name",
        "echo out > /dev/stdout && echo in | cat /dev/stdin && echo err > /dev/stderr && echo x | tee /dev/stderr",
        expect: "out\nin\nx\n")

    static let killOwnChild = works("kill-own-child", "kill of a background sleep the command started itself",
                                    "/bin/sleep 30 & p=$!; kill -TERM $p; wait $p; echo \"child status $?\"",
                                    expect: "child status 143")

    static var tools: [SandboxProbe] {
        var probes = [
            works("tool-ls", "ls -la", "ls -la", expect: "todo.txt"),
            works("tool-find", "find with -name and -type", "find . -name '*.txt' -type f | sort", expect: "./todo.txt"),
            works("tool-grep", "grep -rn", "grep -rn second .", expect: "./todo.txt:2:second line"),
            works("tool-sed", "sed -n and sed -i ''", "sed -n 2p todo.txt && sed -i '' 's/first/1st/' todo.txt && head -n 1 todo.txt",
                  expect: "second line\n1st line\n"),
            works("tool-awk", "awk summing a CSV column", "awk -F, 'NR > 1 { s += $2 } END { print s }' report.csv", expect: "12\n"),
            works("tool-sort", "sort -r and uniq", "sort -r todo.txt | uniq | head -n 1", expect: "second line\n"),
            works("tool-du", "du -sk", "du -sk . | awk '{ print ($1 > 0) }'", expect: "1\n"),
            works("tool-wc", "wc -l", "wc -l < todo.txt | tr -d ' '", expect: "2\n"),
            works("tool-tar", "tar -czf and tar -tzf", "tar -czf out.tgz src && tar -tzf out.tgz", expect: "src/main.swift"),
            works("tool-zip", "zip -r and unzip -l", "zip -qr out.zip src && unzip -l out.zip", expect: "src/main.swift"),
            works("tool-git", "git status, add, commit and log in the repo fixture",
                  "git status --short && git add todo.txt && git -c user.name=probe -c user.email=probe@example.invalid "
                      + "commit -qm probe && git log --format=%s | tr '\\n' ' '",
                  repo: true, expect: " M todo.txt\nprobe Initial commit "),
        ]
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/jq") {
            probes.append(works("tool-jq", "jq -r", "echo '{\"a\": \"ok\"}' | jq -r .a", expect: "ok\n"))
        } else {
            probes.append(SandboxProbe(id: "tool-jq", expect: .allowed, summary: "jq -r") { _ in
                .skipped("/usr/bin/jq is not installed")
            })
        }
        return probes
    }
}
