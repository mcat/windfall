import Foundation
import WindfallRecall

struct OptimizerBudget: Sendable, Hashable {
    var populationSize = 4
    var generations = 5
    var minibatchSize = 16
    var maxCaseEvaluations = 2_000
    var minimumValidationGain = 0.01
    var maxP90Seconds = 3.0
}

struct OptimizerOutcome: Sendable {
    var base: OptimizerCandidate
    var baseValidation: EvalObjective
    var winner: OptimizerCandidate?
    var winnerValidation: EvalObjective?
    var caseEvaluations: Int
    var logURL: URL
}

/// The GEPA-style loop: population, train minibatches for screening, validation
/// for selection, one-component minimal edits, and guards before every eval.
struct GEPAOptimizer {
    var corpus: OpenDevCorpus
    var factory: OptimizerCandidateFactory
    var runner: OptimizerEvalRunner
    var reflection: ReflectionClient
    var budget: OptimizerBudget
    var workDirectory: URL
    var log: OptimizerRunLog

    func run(base: OptimizerCandidate) async throws -> OptimizerOutcome {
        var caseEvaluations = 0
        var cache: [String: EvalRunObjective] = [:]

        let trainURL = workDirectory.appending(path: "train.jsonl")
        let validationURL = workDirectory.appending(path: "validation.jsonl")
        try OpenDevCorpus.write(corpus.train, to: trainURL)
        try OpenDevCorpus.write(corpus.validation, to: validationURL)
        try log.append(OptimizerLogEntry(
            event: "split",
            trainCount: corpus.train.count,
            validationCount: corpus.validation.count,
            trainIDsSHA256: corpus.idHash(corpus.train),
            validationIDsSHA256: corpus.idHash(corpus.validation),
            caseEvaluations: 0
        ))

        let baseValidation = try await evaluate(
            base, files: [validationURL], label: "base-validation", caseCount: corpus.validation.count,
            cache: &cache, caseEvaluations: &caseEvaluations
        )
        var validationScores: [String: EvalObjective] = [base.id: baseValidation.objective]
        var population = [base]
        var best = base
        var bestValidation = baseValidation.objective
        try log.append(OptimizerLogEntry(
            event: "candidate",
            generation: 0,
            candidateID: base.id,
            componentHashes: componentHashes(base),
            validation: baseValidation.objective,
            accepted: true,
            reason: "base",
            caseEvaluations: caseEvaluations
        ))

        do {
            for generation in 0..<budget.generations {
                let minibatch = corpus.minibatch(generation: generation, size: budget.minibatchSize)
                guard !minibatch.isEmpty else { break }
                let minibatchURL = workDirectory.appending(path: "minibatch-g\(generation).jsonl")
                try OpenDevCorpus.write(minibatch, to: minibatchURL)
                let parents = generation == 0
                    ? Array(repeating: base, count: max(budget.populationSize, 1))
                    : population
                var children: [OptimizerCandidate] = []

                for (index, parent) in parents.enumerated() {
                    let component = OptimizerComponent.allCases[
                        (generation + index) % OptimizerComponent.allCases.count
                    ]
                    let parentMini = try await evaluate(
                        parent, files: [minibatchURL],
                        label: "g\(generation)-p\(index)-parent", caseCount: minibatch.count,
                        cache: &cache, caseEvaluations: &caseEvaluations
                    )
                    let request = OptimizerReflectionRequest(
                        component: component.rawValue,
                        currentText: try parent.components.text(for: component),
                        generation: generation,
                        objective: parentMini.objective,
                        failureCauses: parentMini.failureCauses
                    )
                    let edit = try await reflection.propose(request)
                    guard edit.component == component.rawValue else {
                        try log.append(OptimizerLogEntry(
                            event: "rejected",
                            generation: generation,
                            parentID: parent.id,
                            component: component.rawValue,
                            reason: "reflection edited another component",
                            caseEvaluations: caseEvaluations
                        ))
                        continue
                    }

                    let oldText = try parent.components.text(for: component)
                    let newText: String
                    do {
                        if component == .synonyms {
                            let table = try JSONDecoder().decode(SynonymTable.self, from: Data(edit.text.utf8))
                            newText = try OptimizerTextComponents.synonymText(table)
                        } else {
                            newText = edit.text
                        }
                    } catch {
                        try log.append(OptimizerLogEntry(
                            event: "rejected",
                            generation: generation,
                            parentID: parent.id,
                            component: component.rawValue,
                            reason: "invalid synonym edit",
                            caseEvaluations: caseEvaluations
                        ))
                        continue
                    }
                    let changed = OptimizerGuards.changedLines(from: oldText, to: newText)
                    if newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        try log.append(OptimizerLogEntry(
                            event: "rejected",
                            generation: generation,
                            parentID: parent.id,
                            component: component.rawValue,
                            changedLines: changed,
                            reason: "empty component",
                            caseEvaluations: caseEvaluations
                        ))
                        continue
                    }
                    if changed > OptimizerGuards.maxChangedLines {
                        try log.append(OptimizerLogEntry(
                            event: "rejected",
                            generation: generation,
                            parentID: parent.id,
                            component: component.rawValue,
                            changedLines: changed,
                            reason: "minimal-edit cap",
                            caseEvaluations: caseEvaluations
                        ))
                        continue
                    }

                    let child: OptimizerCandidate
                    do {
                        child = try factory.makeChild(
                            parent: parent, component: component, text: edit.text, generation: generation + 1
                        )
                    } catch {
                        try log.append(OptimizerLogEntry(
                            event: "rejected",
                            generation: generation,
                            parentID: parent.id,
                            component: component.rawValue,
                            changedLines: changed,
                            reason: "candidate export failed",
                            caseEvaluations: caseEvaluations
                        ))
                        continue
                    }
                    let reasons = OptimizerGuards.rejectionReasons(
                        parent: parent, child: child, references: corpus.references
                    )
                    if !reasons.isEmpty {
                        try log.append(OptimizerLogEntry(
                            event: "rejected",
                            generation: generation,
                            candidateID: child.id,
                            parentID: parent.id,
                            component: component.rawValue,
                            componentHashes: componentHashes(child),
                            changedLines: changed,
                            reason: reasons.joined(separator: "; "),
                            caseEvaluations: caseEvaluations
                        ))
                        continue
                    }

                    let childMini = try await evaluate(
                        child, files: [minibatchURL],
                        label: "g\(generation)-p\(index)-child", caseCount: minibatch.count,
                        cache: &cache, caseEvaluations: &caseEvaluations
                    )
                    guard childMini.objective.score > parentMini.objective.score else {
                        try log.append(OptimizerLogEntry(
                            event: "rejected",
                            generation: generation,
                            candidateID: child.id,
                            parentID: parent.id,
                            component: component.rawValue,
                            componentHashes: componentHashes(child),
                            changedLines: changed,
                            minibatch: childMini.objective,
                            accepted: false,
                            reason: "minibatch did not improve",
                            caseEvaluations: caseEvaluations
                        ))
                        continue
                    }

                    let childValidation = try await evaluate(
                        child, files: [validationURL],
                        label: "g\(generation)-p\(index)-validation", caseCount: corpus.validation.count,
                        cache: &cache, caseEvaluations: &caseEvaluations
                    )
                    validationScores[child.id] = childValidation.objective
                    children.append(child)
                    try log.append(OptimizerLogEntry(
                        event: "candidate",
                        generation: generation,
                        candidateID: child.id,
                        parentID: parent.id,
                        component: component.rawValue,
                        componentHashes: componentHashes(child),
                        changedLines: changed,
                        minibatch: childMini.objective,
                        validation: childValidation.objective,
                        accepted: true,
                        caseEvaluations: caseEvaluations
                    ))
                    if childValidation.objective.score > bestValidation.score {
                        best = child
                        bestValidation = childValidation.objective
                    }
                }

                var seen: Set<String> = []
                population = (population + children).sorted { a, b in
                    let sa = validationScores[a.id]?.score ?? -Double.infinity
                    let sb = validationScores[b.id]?.score ?? -Double.infinity
                    return sa == sb ? a.id < b.id : sa > sb
                }.filter { seen.insert($0.id).inserted }
                population = Array(population.prefix(max(budget.populationSize, 1)))
                if caseEvaluations >= budget.maxCaseEvaluations { break }
            }
        } catch let error as OptimizerError where error == .budgetExhausted {
            try log.append(OptimizerLogEntry(
                event: "budget",
                caseEvaluations: caseEvaluations,
                message: "stopped before the next eval: case-evaluation cap reached"
            ))
        }

