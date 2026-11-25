// sundown-hook: forwards what Claude Code sends on stdin to the Sundown window
// named by $SUNDOWN_SOCKET, as one line of JSON.
//
//   sundown-hook          hook mode: forward the hook JSON unchanged
//   sundown-hook status   status-line mode: forward it wrapped as
//                         {"sundown_status": …} and print the status line
//
// It must never hold Claude up: every failure is silent and the exit code is 0.
import Foundation

let statusMode = CommandLine.arguments.dropFirst().first == "status"
var payload = FileHandle.standardInput.readDataToEndOfFile()

// Raw line breaks are only ever whitespace between JSON tokens; flatten them so
// the payload stays a single line on the wire.
payload = Data(payload.map { $0 == 0x0A || $0 == 0x0D ? 0x20 : $0 })

if statusMode {
    if let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] {
        let folder = (object["workspace"] as? [String: Any])?["current_dir"] as? String ?? object["cwd"] as? String
        if let folder {
            print("\u{1B}[2m\((folder as NSString).lastPathComponent)\u{1B}[0m")
        }
    }
    payload = Data(#"{"sundown_status":"#.utf8) + payload + Data("}".utf8)
}

func send(_ data: Data, to path: String) {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }

    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return }
    defer { close(fd) }
    var timeout = timeval(tv_sec: 1, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var noSigpipe: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigpipe, socklen_t(MemoryLayout<Int32>.size))

    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard connected == 0 else { return }

    var line = data
    line.append(0x0A)
    line.withUnsafeBytes { buffer in
        var offset = 0
        while offset < buffer.count {
            let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
            if written <= 0 { return }
            offset += written
        }
    }
}

if let path = ProcessInfo.processInfo.environment["SUNDOWN_SOCKET"], !path.isEmpty, !payload.isEmpty {
    send(payload, to: path)
}
exit(0)
