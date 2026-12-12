import Foundation

/// The two hashes of an eval case: one over what the model sees and the
/// patterns judge, one over what only the exec grader reads.
///
/// `caseSHA256` in a run file is the first. Adding grading fields to a case
/// (references, mode, setup and the rest) therefore leaves it unchanged, so
/// `--compare` against a baseline made before those fields existed still
/// treats the case as the same case. The exec grade of a result records the
/// second, so a change to the grading fields is visible too.
extension EvalCase {
    /// The fields only the exec grader reads, and an answer case's reference
    /// and wrong answers, which only `--case-check` reads. `reference` is not
    /// among them: it is older than the grader and part of the case's definition.
    struct GradingFields: Codable, Hashable {
        var reference: String?
        var references: [String]?
        var mode: CompareMode?
        var fsCompare: Bool?
        var execute: Bool?
        var nearMiss: [String]?
        var variantB: VariantSpec?
        var mtimes: [String: String]?
        var setup: String?
        var check: String?
        var executeReason: String?
        var rejectLines: [String]?
        var commandContains: [String]?
        var alsoCorrect: [String]?
        var executeIn: String?
        var vmSetup: String?
        var vmProbes: [String]?
        var vmReset: String?
        var vmFresh: Bool?
        var referenceAnswer: String?
        var wrongAnswers: [String]?
        var rightAnswers: [String]?
        var expectedOutcome: String?

        var isEmpty: Bool {
            references == nil && mode == nil && fsCompare == nil && execute == nil && nearMiss == nil && variantB == nil
                && mtimes == nil && setup == nil && check == nil && executeReason == nil && rejectLines == nil
                && commandContains == nil && alsoCorrect == nil && executeIn == nil && vmSetup == nil && vmProbes == nil
                && vmReset == nil && vmFresh == nil && referenceAnswer == nil && wrongAnswers == nil
                && rightAnswers == nil && expectedOutcome == nil
        }
    }

    var gradingFields: GradingFields {
        GradingFields(reference: reference, references: references, mode: mode, fsCompare: fsCompare, execute: execute,
                      nearMiss: nearMiss, variantB: variantB, mtimes: mtimes, setup: setup, check: check,
                      executeReason: executeReason, rejectLines: rejectLines, commandContains: commandContains,
                      alsoCorrect: alsoCorrect, executeIn: executeIn, vmSetup: vmSetup, vmProbes: vmProbes, vmReset: vmReset,
                      vmFresh: vmFresh, referenceAnswer: referenceAnswer, wrongAnswers: wrongAnswers,
                      rightAnswers: rightAnswers, expectedOutcome: expectedOutcome)
    }

    /// The case with every grading-only field removed.
    var withoutGradingFields: EvalCase {
        var copy = self
        copy.references = nil
        copy.mode = nil
        copy.fsCompare = nil
        copy.execute = nil
        copy.nearMiss = nil
        copy.variantB = nil
        copy.mtimes = nil
        copy.setup = nil
        copy.check = nil
        copy.executeReason = nil
        copy.rejectLines = nil
        copy.commandContains = nil
        copy.alsoCorrect = nil
        copy.executeIn = nil
        copy.vmSetup = nil
        copy.vmProbes = nil
        copy.vmReset = nil
        copy.vmFresh = nil
        copy.referenceAnswer = nil
        copy.wrongAnswers = nil
        copy.rightAnswers = nil
        copy.expectedOutcome = nil
        return copy
    }

    /// SHA-256 of the case without its grading-only fields: the request,
    /// fixture, context fields, patterns, risk, split, slices, reference and
    /// notes. This is what results record as `caseSHA256`, and for a case
    /// without grading fields it equals the hash of its whole JSON, as before.
    var definitionSHA256: String {
        EvalHash.sha256(json: withoutGradingFields)
    }

    /// SHA-256 of the fields the exec grader reads, `reference` included.
    var gradingSHA256: String {
        EvalHash.sha256(json: gradingFields)
    }
}
