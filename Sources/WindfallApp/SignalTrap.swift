import Darwin
import Dispatch

/// Runs a cleanup closure when the process gets one of the given signals, then
/// exits at once with 128 + the signal number (no atexit handlers, which can block while the model runs). While it is active the signals do not
/// kill the process directly; `cancel()` restores the previous handlers.
public final class SignalTrap: @unchecked Sendable {
    private let sources: [DispatchSourceSignal]
    private let previous: [(Int32, sig_t?)]

    /// - Parameters:
    ///   - signals: for example `[SIGINT, SIGTERM]`.
    ///   - cleanup: runs once on a background queue before the process exits.
    public init(_ signals: [Int32], cleanup: @escaping @Sendable (Int32) -> Void) {
        let queue = DispatchQueue(label: "windfall.signal-trap")
        previous = signals.map { ($0, signal($0, SIG_IGN)) }
        sources = signals.map { sig in
            let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            source.setEventHandler {
                cleanup(sig)
                _exit(128 + sig)
            }
            source.resume()
            return source
        }
    }

    /// Stops trapping and puts the earlier handlers back.
    public func cancel() {
        sources.forEach { $0.cancel() }
        for (sig, handler) in previous { signal(sig, handler) }
    }
}
