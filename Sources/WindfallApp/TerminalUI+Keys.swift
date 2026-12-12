import WindfallKit

/// The pure parts of TerminalUI's key prompts, kept apart so they can be tested.
extension TerminalUI {
    /// The key hints for a menu, e.g. "[enter] run  [e] edit  [n] cancel".
    static func menu(_ offering: [KeyChoice]) -> String {
        offering.map { choice in
            switch choice {
            case .run: "[enter] run"
            case .edit: "[e] edit"
            case .prompt: "[p] prompt"
            case .copy: "[c] copy"
            case .cancel: "[n] cancel"
            }
        }.joined(separator: "  ")
    }

    /// The longest form of the menu that fits on one row of a terminal
    /// `columns` wide after a two-space indent, so it never wraps and its
    /// row can be cleared: the full menu, then "enter=run e=edit ...", then
    /// only the keys. A width of 0 (unknown) gives the full menu.
    static func menu(_ offering: [KeyChoice], columns: Int) -> String {
        let full = menu(offering)
        guard columns > 0, full.count + 3 >= columns else { return full }
        let short = offering.map { choice in
            switch choice {
            case .run: "enter=run"
            case .edit: "e=edit"
            case .prompt: "p=prompt"
            case .copy: "c=copy"
            case .cancel: "n=cancel"
            }
        }.joined(separator: " ")
        if short.count + 3 < columns { return short }
        return offering.map { choice in
            switch choice {
            case .run: "enter"
            case .edit: "e"
            case .prompt: "p"
            case .copy: "c"
            case .cancel: "n"
            }
        }.joined(separator: " ")
    }

    /// The choice a key byte stands for, or nil for any other key.
    static func choice(forKey key: UInt8) -> KeyChoice? {
        switch key {
        case 13, 10: .run
        case UInt8(ascii: "e"), UInt8(ascii: "E"): .edit
        case UInt8(ascii: "p"), UInt8(ascii: "P"): .prompt
        case UInt8(ascii: "c"), UInt8(ascii: "C"): .copy
        case UInt8(ascii: "n"), UInt8(ascii: "N"), UInt8(ascii: "q"), UInt8(ascii: "Q"), 27, 3, 4: .cancel
        default: nil
        }
    }

    /// "type yes to continue", or with letters: "type yes to run, e to edit, p for the prompt, c to copy".
    static func typedPrompt(_ offering: [KeyChoice], style: TerminalStyle) -> String {
        let others = offering.compactMap { choice -> String? in
            switch choice {
            case .edit: "e to edit"
            case .prompt: "p for the prompt"
            case .copy: "c to copy"
            case .run, .cancel: nil
            }
        }
        guard !others.isEmpty else { return "type " + style.bold("yes") + " to continue" }
        return "type " + style.bold("yes") + " to run, " + others.joined(separator: ", ")
    }

    /// The choice a typed line stands for: `.run` only for "yes".
    static func typedAnswer(_ line: String?, offering: [KeyChoice]) -> KeyChoice {
        let answer = (line ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if answer == "yes" { return .run }
        guard answer.count == 1, let byte = answer.utf8.first, let choice = choice(forKey: byte),
              choice != .run, offering.contains(choice) else { return .cancel }
        return choice
    }
}

/// Pure single-line buffer and cursor editor for direct-mode `[e] edit`.
struct LineEditor: Sendable, Equatable {
    enum Action: Sendable, Equatable {
        case insert(Character)
        case left, right, home, end, wordLeft, wordRight
        case backspace, delete, deleteOrCancel
        case killStart, killEnd, killWord
        case submit, cancel
    }

    enum Outcome: Sendable, Equatable {
        case submitted(String)
        case cancelled
    }

    var characters: [Character]
    var cursor: Int

    init(_ initial: String) {
        self.characters = Array(initial)
        self.cursor = self.characters.count
    }

    var text: String { String(characters) }

    mutating func apply(_ action: Action) -> Outcome? {
        switch action {
        case .insert(let ch):
            characters.insert(ch, at: cursor)
            cursor += 1
        case .left:
            if cursor > 0 { cursor -= 1 }
        case .right:
            if cursor < characters.count { cursor += 1 }
        case .home:
            cursor = 0
        case .end:
            cursor = characters.count
        case .wordLeft:
            while cursor > 0, characters[cursor - 1].isWhitespace { cursor -= 1 }
            while cursor > 0, !characters[cursor - 1].isWhitespace { cursor -= 1 }
        case .wordRight:
            while cursor < characters.count, characters[cursor].isWhitespace { cursor += 1 }
            while cursor < characters.count, !characters[cursor].isWhitespace { cursor += 1 }
        case .backspace:
            if cursor > 0 {
                cursor -= 1
                characters.remove(at: cursor)
            }
        case .delete:
            if cursor < characters.count { characters.remove(at: cursor) }
        case .deleteOrCancel:
            if characters.isEmpty { return .cancelled }
            if cursor < characters.count { characters.remove(at: cursor) }
        case .killStart:
            characters.removeSubrange(0..<cursor)
            cursor = 0
        case .killEnd:
            characters.removeSubrange(cursor..<characters.count)
        case .killWord:
            let end = cursor
            while cursor > 0, characters[cursor - 1].isWhitespace { cursor -= 1 }
            while cursor > 0, !characters[cursor - 1].isWhitespace { cursor -= 1 }
            characters.removeSubrange(cursor..<end)
        case .submit:
            return .submitted(text)
        case .cancel:
            return .cancelled
        }
        return nil
    }

    /// One-row redraw sequence (`\r\e[2K...`) that keeps the edited slice narrower
    /// than `columns` so the line never wraps onto a second terminal row.
    func render(prompt: String, promptWidth: Int, columns: Int) -> String {
        let budget = columns > promptWidth + 4 ? columns - promptWidth - 2 : Int.max
        var start = 0
        var end = characters.count
        if width(of: 0..<end) > budget {
            start = cursor
            end = cursor
            var used = 0
            while start > 0 {
                let w = charWidth(characters[start - 1])
                if used + w > budget / 2 { break }
                start -= 1
                used += w
            }
            while end < characters.count {
                let w = charWidth(characters[end])
                if used + w > budget { break }
                end += 1
                used += w
            }
            while start > 0 {
                let w = charWidth(characters[start - 1])
                if used + w > budget { break }
                start -= 1
                used += w
            }
        }
        let shown = String(characters[start..<end])
        let afterCols = width(of: cursor..<end)
        let moveLeft = afterCols > 0 ? "\u{1B}[\(afterCols)D" : ""
        return "\r\u{1B}[2K" + prompt + shown + moveLeft
    }

    private func width(of range: Range<Int>) -> Int {
        range.reduce(0) { $0 + charWidth(characters[$1]) }
    }

    private func charWidth(_ ch: Character) -> Int {
        max(1, String(ch).unicodeScalars.reduce(0) { $0 + TerminalUI.columns(of: $1) })
    }
}
