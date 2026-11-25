import Foundation

/// Listens on a Unix socket for newline-separated JSON lines from the hook helper.
/// Each helper run is one short connection.
public final class EventListener {
    public enum ListenerError: Error, Equatable { case pathTooLong, socketFailed(Int32) }

    static let maxLineBytes = 8 * 1024 * 1024

    public let socketPath: String
    private let onLine: (Data) -> Void
    private let deliveryQueue: DispatchQueue
    private let ioQueue = DispatchQueue(label: "sundown.listener", attributes: .concurrent)
    private var acceptSource: DispatchSourceRead?

    public init(socketPath: String, deliveryQueue: DispatchQueue = .main, onLine: @escaping (Data) -> Void) {
        self.socketPath = socketPath
        self.deliveryQueue = deliveryQueue
        self.onLine = onLine
    }

    deinit { stop() }

    public func start() throws {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count < capacity else { throw ListenerError.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: pathBytes)
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ListenerError.socketFailed(errno) }
        unlink(socketPath)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 64) == 0 else {
            let code = errno
            close(fd)
            throw ListenerError.socketFailed(code)
        }
        chmod(socketPath, 0o600)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        source.setEventHandler { [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0, let self else {
                if client >= 0 { close(client) }
                return
            }
            self.ioQueue.async { self.drain(client) }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        acceptSource = source
    }

    public func stop() {
        guard let source = acceptSource else { return }
        acceptSource = nil
        source.cancel()
        unlink(socketPath)
    }

    private func drain(_ client: Int32) {
        defer { close(client) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var pending = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(client, &chunk, chunk.count)
            if count <= 0 { break }
            pending.append(contentsOf: chunk[0..<count])
            while let newline = pending.firstIndex(of: 0x0A) {
                deliver(pending[pending.startIndex..<newline])
                pending.removeSubrange(pending.startIndex...newline)
            }
            if pending.count > Self.maxLineBytes { return }
        }
        deliver(pending)
    }

    private func deliver(_ slice: Data) {
        guard !slice.isEmpty else { return }
        let line = Data(slice)
        deliveryQueue.async { [onLine] in onLine(line) }
    }
}
