import Darwin

/// Finds `ShellMark`s in a stream of terminal output, chunk by chunk.
///
/// It never changes what reaches the terminal: `windfall shell` writes each
/// chunk out first and parses it after. The parser only tells the recorder
/// which bytes are output and where the marks are. A mark may be split across
/// reads at any byte; the parser keeps the unfinished part until the next one.
///
/// OSC sequences end at BEL or ST (`ESC \`). As in terminals, any other ESC
/// also ends one and starts a new sequence, so `ESC ] 133;C ESC ] 133;D;0 BEL`
/// yields both marks. CAN and SUB abort a sequence. A payload longer than
/// `maxPayload`, such as an inline image, is not a mark: it is passed on as
/// output without being buffered.
public struct MarkParser: Sendable {
    /// Longest OSC payload kept for inspection. windfall's command-line mark
    /// can be long, so this is generous; image escapes are far longer.
    public static let maxPayload = 64 * 1024

    enum State: Sendable {
        case ground
        /// After ESC.
        case escape
        /// Inside `ESC ]`, keeping the payload.
        case osc
        /// After ESC inside an OSC.
        case oscEscape
        /// Inside an OSC too long to be a mark: bytes go out as output.
        case oscOverflow
        /// After ESC inside such an OSC.
        case oscOverflowEscape
    }

    /// The session's token: marks without it are passed on as output. Nil accepts every mark.
    let token: String?

    var state = State.ground
    /// Bytes of a sequence whose meaning is not known yet, from its ESC on.
    var pending: [UInt8] = []
    /// The OSC payload so far.
    var payload: [UInt8] = []

    public init(token: String? = nil) {
        self.token = token
    }

    /// One piece of parsed output: bytes the command printed, or a mark.
    public enum Segment: Sendable, Hashable {
        case output([UInt8])
        case mark(ShellMark)
    }

    /// Parses `bytes` and returns its segments, adjacent output merged. For tests and small inputs.
    public mutating func feed(_ bytes: [UInt8]) -> [Segment] {
        var segments: [Segment] = []
        bytes.withUnsafeBufferPointer { buffer in
            feed(buffer, output: { piece in
                if case .output(let previous)? = segments.last {
                    segments[segments.count - 1] = .output(previous + piece)
                } else {
                    segments.append(.output(Array(piece)))
                }
            }, mark: { segments.append(.mark($0)) })
        }
        return segments
    }

    /// Parses one chunk. `output` gets the bytes that are not part of a mark,
    /// in order and possibly in several pieces; `mark` gets each mark in place.
    public mutating func feed(
        _ chunk: UnsafeBufferPointer<UInt8>,
        output: (UnsafeBufferPointer<UInt8>) -> Void,
        mark: (ShellMark) -> Void
    ) {
        guard let base = chunk.baseAddress else { return }
        let count = chunk.count
        var index = 0
        while index < count {
            switch state {
            case .ground:
                // Fast path: hand on everything up to the next ESC in one piece.
                let rest = count - index
                if let found = memchr(base + index, 0x1B, rest) {
                    let escIndex = base.distance(to: found.assumingMemoryBound(to: UInt8.self))
                    if escIndex > index { output(UnsafeBufferPointer(start: base + index, count: escIndex - index)) }
                    pending = [0x1B]
                    state = .escape
                    index = escIndex + 1
                } else {
                    output(UnsafeBufferPointer(start: base + index, count: rest))
                    index = count
                }
            default:
                step(base[index], output: output, mark: mark)
                index += 1
            }
        }
    }

    /// Advances one byte in any state but ground.
    mutating func step(_ byte: UInt8, output: (UnsafeBufferPointer<UInt8>) -> Void, mark: (ShellMark) -> Void) {
        switch state {
        case .ground:
            emit([byte], output)
        case .escape:
            if byte == UInt8(ascii: "]") {
                pending.append(byte)
                payload.removeAll(keepingCapacity: true)
                state = .osc
            } else if byte == 0x1B {
                emit(pending, output)
                pending = [0x1B]
            } else {
                pending.append(byte)
                emit(pending, output)
                pending.removeAll(keepingCapacity: true)
                state = .ground
            }
        case .osc:
            switch byte {
            case 0x07:
                finishOSC(terminator: [byte], output: output, mark: mark)
                state = .ground
            case 0x1B:
                state = .oscEscape
            case 0x18, 0x1A:
                pending.append(byte)
                emit(pending, output)
                pending.removeAll(keepingCapacity: true)
                state = .ground
            default:
                payload.append(byte)
                pending.append(byte)
                if payload.count > Self.maxPayload {
                    emit(pending, output)
                    pending.removeAll(keepingCapacity: true)
                    payload.removeAll(keepingCapacity: true)
                    state = .oscOverflow
                }
            }
        case .oscEscape:
            if byte == UInt8(ascii: "\\") {
                finishOSC(terminator: [0x1B, byte], output: output, mark: mark)
                state = .ground
            } else {
                // An ESC that is not ST ends the OSC and starts a new sequence.
                finishOSC(terminator: [], output: output, mark: mark)
                pending = [0x1B]
                state = .escape
                step(byte, output: output, mark: mark)
            }
        case .oscOverflow:
            if byte == 0x1B {
                state = .oscOverflowEscape
            } else {
                emit([byte], output)
                if byte == 0x07 || byte == 0x18 || byte == 0x1A { state = .ground }
            }
        case .oscOverflowEscape:
            if byte == UInt8(ascii: "\\") {
                emit([0x1B, byte], output)
                state = .ground
            } else {
                pending = [0x1B]
                state = .escape
                step(byte, output: output, mark: mark)
            }
        }
    }

    /// Reports the finished OSC as a mark, or passes its bytes on as output.
    mutating func finishOSC(terminator: [UInt8], output: (UnsafeBufferPointer<UInt8>) -> Void, mark: (ShellMark) -> Void) {
        if let found = ShellMark.parse(payload: payload, token: token) {
            mark(found)
        } else {
            emit(pending + terminator, output)
        }
        pending.removeAll(keepingCapacity: true)
        payload.removeAll(keepingCapacity: true)
    }

    private func emit(_ bytes: [UInt8], _ output: (UnsafeBufferPointer<UInt8>) -> Void) {
        guard !bytes.isEmpty else { return }
        bytes.withUnsafeBufferPointer { output($0) }
    }
}
