import Foundation
import KnockCore

/// Keeps a connection to knockd, reconnecting when it drops.
/// Callbacks are delivered on the main queue.
final class DaemonClient {
    var onMessage: ((DaemonMessage) -> Void)?
    var onConnectionChange: ((Bool) -> Void)?

    private let path: String
    private let lock = NSLock()
    private var fd: Int32 = -1

    init(path: String = KnockSocket.path) {
        self.path = path
    }

    func start() {
        let thread = Thread { [weak self] in self?.run() }
        thread.name = "knockd-client"
        thread.start()
    }

    func send(_ message: ClientMessage) {
        guard let data = LineCodec.encode(message) else { return }
        lock.withLock {
            if fd >= 0 { _ = UnixSocket.writeAll(fd, data) }
        }
    }

    private func run() {
        while true {
            let socket = UnixSocket.connect(path: path)
            guard socket >= 0 else {
                Thread.sleep(forTimeInterval: 2)
                continue
            }
            lock.withLock { fd = socket }
            onMain { self.onConnectionChange?(true) }

            var buffer = LineBuffer()
            var bytes = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = read(socket, &bytes, bytes.count)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
                for line in buffer.append(Data(bytes[0..<n])) {
                    if let message = LineCodec.decode(DaemonMessage.self, from: line) {
                        onMain { self.onMessage?(message) }
                    }
                }
            }

            lock.withLock { fd = -1 }
            close(socket)
            onMain { self.onConnectionChange?(false) }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    private func onMain(_ block: @escaping () -> Void) {
        DispatchQueue.main.async(execute: block)
    }
}
