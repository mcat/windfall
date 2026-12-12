// The probe of Evals/experiments/prefix-reuse.md. Made-up requests only; it
// reads no eval file and writes no answer text.
//
//   swiftc -O -parse-as-library probe.swift -o probe
//   ./probe --dry-run            print the plan as JSON Lines; no model call
//   ./probe --live --out FILE    run it; calls the on-device model
import Foundation
import FoundationModels

@Generable
struct CommandDraft {
    @Guide(description: "One zsh command line for macOS. No prose, no backticks, no leading $.")
    var command: String

    @Guide(description: "One short sentence saying what the command does.")
    var explanation: String
}

enum Arm: String, CaseIterable { case none = "A", prewarm = "B", control = "C" }

/// windfall's command role (PromptText.commandRole at 425e115).
let role = """
    You write ONE zsh command for macOS 27 that does what the user asks.
    Rules:
    - Start from the closest example below. Keep its command and flags, and change only names, numbers and paths to fit the request.
    - Use the exact file, folder, branch and host names the user gives. Use names from the listing only when the request names none. If a name is unknown, use a placeholder like <file>.
    - Cover every detail of the request, such as counts, time spans and what to keep.
    - macOS uses BSD userland. Do not use GNU-only flags.
    - Never add sudo unless the example you adapt has it.
    - Give a single command line. Join steps with && or | when needed.
    """

let examples = """
    Examples:
    request: show the five newest photos in the album folder
    command: ls -t album | head -n 5

    request: count how many times gull appears in the birdwatch diary
    command: grep -o -w gull birdwatch.txt | wc -l

    request: put the tide tables into one zip archive
    command: zip -r tides.zip tides

    request: show the recipe cards that mention saffron
    command: grep -l saffron cards/*.txt
    """

let verbs = ["count the lines of", "show the last ten lines of", "sort the lines of", "print the size of", "make a copy of", "number the lines of"]
let things = ["the orchard ledger", "the ferry timetable", "the lantern inventory", "the choir roster", "the kiln logbook"]
/// 30 requests: every verb with every thing.
let requests = things.flatMap { thing in verbs.map { "\($0) \(thing)" } }

let warmups = 3
let pause = Duration.seconds(2)

/// Six letters that no other call has; consecutive numbers are scattered, so tags share no start.
func tag(_ call: Int) -> String {
    // 7_654_321 shares no factor with 26^6, so the map has no collisions.
    var n = (call + 1) * 7_654_321 % 308_915_776
    var letters = ""
    for _ in 0..<6 { letters.append(Character(UnicodeScalar(UInt8(97 + n % 26)))); n /= 26 }
    return letters
}

func instructions(_ tag: String) -> String {
    let names = ["ledger", "timetable", "lantern", "roster", "kiln", "notes", "index", "draft", "archive", "summary", "plan", "budget", "menu", "guide", "survey"]
    return """
        \(role)

        Context:
        cwd: /Users/you/\(tag)/workshop
        git: branch \(tag), clean
        files here: \(names.map { "\(tag)-\($0).txt" }.joined(separator: ", "))
        """
}

struct Call { var item: Int; var arm: Arm; var position: Int; var number: Int }

/// The order of the arms rotates from item to item.
func plan() -> [Call] {
    let arms = Arm.allCases
    var out: [Call] = []
    for item in requests.indices {
        for position in 0..<3 {
            out.append(Call(item: item, arm: arms[(item + position) % 3], position: position, number: warmups + out.count))
        }
    }
    return out
}

struct Record: Codable {
    var item: Int, arm: String, position: Int
    var ttft: Double?, total: Double?
    var inputTokens: Int?, cachedTokens: Int?
    var load1: Double
    var error: String?
}

func load1() -> Double {
    var loads = [Double](repeating: 0, count: 3)
    getloadavg(&loads, 3)
    return loads[0]
}

func seconds(_ d: Duration) -> Double {
    Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
}

func run(_ call: Call) async -> Record {
    var record = Record(item: call.item, arm: call.arm.rawValue, position: call.position, load1: load1())
    let prompt = examples + "\n\nrequest: " + requests[call.item % requests.count]
    let session = LanguageModelSession(model: .default, tools: [], instructions: instructions(tag(call.number)))
    switch call.arm {
    case .none: break
    case .prewarm: session.prewarm(promptPrefix: nil)
    case .control: session.prewarm(promptPrefix: Prompt(prompt))
    }
    try? await Task.sleep(for: pause)
    let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 300)
    let clock = ContinuousClock()
    let start = clock.now
    do {
        for try await _ in session.streamResponse(to: prompt, generating: CommandDraft.self, options: options) where record.ttft == nil {
            record.ttft = seconds(clock.now - start)
        }
        record.total = seconds(clock.now - start)
        record.inputTokens = session.usage.input.totalTokenCount
        record.cachedTokens = session.usage.input.cachedTokenCount
    } catch {
        // The type's name only: a message could hold answer text.
        record.error = String(describing: type(of: error))
    }
    return record
}

@main
struct Probe {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--dry-run"] {
            for c in plan() {
                print("{\"item\":\(c.item),\"arm\":\"\(c.arm.rawValue)\",\"position\":\(c.position),\"tag\":\"\(tag(c.number))\",\"instructionCharacters\":\(instructions(tag(c.number)).count)}")
            }
            return
        }
        guard args.count == 3, args[0] == "--live", args[1] == "--out" else {
            fail("usage: probe --dry-run | probe --live --out FILE", 2)
        }
        guard case .available = SystemLanguageModel.default.availability else { fail("the on-device model is not available", 1) }
        let fd = open(args[2], O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { fail("cannot create \(args[2]); it must not exist yet", 1) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        for n in 0..<warmups { _ = await run(Call(item: n, arm: .none, position: 0, number: n)) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for call in plan() {
            do { try file.write(contentsOf: try encoder.encode(await run(call)) + Data("\n".utf8)) } catch { fail("write failed", 1) }
        }
    }

    static func fail(_ message: String, _ status: Int32) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(status)
    }
}
