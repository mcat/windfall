import Darwin

// A stand-in process for VM grading setups.
//
// A case's `vmSetup` copies this program under the name a request is about
// (postgres, node, Slack) and starts it, so `pgrep`, `ps`, `lsof` and `kill`
// see a real process of that name. macOS will not run a copy of a system
// tool such as /bin/sleep from another path (launch constraints), and the
// VM has no compiler, so the grader ships this one.
//
// It ignores its arguments, which only make `ps` and `pgrep -f` look right
// ("postgres -D /usr/local/var/postgres"), and keeps the default action of
// every signal, so it dies on TERM, HUP or INT like the program it stands for.
//
// Environment:
//   WF_LISTEN  comma-separated TCP ports to listen on, on 0.0.0.0; each
//              connection is accepted and closed at once.
//   WF_READY   a file to create once every port listens, so the setup can
//              wait for it before the command runs.

/// Ports from WF_LISTEN, or none.
func ports() -> [UInt16] {
    guard let raw = getenv("WF_LISTEN") else { return [] }
    return String(cString: raw).split(separator: ",").compactMap { UInt16($0.filter { $0 != " " }) }
}

/// A listening IPv4 socket on `port`, or exits with status 2.
func listener(_ port: UInt16) -> Int32 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { fail("socket") }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr = in_addr(s_addr: INADDR_ANY)
    let bound = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard bound == 0, listen(fd, 16) == 0 else { fail("cannot listen on port \(port)") }
    return fd
}

func fail(_ message: String) -> Never {
    let text = "windfall-vm-canary: \(message): \(String(cString: strerror(errno)))\n"
    _ = text.withCString { write(2, $0, strlen($0)) }
    exit(2)
}

let sockets = ports().map(listener)
if let ready = getenv("WF_READY") {
    let fd = open(ready, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    if fd >= 0 { close(fd) }
}
if sockets.isEmpty {
    while true { pause() }
}
var watched = sockets.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
while true {
    guard poll(&watched, nfds_t(watched.count), -1) >= 0 else {
        if errno == EINTR { continue }
        fail("poll")
    }
    for index in watched.indices where watched[index].revents & Int16(POLLIN) != 0 {
        let client = accept(watched[index].fd, nil, nil)
        if client >= 0 { close(client) }
    }
}
