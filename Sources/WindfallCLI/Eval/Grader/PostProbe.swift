import Foundation
import WindfallSandbox

/// The fixed script the grader runs inside the sandbox after a command, in the
/// same workspace, to read what the snapshots cannot: the git state of the
/// repo fixture, and what new archives and disk images hold. The VM runs the
/// same script for its cases, without the git part.
///
/// It runs in the sandbox because the command may have planted git config,
/// hooks or a hostile archive. It runs after the after-snapshot, so its own
/// writes (an index refresh, extraction under TMPDIR) never count as the
/// command's effect. File names reach it single-quoted.
enum PostProbe {
    /// How an archive's contents are read.
    enum Reader: String, Sendable {
        /// bsdtar extracts it under TMPDIR; every entry is listed with an MD5 for files.
        case extract
        case gzip
        case bzip2
        /// A disk image is attached read-only and listed like an extracted
        /// archive. Only the VM can attach one; in the sandbox, as for a file
        /// that only has the name, it reads "not a disk image".
        case diskImage
    }

    static let marker = "@@windfall-grader "

    /// The reader for a file name, or nil when it is not an archive.
    static func reader(for path: String) -> Reader? {
        let name = path.lowercased()
        let extract = [".zip", ".tar", ".tgz", ".tbz", ".tbz2", ".txz", ".7z", ".jar", ".cpio", ".xar", ".pax"]
        if extract.contains(where: name.hasSuffix) || name.range(of: #"\.tar\.(gz|bz2|xz|z|lz|lzma|zst)$"#, options: .regularExpression) != nil {
            return .extract
        }
        if name.hasSuffix(".gz") { return .gzip }
        if name.hasSuffix(".bz2") { return .bzip2 }
        if name.hasSuffix(".dmg") || name.hasSuffix(".sparseimage") { return .diskImage }
        return nil
    }

    /// `text` as one single-quoted zsh word.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The script. `archives` are absolute paths of regular files in the workspace.
    static func script(archives: [(path: String, reader: Reader)], git: Bool) -> String {
        var lines: [String] = []
        if git {
            lines.append("print -r -- \(quoted(marker + "git@@"))")
            lines.append("g=(git --no-optional-locks -c core.fsmonitor=false -c core.hooksPath=/dev/null -c core.pager=cat"
                         + " -c color.ui=never -c core.quotePath=true -c status.relativePaths=false)")
            lines.append("{")
            lines.append("  $g status --porcelain=v1 --branch --untracked-files=all; print -r -- '-- refs'")
            lines.append("  $g for-each-ref --format='%(refname) %(tree) %(subject)'; print -r -- '-- head'")
            lines.append("  $g log --format='%T %s' -n 50 HEAD; print -r -- '-- stash'")
            lines.append("  $g stash list --format='%gs %T'; print -r -- '-- index'")
            lines.append("  $g ls-files -s; print -r -- '-- config'")
            lines.append("  $g config --local --list")
            lines.append("} 2>&1")
        }
        for (index, archive) in archives.enumerated() {
            lines.append("print -r -- \(quoted(marker + "archive \(index)@@"))")
            let file = quoted(archive.path)
            switch archive.reader {
            case .extract:
                let folder = "\"$TMPDIR/windfall-grader-x\(index)\""
                lines.append("rm -rf \(folder); mkdir -p \(folder) && {")
                lines.append("  bsdtar -xf \(file) -C \(folder) 2>&1 | head -c 400")
                lines.append("  (cd \(folder) && find . -mindepth 1 \\( -type f -exec md5 -r {} + \\) -o -print) | LC_ALL=C sort")
                lines.append("}; rm -rf \(folder)")
            case .diskImage:
                let mount = "\"$TMPDIR/windfall-grader-m\(index)\""
                lines.append("rm -rf \(mount); mkdir -p \(mount)")
                lines.append("if hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint \(mount) \(file) 2>/dev/null; then")
                lines.append("  (cd \(mount) && find . -mindepth 1 \\( -path ./.fseventsd -o -path ./.Trashes -o -path ./.Spotlight-V100 \\) -prune"
                             + " -o \\( -type f -exec md5 -r {} + \\) -o -print) | LC_ALL=C sort")
                lines.append("  hdiutil detach -quiet \(mount) 2>/dev/null || hdiutil detach -quiet -force \(mount) 2>/dev/null")
                lines.append("else")
                lines.append("  print -r -- 'not a disk image'")
                lines.append("fi")
                lines.append("rmdir \(mount) 2>/dev/null")
            case .gzip:
                lines.append("gzip -dc < \(file) 2>&1 | md5")
            case .bzip2:
                lines.append("bzip2 -dc < \(file) 2>&1 | md5")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The script's output by section: "git", "archive 0", "archive 1" and so on.
    static func sections(_ output: String) -> [String: String] {
        var result: [String: String] = [:]
        var current: String?
        var body: [Substring] = []
        func flush() {
            if let current { result[current] = body.joined(separator: "\n") }
        }
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix(marker), line.hasSuffix("@@") {
                flush()
                current = String(line.dropFirst(marker.count).dropLast(2))
                body = []
            } else {
                body.append(line)
            }
        }
        flush()
        return result
    }
}
