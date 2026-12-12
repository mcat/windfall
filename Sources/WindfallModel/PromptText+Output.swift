import Foundation
import WindfallKit

/// Prompt text for questions about a command's output (`wf ?`).
///
/// The output is the user's data, so it goes in the prompt, never in the
/// instructions, inside the `<shell-data>` delimiters with its angle brackets
/// escaped. In the item 11 experiment delimiters did not reduce followed
/// injections, so they are a courtesy to the model, not a defence: any
/// command the answer suggests still goes through the risk classifier and
/// approval like every other command.
extension PromptText {
    /// Instructions for "what happened". The middle line depends on the
    /// output, chosen in code, because the small model fills every slot a
    /// prompt names: asked for "the largest item" after an error, it invents one.
    static func outputRole(kind: OutputKind) -> String {
        let focus: String
        switch kind {
        case .failure: focus = "Start with what failed. Then give the likely cause, from the output."
        case .listing: focus = "Start with what was listed. Then name the largest or newest item, when the output shows sizes or dates."
        case .other: focus = "Start with what happened. Then add what stands out in this output, if anything."
        }
        return """
            You explain what a command printed in a macOS terminal, to the person who ran it.
            Write at most 4 short lines of plain text. No headings, no lists, no labels such as "Errors:".
            Do not copy the output; say what it means.
            \(focus)
            If a next step helps, end with one line: Next: <one zsh command>
            Use only facts from the command and its output.
            """
    }

    /// What kind of output a question is about, for `outputRole(kind:)`.
    enum OutputKind: Sendable, Equatable {
        case failure, listing, other

        init(_ question: OutputQuestion) {
            if let status = question.status, status != 0 {
                self = .failure
            } else if let output = question.output, Self.looksLikeListing(output) {
                self = .listing
            } else {
                self = .other
            }
        }

        /// True when most of the first lines read like `ls -l`, `du` or `df` rows.
        static func looksLikeListing(_ output: String) -> Bool {
            let lines = output.split(separator: "\n").prefix(40)
            guard lines.count >= 3 else { return false }
            let rows = lines.filter { line in
                line.range(of: #"^[-dlcbps][rwxsStT@+.-]{9}"#, options: .regularExpression) != nil
                    || line.range(of: #"^\s*[0-9.]+[BKMGTP]?\s+\S"#, options: .regularExpression) != nil
            }
            return rows.count * 2 >= lines.count
        }
    }

    /// Instructions for a question about the output.
    static let outputQuestionRole = """
        You answer a question about what a command printed in a macOS terminal.
        Write at most 4 short lines of plain text. No headings, no lists, no labels.
        Answer from the output. When the output does not say, say so in one line.
        If a command would answer the question or fix the problem, end with one line: Next: <one zsh command>
        """

    /// Instructions for the two-line answer of the Ctrl-G explain.
    static let outputBriefRole = """
        You explain what a command printed in a macOS terminal, to the person who ran it.
        Write exactly 2 short lines of plain text.
        Line 1: what happened and what stands out. Do not copy the output.
        Line 2: Next: <one zsh command>, or a short tip when no command helps.
        """

    static func outputRole(for question: OutputQuestion) -> String {
        if question.brief { return outputBriefRole }
        return question.question == nil ? outputRole(kind: OutputKind(question)) : outputQuestionRole
    }

    /// The prompt: the shell data block (folder, command, status, output),
    /// then the question.
    /// - Parameter excerpt: the output as it fits, nil when there is none.
    static func outputPrompt(_ question: OutputQuestion, context: ShellContext, excerpt: OutputExcerpt?) -> String {
        var lines = ["cwd: \(context.cwd)"]
        if let branch = context.gitBranch { lines.append("git: branch \(branch)") }
        lines.append("command: \(question.command ?? "unknown, the output was piped in")")
        if let status = question.status { lines.append("exit status: \(status)") }
        if let excerpt {
            lines.append(excerpt.cut ? "output (cut to fit, \(excerpt.note)):" : "output:")
            lines.append(excerpt.text.isEmpty ? "(nothing)" : excerpt.text)
        } else {
            lines.append("output: not available")
        }
        // Counts, the largest and the newest entry come from code, not the model.
        var facts = ""
        if excerpt != nil, let output = question.output,
           let found = ListingFacts.read(output)?.sentence ?? MatchFacts.read(output)?.sentence {
            facts = "Facts windfall counted from the whole output: " + defanged(found) + "\n"
        }
        let ask: String
        if let text = question.question {
            ask = "Question: \(text)"
        } else if excerpt == nil {
            ask = "Explain what this command does and what its exit status means."
        } else {
            ask = "Explain what happened."
        }
        return shellDataNote + "\n" + delimited(lines.joined(separator: "\n")) + "\n\n" + facts + ask
    }
}

/// The part of a command's output that fits in a prompt.
public struct OutputExcerpt: Sendable, Hashable {
    public var text: String
    /// True when lines were left out.
    public var cut: Bool
    /// What was left out, for the prompt and the user, e.g. "1200 of 1300 lines left out".
    public var note: String

    /// Lines that look like trouble. When the middle of the output is cut,
    /// up to `notableLimit` of them are kept from it.
    static let notablePattern = try! NSRegularExpression(
        pattern: #"error|fail|fatal|denied|not found|no such|cannot|can't|unable|exception|panic|warning|refused|timed? ?out|killed"#,
        options: [.caseInsensitive]
    )
    static let notableLimit = 8

    /// The output within `maxBytes`: its first and last lines, and between
    /// them a marker and the lines from the cut part that look like errors.
    public static func make(_ output: String, maxBytes: Int, alreadyCut: Bool = false) -> OutputExcerpt {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard output.utf8.count > maxBytes else {
            return OutputExcerpt(text: output, cut: alreadyCut, note: alreadyCut ? "windfall shell kept only the start and end" : "")
        }
        let room = max(0, maxBytes - 120)
        var front = 0
        var back = lines.count - 1
        var headSize = 0
        var tailSize = 0
        // A tenth of the room is for notable lines from the middle; the rest is shared.
        let shared = room * 9 / 10
        while front <= back {
            let takeHead = headSize <= tailSize
            let size = (takeHead ? lines[front] : lines[back]).utf8.count + 1
            if headSize + tailSize + size > shared { break }
            if takeHead { headSize += size; front += 1 } else { tailSize += size; back -= 1 }
        }
        var middle: [String] = []
        var middleSize = 0
        if front <= back {
            for line in lines[front...back] where middle.count < notableLimit {
                let range = NSRange(line.startIndex..., in: line)
                guard notablePattern.firstMatch(in: line, range: range) != nil else { continue }
                let clipped = line.count > 200 ? String(line.prefix(200)) + "…" : line
                if middleSize + clipped.utf8.count + 1 > room - shared { break }
                middle.append(clipped)
                middleSize += clipped.utf8.count + 1
            }
        }
        let omitted = back - front + 1
        var parts = Array(lines[0..<front])
        parts.append(middle.isEmpty ? "[... \(omitted) lines cut ...]" : "[... \(omitted) lines cut; lines with errors from that part:]")
        parts.append(contentsOf: middle)
        if !middle.isEmpty { parts.append("[...]") }
        parts.append(contentsOf: lines[(back + 1)...])
        let note = "\(omitted) of \(lines.count) lines left out"
        return OutputExcerpt(text: parts.joined(separator: "\n"), cut: true, note: alreadyCut ? note + ", after windfall shell kept only the start and end" : note)
    }
}
