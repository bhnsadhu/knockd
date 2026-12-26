import Foundation
import KnockCore

/// Line-based JSON server on a Unix socket, driven by the main dispatch queue.
final class SocketServer {
    private final class Client {
        let fd: Int32
        let source: DispatchSourceRead
        var buffer = LineBuffer()

        init(fd: Int32, source: DispatchSourceRead) {
            self.fd = fd
            self.source = source
        }
    }

    let path: String
    var onConnect: ((Int32) -> Void)?
    var onMessage: ((ClientMessage, Int32) -> Void)?
    var onDisconnect: ((Int32) -> Void)?
    var clientCount: Int { clients.count }

    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var clients: [Int32: Client] = [:]

    init(path: String) {
        self.path = path
    }

    func start() throws {
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

        guard let bound = UnixSocket.withAddress(path, { bind(fd, $0, $1) }) else {
            close(fd)
            throw POSIXError(.ENAMETOOLONG)
        }
        guard bound == 0 else {
            let code = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        if getuid() == 0 {
            // root:staff 0660 — any logged-in user can connect, nobody else.
            chown(path, 0, 20)
            chmod(path, 0o660)
        } else {
            chmod(path, 0o600)
        }
        guard listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        UnixSocket.setNonBlocking(fd)
        listenFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.acceptPending() }
        source.resume()
        acceptSource = source
    }

    func send(_ message: DaemonMessage, to fd: Int32) {
        guard let data = LineCodec.encode(message) else { return }
        if !UnixSocket.writeAll(fd, data) { drop(fd) }
    }

    func broadcast(_ message: DaemonMessage) {
        guard !clients.isEmpty, let data = LineCodec.encode(message) else { return }
        for fd in Array(clients.keys) where !UnixSocket.writeAll(fd, data) {
            drop(fd)
        }
    }

    private func acceptPending() {
        while true {
            let fd = accept(listenFD, nil, nil)
            if fd < 0 { return }
            UnixSocket.setNonBlocking(fd)
            UnixSocket.noSigPipe(fd)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            let client = Client(fd: fd, source: source)
            source.setEventHandler { [weak self, weak client] in
                guard let self, let client else { return }
                self.readFrom(client)
            }
            source.setCancelHandler { close(fd) }
            clients[fd] = client
            source.resume()
            onConnect?(fd)
        }
    }

    private func readFrom(_ client: Client) {
        var bytes = [UInt8](repeating: 0, count: 4096)
        let n = read(client.fd, &bytes, bytes.count)
        if n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR) {
            drop(client.fd)
            return
        }
        guard n > 0 else { return }
        for line in client.buffer.append(Data(bytes[0..<n])) {
            if let message = LineCodec.decode(ClientMessage.self, from: line) {
                onMessage?(message, client.fd)
            }
        }
    }

    private func drop(_ fd: Int32) {
        guard let client = clients.removeValue(forKey: fd) else { return }
        client.source.cancel()
        onDisconnect?(fd)
    }
}
