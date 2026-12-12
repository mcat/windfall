import Foundation

/// Deterministic checks a child must pass before it is evaluated.
public enum OptimizerGuards {
    /// Added plus removed lines across the edited component.
    public static let maxChangedLines = 8
    /// Consecutive words that must not be copied from an open dev reference.
    public static let ngramSize = 8

    /// A simple line diff: common prefix and suffix lines are unchanged, the
    /// rest is one removal plus one addition per replaced line.
    public static func changedLines(from old: String, to new: String) -> Int {
        let o = old.isEmpty ? [] : old.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let n = new.isEmpty ? [] : new.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var prefix = 0
        while prefix < o.count, prefix < n.count, o[prefix] == n[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < o.count - prefix, suffix < n.count - prefix,
              o[o.count - 1 - suffix] == n[n.count - 1 - suffix] {
            suffix += 1
        }
        return (o.count - prefix - suffix) + (n.count - prefix - suffix)
    }

    /// Lowercased alphanumeric word n-grams.
    public static func wordNGrams(_ text: String, n: Int = ngramSize) -> Set<String> {
        guard n > 0 else { return [] }
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard words.count >= n else { return [] }
        var out: Set<String> = []
        out.reserveCapacity(words.count - n + 1)
        for start in 0...(words.count - n) {
            out.insert(words[start..<(start + n)].joined(separator: " "))
        }
        return out
    }

    /// True when any component shares an n-gram with any open dev reference.
    public static func hasReferenceOverlap(texts: [String], references: [String], n: Int = ngramSize) -> Bool {
        let referenceGrams = Set(references.flatMap { wordNGrams($0, n: n) })
        guard !referenceGrams.isEmpty else { return false }
        for text in texts {
            for gram in wordNGrams(text, n: n) where referenceGrams.contains(gram) { return true }
        }
        return false
    }

    /// Reasons the child is rejected; empty means it may be evaluated.
    public static func rejectionReasons(
        parent: OptimizerCandidate,
        child: OptimizerCandidate,
        references: [String]
    ) -> [String] {
        var reasons: [String] = []
        var changed: [OptimizerComponent] = []
        for component in OptimizerComponent.allCases {
            let old = (try? parent.components.text(for: component)) ?? ""
            let new = (try? child.components.text(for: component)) ?? ""
            if old != new { changed.append(component) }
        }
        if changed.count != 1 {
            reasons.append("edits \(changed.count) components, not one")
        }
        for component in changed {
            let old = (try? parent.components.text(for: component)) ?? ""
            let new = (try? child.components.text(for: component)) ?? ""
            if new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                reasons.append("\(component.rawValue) is empty")
            }
            let lines = changedLines(from: old, to: new)
            if lines > maxChangedLines {
                reasons.append("\(component.rawValue) changes \(lines) lines, over the cap of \(maxChangedLines)")
            }
        }
        let texts = (try? child.components.allTexts()) ?? []
        if !texts.isEmpty, hasReferenceOverlap(texts: texts, references: references) {
            reasons.append("an 8-word shingle matches an open dev reference")
        }
        return reasons
    }
}