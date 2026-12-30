import Foundation

let socketPath = "/var/run/batterykeeper.sock"

func withSocketAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path.utf8.prefix($0.count - 1)) }
    return withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
}

func setTimeouts(_ fd: Int32, seconds: Int) {
    var tv = timeval(tv_sec: seconds, tv_usec: 0)
    let size = socklen_t(MemoryLayout<timeval>.size)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, size)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, size)
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
}

/// Reads one newline-terminated message.
func readLine(_ fd: Int32, limit: Int) -> Data? {
    var data = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    while data.count < limit {
        let n = read(fd, &buf, buf.count)
        if n <= 0 { return nil }
        data.append(contentsOf: buf[0..<n])
        if data.last == 0x0A { return data }
    }
    return nil
}

func writeAll(_ fd: Int32, _ data: Data) {
    data.withUnsafeBytes { raw in
        var sent = 0
        while sent < raw.count {
            let n = write(fd, raw.baseAddress! + sent, raw.count - sent)
            if n <= 0 { return }
            sent += n
        }
    }
}

/// Sends one request to the daemon. Returns nil if it is not reachable.
func send(_ request: Request) -> Status? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    setTimeouts(fd, seconds: 5)
    guard withSocketAddress(socketPath, { connect(fd, $0, $1) }) == 0,
          var data = try? JSONEncoder().encode(request) else { return nil }
    data.append(0x0A)
    writeAll(fd, data)
    guard let reply = readLine(fd, limit: 1 << 20) else { return nil }
    return try? JSONDecoder().decode(Status.self, from: reply)
}
