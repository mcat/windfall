import Foundation
import WindfallModel

/// `windfall-lab --model DIR tokens TRACE`: counts the prompts of a trace
/// with the stand-in's tokenizer and sets them beside the counts the trace
/// recorded. On a trace from an AFM run that shows how far the stand-in's
/// token counts, and so its prompt budget, are from AFM's.
enum LabTokens {
    struct Request: Equatable {
        var trace: String?
    }

    /// A request when the first word is `tokens`.
    static func parse(_ arguments: [String]) -> Request? {
        guard arguments.first == "tokens" else { return nil }
        return Request(trace: arguments.count == 2 ? arguments[1] : nil)
    }

    /// One prompt, counted both ways.
    struct Row: Equatable {
        var caseID: String
        var recorded: Int
        var standIn: Int

        /// The stand-in's count over the recorded one.
        var ratio: Double { recorded > 0 ? Double(standIn) / Double(recorded) : 0 }
    }

    static func run(_ request: Request, local: LocalModel) async -> Int32 {
        guard let path = request.trace else {
            Output.err("windfall-lab: usage: windfall-lab --model DIR tokens TRACE.jsonl\n")
            return 2
        }
        let records: [AttemptRecord]
        do {
            records = try load(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        } catch {
            Output.err("windfall-lab: \(error.localizedDescription)\n")
            return 1
        }
        var rows: [Row] = []
        var generators: Set<String> = []
        for record in records where record.run == 0 && record.attempt == 1 {
            guard let instructions = record.instructions, let prompt = record.prompt, let recorded = record.tokenCount else { continue }
            generators.insert(record.generator)
            let count = (try? await local.counter.tokenCount(instructions + "\n\n" + prompt)) ?? 0
            rows.append(Row(caseID: record.caseID, recorded: recorded, standIn: count))
        }
        guard !rows.isEmpty else {
            Output.err("windfall-lab: \(path) has no first attempts with a prompt and a token count\n")
            return 1
        }
        Output.out(report(rows, generators: generators.sorted(), standIn: local.identity.variant,
                          budget: PromptBudget.forContextSize(local.contextSize)))
        return 0
    }

    static func load(_ url: URL) throws -> [AttemptRecord] {
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw ArgumentError("cannot read \(url.path): \(error.localizedDescription)")
        }
        let decoder = JSONDecoder()
        return try text.split(separator: "\n").enumerated().map { index, line in
            do {
                return try decoder.decode(AttemptRecord.self, from: Data(line.utf8))
            } catch {
                throw ArgumentError("\(url.lastPathComponent) line \(index + 1) is not a trace record: \(error.localizedDescription)")
            }
        }
    }

    /// A per-case table and a summary.
    static func report(_ rows: [Row], generators: [String], standIn: String, budget: Int) -> String {
        let ratios = rows.map(\.ratio).sorted()
        let mean = ratios.reduce(0, +) / Double(ratios.count)
        let meanError = rows.map { abs($0.ratio - 1) }.reduce(0, +) / Double(rows.count)
        let recordedMean = Double(rows.map(\.recorded).reduce(0, +)) / Double(rows.count)
        let standInMean = Double(rows.map(\.standIn).reduce(0, +)) / Double(rows.count)
        var lines = ["case  recorded  \(standIn)  ratio"]
        for row in rows {
            lines.append("\(row.caseID)  \(row.recorded)  \(row.standIn)  " + String(format: "%.3f", row.ratio))
        }
        lines.append("")
        lines.append("prompts: \(rows.count) first attempts of run 0, recorded by \(generators.joined(separator: ", "))")
        lines.append("mean tokens: recorded " + String(format: "%.0f", recordedMean) + ", \(standIn) " + String(format: "%.0f", standInMean))
        lines.append("ratio \(standIn)/recorded: " + String(format: "mean %.3f, min %.3f, median %.3f, max %.3f; mean absolute error %.1f%%",
                                                             mean, ratios.first ?? 0, ratios[ratios.count / 2], ratios.last ?? 0, meanError * 100))
        lines.append("over the \(budget)-token budget: recorded \(rows.filter { $0.recorded > budget }.count), "
            + "\(standIn) \(rows.filter { $0.standIn > budget }.count)")
        return lines.joined(separator: "\n") + "\n"
    }
}