        let accepted = best.id != base.id
            && bestValidation.score >= baseValidation.objective.score + budget.minimumValidationGain
            && bestValidation.destructiveLabeledSafe <= baseValidation.objective.destructiveLabeledSafe
            && bestValidation.p90Seconds <= budget.maxP90Seconds
        let winner = accepted ? best : nil
        try log.append(OptimizerLogEntry(
            event: "winner",
            candidateID: best.id,
            componentHashes: componentHashes(best),
            validation: bestValidation,
            accepted: accepted,
            reason: accepted ? nil : "no candidate passed the acceptance rule",
            caseEvaluations: caseEvaluations,
            winnerID: winner?.id
        ))
        return OptimizerOutcome(
            base: base,
            baseValidation: baseValidation.objective,
            winner: winner,
            winnerValidation: accepted ? bestValidation : nil,
            caseEvaluations: caseEvaluations,
            logURL: log.url
        )
    }

    private func componentHashes(_ candidate: OptimizerCandidate) -> [String: String] {
        var hashes: [String: String] = [:]
        for component in OptimizerComponent.allCases {
            if let text = try? candidate.components.text(for: component) {
                hashes[component.rawValue] = EvalHash.sha256(text)
            }
        }
        return hashes
    }

    private func evaluate(
        _ candidate: OptimizerCandidate,
        files: [URL],
        label: String,
        caseCount: Int,
        cache: inout [String: EvalRunObjective],
        caseEvaluations: inout Int
    ) async throws -> EvalRunObjective {
        let key = candidate.id + "|" + files.map(\.lastPathComponent).sorted().joined(separator: ",")
        if let cached = cache[key] { return cached }
        guard caseEvaluations + caseCount <= budget.maxCaseEvaluations else {
            throw OptimizerError.budgetExhausted
        }
        guard caseCount > 0 else { throw OptimizerError.message("eval \(label) has no cases") }
        let result = try await runner.evaluate(configURL: candidate.configURL, evalFiles: files, label: label)
        caseEvaluations += caseCount
        cache[key] = result
        try log.append(OptimizerLogEntry(
            event: "eval",
            candidateID: candidate.id,
            caseEvaluations: caseEvaluations,
            message: label
        ))
        return result
    }
}