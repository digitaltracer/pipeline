import Foundation

/// What a bridge call came back with: a result object, or the app's own error code and message.
public enum BridgeReply {
    case result(Any)
    case failure(code: String, message: String)
}

public protocol BridgeTransport: AnyObject {
    func call(method: String, params: [String: Any]?) throws -> BridgeReply
}

public enum BridgeClientError: LocalizedError {
    case unavailable
    case lostReply
    case badReply

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Pipeline isn't accepting requests from Claude. Open Pipeline on this Mac and turn on Settings › Claude › Connect to Claude."
        case .lostReply:
            return "Pipeline stopped answering before it replied. The change may still have gone through; sending the same import again is safe, because Pipeline skips items it already applied."
        case .badReply:
            return "Pipeline sent a reply this connector couldn't read. Make sure the app and connector are from the same build."
        }
    }
}

/// Talks to the running app over its Unix socket, one request at a time. Opens Pipeline in the
/// background when it isn't running, then waits briefly for it to start listening.
public final class PipelineBridgeClient: BridgeTransport {
    private let socket: PipelineBridgeSocket
    private let launchApp: (() -> Void)?
    private let launchWait: TimeInterval
    private let replyTimeout: Int
    private var fd: Int32 = -1
    private var nextID = 1
    private var buffer = Data()

    public init(socket: PipelineBridgeSocket, launchApp: (() -> Void)? = nil, launchWait: TimeInterval = 8, replyTimeout: Int = 60) {
        self.socket = socket
        self.launchApp = launchApp
        self.launchWait = launchWait
        self.replyTimeout = replyTimeout
    }

    deinit {
        disconnect()
    }

    public func call(method: String, params: [String: Any]?) throws -> BridgeReply {
        try ensureConnected()
        let id = nextID
        nextID += 1
        var request: [String: Any] = ["id": id, "method": method]
        if let params { request["params"] = params }
        var line = try JSONSerialization.data(withJSONObject: request)
        line.append(UInt8(ascii: "\n"))

        if !send(line) {
            // Nothing reached the app, so one retry on a fresh connection can't repeat a change.
            disconnect()
            try ensureConnected()
            guard send(line) else {
                disconnect()
                throw BridgeClientError.unavailable
            }
        }

        guard let reply = readLine() else {
            disconnect()
            throw BridgeClientError.lostReply
        }
        guard let object = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
              object["id"] as? Int == id else {
            disconnect()
            throw BridgeClientError.badReply
        }
        if let error = object["error"] as? [String: Any] {
            return .failure(code: error["code"] as? String ?? "failed", message: error["message"] as? String ?? "Pipeline couldn't do that.")
        }
        return .result(object["result"] ?? NSNull())
    }

    private func ensureConnected() throws {
        guard fd < 0 else { return }
        if connect() { return }
        guard let launchApp else { throw BridgeClientError.unavailable }
        launchApp()
        let deadline = Date().addingTimeInterval(launchWait)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            if connect() { return }
        }
        throw BridgeClientError.unavailable
    }

    private func connect() -> Bool {
        let socketFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketFD >= 0 else { return false }
        guard socket.withAddress({ Darwin.connect(socketFD, $0, $1) }) == 0 else {
            close(socketFD)
            return false
        }
        var on: Int32 = 1
        setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: replyTimeout, tv_usec: 0)
        setsockopt(socketFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        fd = socketFD
        buffer.removeAll()
        return true
    }

    private func send(_ line: Data) -> Bool {
        var sent = 0
        let bytes = [UInt8](line)
        while sent < bytes.count {
            let written = bytes[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            guard written > 0 else { return false }
            sent += written
        }
        return true
    }

    private func readLine() -> Data? {
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                return Data(line)
            }
            let count = read(fd, &chunk, chunk.count)
            guard count > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<count])
        }
    }

    private func disconnect() {
        if fd >= 0 { close(fd) }
        fd = -1
        buffer.removeAll()
    }
}
