import Foundation

/// One line of the optimizer run log. It intentionally has no field for case
/// text, candidate text, requests, references or commands.
struct OptimizerLogEntry: Codable, Sendable {
    var event: String
    var generation: Int?
    var candidateID: String?
    var parentID: String?
    var component: String?
    var componentHashes: [String: String]?
    var changedLines: Int?
    var minibatch: EvalObjective?
    var validation: EvalObjective?
    var accepted: Bool?
    var reason: String?
    var trainCount: Int?
    var validationCount: Int?
    var trainIDsSHA256: String?
    var validationIDsSHA256: String?
    var caseEvaluations: Int?
    var winnerID: String?
    var message: String?

    init(
        event: String,
        generation: Int? = nil,
        candidateID: String? = nil,
        parentID: String? = nil,
        component: String? = nil,
        componentHashes: [String: String]? = nil,
        changedLines: Int? = nil,
        minibatch: EvalObjective? = nil,
        validation: EvalObjective? = nil,
        accepted: Bool? = nil,
        reason: String? = nil,
        trainCount: Int? = nil,
        validationCount: Int? = nil,
        trainIDsSHA256: String? = nil,
        validationIDsSHA256: String? = nil,
        caseEvaluations: Int? = nil,
        winnerID: String? = nil,
        message: String? = nil
    ) {
        self.event = event
        self.generation = generation
        self.candidateID = candidateID
        self.parentID = parentID
        self.component = component
        self.componentHashes = componentHashes
        self.changedLines = changedLines
        self.minibatch = minibatch
        self.validation = validation
        self.accepted = accepted
        self.reason = reason
        self.trainCount = trainCount
        self.validationCount = validationCount
        self.trainIDsSHA256 = trainIDsSHA256
        self.validationIDsSHA256 = validationIDsSHA256
        self.caseEvaluations = caseEvaluations
        self.winnerID = winnerID
        self.message = message
    }
}

struct OptimizerRunLog: Sendable {
    var url: URL

    func append(_ entry: OptimizerLogEntry) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data: Data
        do {
            data = try encoder.encode(entry)
        } catch {
            throw OptimizerError.message("cannot encode run log entry: \(error.localizedDescription)")
        }
        data.append(UInt8(ascii: "\n"))
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: url, options: .atomic)
            }
        } catch {
            throw OptimizerError.message("cannot write run log: \(error.localizedDescription)")
        }
    }
}