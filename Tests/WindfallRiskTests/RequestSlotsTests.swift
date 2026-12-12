import Foundation
import Testing
import WindfallKit

/// Slot extraction (roadmap item 17, `RequestSlots`). The requests here are
/// written for the tests, not taken from any eval case.
@Suite struct RequestSlotsTests {
    static func kinds(_ request: String) -> [RequestSlot.Kind] {
        RequestSlots.extract(request).map(\.kind)
    }

    static func texts(_ request: String) -> [String] {
        RequestSlots.extract(request).map(\.text)
    }

    // MARK: - Time spans

    @Test(arguments: [
        ("logs touched in the past 48 hours", 172_800.0),
        ("backups from a 30-day window", 2_592_000),
        ("pause for 90 secs", 90),
        ("charge for half an hour", 1_800),
        ("keep the screen on for an hour", 3_600),
        ("photos from the last week", 604_800),
        ("downloads from the past month", 2_592_000),
        ("anything newer than 6h", 21_600),
        ("reports older than two weeks", 1_209_600),
        ("cache older than 1.5 days", 129_600),
    ])
    func durations(_ request: String, _ seconds: Double) {
        #expect(Self.kinds(request).contains(.duration(seconds: seconds)), "\(request)")
    }

    @Test func aBeforeAPluralIsNotOne() {
        #expect(!Self.kinds("give it a few minutes").contains { if case .duration = $0 { true } else { false } })
    }

    // MARK: - Sizes

    @Test(arguments: [
        ("videos bigger than 700MB", 700.0, 2),
        ("disk images over 4 GB", 4, 3),
        ("thumbnails under 50 kb", 50, 1),
        ("archives over 2G", 2, 3),
        ("movies over 1.5 gigabytes", 1.5, 3),
        ("folders over a gig", 1, 3),
        ("chunks of 250M", 250, 2),
    ])
    func sizes(_ request: String, _ value: Double, _ power: Int) {
        #expect(Self.kinds(request).contains(.size(value: value, power: power)), "\(request)")
    }

    @Test func gluedLowercaseMIsLeftOut() {
        #expect(Self.kinds("run it every 5m").isEmpty)
    }

    // MARK: - Counts

    @Test(arguments: [
        ("show the top 7 hosts in the log", 7),
        ("print the first 25 lines of notes", 25),
        ("tail the last 40 entries", 40),
        ("the 4 largest videos", 4),
        ("list the 6 most recent screenshots", 6),
        ("ping the router 3 times", 3),
        ("top ten talkers", 10),
    ])
    func counts(_ request: String, _ n: Int) {
        #expect(Self.kinds(request).contains(.count(n)), "\(request)")
    }

    @Test(arguments: [
        "copy 3 files to the backup drive",
        "open the last one",
        "what is listening on port 8080",
        "install python 3",
        "kill pid 4242",
        "show the last commit",
    ])
    func noCount(_ request: String) {
        #expect(!Self.kinds(request).contains { if case .count = $0 { true } else { false } }, "\(request)")
    }

    @Test func aTimeSpanIsNotAlsoACount() {
        #expect(Self.kinds("files from the last 12 hours") == [.duration(seconds: 43_200)])
    }

    // MARK: - Extensions

    @Test(arguments: [
        ("remove every .bak in here", "bak"),
        ("search *.swift for TODO", "swift"),
        ("merge the csv files", "csv"),
        ("count my python scripts", "py"),
        ("convert every pdf to text", "pdf"),
        ("resize all the pngs", "png"),
        ("lint the yaml files", "yaml"),
        ("unpack the .tar.gz", "tar.gz"),
    ])
    func extensions(_ request: String, _ ext: String) {
        #expect(Self.kinds(request).contains(.fileExtension(ext)), "\(request)")
    }

    @Test(arguments: ["install node.js", "open notes.txt", "ping example.com", "only show json output"])
    func noExtension(_ request: String) {
        #expect(!Self.kinds(request).contains { if case .fileExtension = $0 { true } else { false } }, "\(request)")
    }

    // MARK: - Orders

    @Test(arguments: [
        ("open the newest screenshot", RequestSlot.Order.newest),
        ("which download is the oldest", .oldest),
        ("list the recently modified files", .newest),
        ("the heaviest folders in Library", .largest),
        ("what uses the most memory", .largest),
        ("the tiniest images", .smallest),
        ("list photos sorted by size", .bySize),
        ("list logs ordered by date", .byTime),
        ("print the names in descending order", .descending),
        ("show them in reverse order", .reverse),
    ])
    func orders(_ request: String, _ order: RequestSlot.Order) {
        #expect(Self.kinds(request).contains(.order(order)), "\(request)")
    }

    @Test(arguments: [
        "update to the latest version of git",
        "make the smallest possible archive",
        "reverse lookup for this address",
        "undo the last commit",
        "compress at the highest compression level",
    ])
    func noOrder(_ request: String) {
        #expect(!Self.kinds(request).contains { if case .order = $0 { true } else { false } }, "\(request)")
    }

    // MARK: - Prompt line

    @Test func promptLineKeepsTheRequestsWords() {
        let slots = RequestSlots.extract("Show the 3 biggest .MOV files from the past 2 weeks")
        #expect(RequestSlots.promptLine(slots) == "Details to keep: 2 weeks, 3 biggest, .MOV, biggest")
        #expect(slots.contains { $0.kind == .fileExtension("mov") })
        #expect(RequestSlots.promptLine([]) == nil)
    }

    @Test func timeSpansAndSizesKeepRequestOrder() {
        #expect(Self.texts("over 2G and older than 3 weeks or 1 day") == ["2 gb", "3 weeks", "1 day"])
    }

    /// A capital M is a size and reads as "mb"; a lowercase one is left out.
    @Test func capitalSizeLettersAreSpelledOut() {
        #expect(Self.texts("logs over 100M") == ["100 mb"])
        #expect(Self.kinds("a 4K monitor") == [])
    }

    @Test func eachValueOnce() {
        #expect(Self.kinds("top 5, the top 5 again") == [.count(5)])
    }

    @Test func nonASCIITextKeepsRangesValid() {
        #expect(Self.texts("café logs from the past 3 days, top 2 ✓") == ["3 days", "top 2"])
    }
}
