import Foundation
import WindfallKit
import WindfallRecall

/// How many candidates were left after one filter step.
public struct TldrStepCount: Codable, Sendable, Equatable {
    public var step: String
    public var rule: String
    public var survivors: Int
    public var dropped: Int
}

/// One candidate a lint or risk step dropped, with the message that decided it.
/// Contamination drops are counted only, so the report never points at an eval case.
public struct TldrDrop: Codable, Sendable, Equatable {
    public var step: String
    public var source: String
    public var command: String
    public var message: String
}

/// What `TldrImport.filter` did, step by step.
public struct TldrFilterResult: Codable, Sendable, Equatable {
    /// Candidates read from the converter.
    public var candidates: Int
    public var steps: [TldrStepCount] = []
    /// Every lint and risk drop.
    public var drops: [TldrDrop] = []
    /// Records dropped by the contamination step, by the first gate that named them.
    public var contaminationDrops: [String: Int] = [:]
    public var contaminationRounds = 0
    /// Failing contamination cases that no imported recipe explains after the last round.
    public var unexplained = 0
    /// Whether every contamination gate passes with the kept records included.
    public var contaminationGatesPass = true
    /// Kept records by risk level and by pages folder (`osx`, `common`).
    public var risk: [String: Int] = [:]
    public var platforms: [String: Int] = [:]

    public init(candidates: Int) {
        self.candidates = candidates
    }

    /// Survivors after the last recorded step, or the candidate count before any.
    public var survivors: Int { steps.last?.survivors ?? candidates }

    mutating func record(_ step: TldrImport.Step, survivors: Int) {
        steps.append(TldrStepCount(step: step.rawValue, rule: step.rule, survivors: survivors,
                                   dropped: self.survivors - survivors))
    }

    mutating func drop(_ step: TldrImport.Step, _ candidate: TldrCandidate, message: String) {
        drops.append(TldrDrop(step: step.rawValue, source: candidate.source, command: candidate.command, message: message))
    }

    mutating func countKept(_ records: [TldrLibrary.Record]) {
        for record in records {
            risk[record.risk.rawValue, default: 0] += 1
            platforms[String(record.page.split(separator: "/").first ?? "other"), default: 0] += 1
        }
    }
}
