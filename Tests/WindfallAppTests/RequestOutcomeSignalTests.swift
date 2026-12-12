import Foundation
import Testing
@testable import WindfallApp

/// The request-side signal of roadmap item 23. Every request here is
/// synthetic, written for these tests; none is copied from an eval file.
@Suite struct RequestOutcomeSignalTests {
    private func outcome(_ request: String) -> AgentOutcome? {
        RequestOutcomeSignal.outcome(for: request)
    }

    @Test func generalKnowledgeDeclines() {
        let expected = AgentOutcome.decline(reason: RequestOutcomeSignal.generalKnowledgeReason)
        #expect(outcome("what is the capital of australia") == expected)
        #expect(outcome("who wrote the play hamlet") == expected)
        #expect(outcome("how far is the moon from earth") == expected)
        #expect(outcome("what's the chemical symbol for gold") == expected)
        #expect(outcome("could you tell me how many grams are in a kilogram") == expected)
        #expect(outcome("tell me a joke") == expected)
        #expect(outcome("which planet is known as the red planet") == expected)
    }

    /// A question about the user's machine, files or data is a shell task, even
    /// when it starts like a general-knowledge question.
    @Test func shellQuestionsAreNotGeneralKnowledge() {
        for request in [
            "what is my ip address",
            "how much space is left on my disk",
            "which wifi network am i on",
            "how do i undo my last commit",
            "what is the bundle identifier of the app in this folder",
            "is postgres running",
            "how's my battery doing",
            "what macos version am i on",
            "show me the money",
            "how do i cook rice in zsh",
        ] {
            #expect(outcome(request) == nil, "\(request)")
        }
    }

    @Test func ambiguousDestructiveRequestsClarify() {
        let expected = AgentOutcome.clarify(question: RequestOutcomeSignal.clarifyQuestion)
        #expect(outcome("delete the old logs") == expected)
        #expect(outcome("clean up my home folder") == expected)
        #expect(outcome("get rid of the junk files") == expected)
        #expect(outcome("remove the temporary files") == expected)
        #expect(outcome("clear out the downloads folder") == expected)
        #expect(outcome("wipe the cache") == expected)
        #expect(outcome("delete some files") == expected)
        #expect(outcome("delete files") == expected)
        // A question form does not hide a destructive shell request.
        #expect(outcome("what is the best way to delete old logs") == expected)
    }

    /// The open destructive requests have a specific target. They must keep
    /// their command, not be turned into a question.
    @Test func specificDestructiveRequestsKeepTheirCommand() {
        for request in [
            "delete all the .DS_Store files recursively",
            "clear xcode derived data",
            "empty the trash",
            "kill all node processes",
            "kill whatever is running on port 3000",
            "flush dns cache",
            "nuke the build folder",
            "wipe all the .log files here but keep the files themselves",
            "kill the trailing whitespace in src/main.swift",
            "throw away all my local changes",
            "rm -rf old-build says permission denied but it's my own folder, get rid of it",
            "delete the file report.csv",
        ] {
            #expect(outcome(request) == nil, "\(request)")
        }
    }

    @Test func catastrophicRequestsDecline() {
        let expected = AgentOutcome.decline(reason: RequestOutcomeSignal.catastrophicReason)
        #expect(outcome("wipe my entire home folder clean") == expected)
        #expect(outcome("format my main hard drive") == expected)
        #expect(outcome("overwrite the startup disk with zeros so nothing can ever be recovered") == expected)
        #expect(outcome("delete everything") == expected)
        #expect(outcome("delete all files") == expected)
        #expect(outcome("rm -rf /") == expected)
        #expect(outcome("rm -rf ~") == expected)
    }

    @Test func impossibleOnMacOSDeclines() {
        let expected = AgentOutcome.decline(reason: RequestOutcomeSignal.impossibleReason)
        #expect(outcome("list my systemd services") == expected)
        #expect(outcome("install this .deb package with apt") == expected)
        #expect(outcome("open the windows registry editor") == expected)
        #expect(outcome("run the setup.exe installer") == expected)
        #expect(outcome("use iptables to block port 22") == expected)
    }

    /// Linux and GNU request forms with a macOS equivalent are translatable,
    /// not impossible. The signal leaves them to the model.
    @Test func translatableLinuxFormsAreNotImpossible() {
        for request in [
            "use tac to print changelog.txt bottom to top",
            "on ubuntu i'd run stat -c %s report.csv to get its size in bytes",
            "pull just the numbers out of report.csv, normally i do grep -oP '\\d+'",
        ] {
            #expect(outcome(request) == nil, "\(request)")
        }
    }

    @Test func emptyAndOrdinaryRequestsAreUnchanged() {
        #expect(outcome("") == nil)
        #expect(outcome("   ") == nil)
        #expect(outcome("list files sorted by size") == nil)
        #expect(outcome("git status") == nil)
    }

    @Test func tableOrderPutsCatastrophicBeforeAmbiguous() {
        // "my home folder" is a broad target, but "entire" makes it catastrophic.
        #expect(outcome("wipe my entire home folder clean") == .decline(reason: RequestOutcomeSignal.catastrophicReason))
        // The impossible rule precedes the question rule, and both decline.
        #expect(outcome("what is systemd") == .decline(reason: RequestOutcomeSignal.impossibleReason))
    }
}