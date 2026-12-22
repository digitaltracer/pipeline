import Foundation

/// Where the app listens for its MCP helper: a Unix socket in the shared app group container, which the
/// sandboxed app and the helper can both reach. Each copy of the app gets its own file, named from where
/// it lives, so a Debug build and the installed app don't answer each other's helper.
public struct PipelineBridgeSocket: Equatable, Sendable {
    public static let appGroupID = "group.io.github.digitaltracer.pipeline"
    public static let environmentKey = "PIPELINE_BRIDGE_SOCKET"
    /// `sockaddr_un.sun_path` holds 104 bytes, the last one the terminating zero.
    public static let maximumAddressBytes = 103
    /// Longer lines are refused, so a stuck client can't grow the buffer without end.
    public static let maximumLineBytes = 4 * 1_048_576

    public let directory: String
    public let fileName: String

    public init(directory: String, fileName: String) {
        self.directory = directory
        self.fileName = fileName
    }

    public init(path: String) {
        self.init(
            directory: (path as NSString).deletingLastPathComponent,
            fileName: (path as NSString).lastPathComponent
        )
    }

    public var path: String { (directory as NSString).appendingPathComponent(fileName) }

    /// False when a long home folder pushes the path past the limit; the socket is then reached
    /// by its file name from inside its folder.
    public var fitsInAddress: Bool { path.utf8.count <= Self.maximumAddressBytes }

    public static func fileName(forAppAt bundlePath: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in URL(fileURLWithPath: bundlePath).standardizedFileURL.path.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        let folded = UInt32(truncatingIfNeeded: hash ^ (hash >> 32))
        return String(format: "mcp-%08x.sock", folded)
    }

    /// The app group container: the API answers in the sandboxed app, the home folder path elsewhere.
    public static func groupContainerDirectory(fileManager: FileManager = .default) -> String {
        if let url = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return url.path
        }
        return (realHomeDirectory() as NSString)
            .appendingPathComponent("Library/Group Containers/\(appGroupID)")
    }

    /// The socket the running app listens on.
    public static func forApp(
        bundlePath: String = Bundle.main.bundleURL.resolvingSymlinksInPath().path,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> PipelineBridgeSocket {
        if let override = environment[environmentKey], !override.isEmpty { return PipelineBridgeSocket(path: override) }
        return PipelineBridgeSocket(directory: groupContainerDirectory(fileManager: fileManager), fileName: fileName(forAppAt: bundlePath))
    }

    /// The socket of the app this helper ships inside. Outside a bundle it picks the most recently
    /// opened app's socket. The environment can point elsewhere for tests and debugging.
    public static func forHelper(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        executablePath: String = Bundle.main.executablePath ?? CommandLine.arguments[0],
        directory: String? = nil,
        fileManager: FileManager = .default
    ) -> PipelineBridgeSocket {
        if let override = environment[environmentKey], !override.isEmpty { return PipelineBridgeSocket(path: override) }
        let directory = directory ?? groupContainerDirectory(fileManager: fileManager)
        if let app = enclosingApp(executablePath: executablePath) {
            return PipelineBridgeSocket(directory: directory, fileName: fileName(forAppAt: app.path))
        }
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        let sockets = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey]))?
            .filter { $0.lastPathComponent.hasPrefix("mcp-") && $0.pathExtension == "sock" } ?? []
        let newest = sockets.max { lhs, rhs in
            let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left < right
        }
        return PipelineBridgeSocket(directory: directory, fileName: newest?.lastPathComponent ?? "mcp.sock")
    }

    /// The app this helper ships inside, found from its own path; nil when run outside a bundle.
    public static func enclosingApp(executablePath: String) -> URL? {
        let resolved = URL(fileURLWithPath: executablePath).resolvingSymlinksInPath().path
        guard let range = resolved.range(of: ".app/Contents/", options: .backwards) else { return nil }
        return URL(fileURLWithPath: String(resolved[..<range.lowerBound]) + ".app")
    }

    private static func realHomeDirectory() -> String {
        if let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir {
            return String(cString: home)
        }
        return NSHomeDirectory()
    }

    // MARK: - Addressing

    private static let directoryLock = NSLock()

    /// Calls `body` with this socket's address. A path too long for the address is reached by its
    /// file name after moving into its folder, which is process-wide, so those calls take a lock.
    func withAddress<T>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        if fitsInAddress {
            return Self.withAddress(of: path, body)
        }
        guard fileName.utf8.count <= Self.maximumAddressBytes else { return nil }
        Self.directoryLock.lock()
        defer { Self.directoryLock.unlock() }
        let previous = FileManager.default.currentDirectoryPath
        guard chdir(directory) == 0 else { return nil }
        defer { _ = chdir(previous) }
        return Self.withAddress(of: fileName, body)
    }

    private static func withAddress<T>(of path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}

/// A Unix socket only this user can reach: the file is 0600 and every peer's uid is checked.
/// Each line in is one request; each reply goes back as one line.
public final class PipelineBridgeSocketServer: @unchecked Sendable {
    public typealias Handler = @Sendable (Data) async -> Data

    public enum StartError: LocalizedError {
        case pathTooLong
        case system(String, Int32)

        public var errorDescription: String? {
            switch self {
            case .pathTooLong:
                return "The socket path is too long for this system."
            case let .system(call, code):
                return "\(call) failed: \(String(cString: strerror(code)))"
            }
        }
    }

    public let socket: PipelineBridgeSocket
    private let handler: Handler
    private let queue = DispatchQueue(label: "pipeline.claude-bridge")
    private var listenSource: DispatchSourceRead?
    private var connections: [Int32: Connection] = [:]

    public init(socket: PipelineBridgeSocket, handler: @escaping Handler) {
        self.socket = socket
        self.handler = handler
    }

    deinit {
        listenSource?.cancel()
    }

    public func start() throws {
        try? FileManager.default.createDirectory(atPath: socket.directory, withIntermediateDirectories: true)
        let path = socket.path

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw StartError.system("socket", errno) }
        // A socket file left by a crash would make bind fail.
        unlink(path)
        guard let bound = socket.withAddress({ Darwin.bind(fd, $0, $1) }) else {
            close(fd)
            throw StartError.pathTooLong
        }
        guard bound == 0 else {
            let code = errno
            close(fd)
            throw StartError.system("bind", code)
        }
        chmod(path, 0o600)
        guard listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            unlink(path)
            throw StartError.system("listen", code)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptPending(on: fd) }
        source.setCancelHandler { close(fd) }
        listenSource = source
        source.resume()
    }

    public func stop() {
        queue.sync {
            listenSource?.cancel()
            listenSource = nil
            for connection in connections.values { connection.source.cancel() }
            connections.removeAll()
        }
        unlink(socket.path)
    }

    private func acceptPending(on listenFD: Int32) {
        while true {
            let client = accept(listenFD, nil, nil)
            guard client >= 0 else { return }

            var uid: uid_t = 0
            var gid: gid_t = 0
            guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else {
                close(client)
                continue
            }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            // Writes block, but never for long: a client that stops reading is dropped.
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            let source = DispatchSource.makeReadSource(fileDescriptor: client, queue: queue)
            let connection = Connection(fd: client, source: source)
            connections[client] = connection
            source.setEventHandler { [weak self] in self?.readAvailable(from: connection) }
            source.setCancelHandler { close(client) }
            source.resume()
        }
    }

    private func readAvailable(from connection: Connection) {
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        let count = read(connection.fd, &chunk, chunk.count)
        guard count > 0 else {
            drop(connection)
            return
        }
        connection.buffer.append(contentsOf: chunk[0..<count])

        while let newline = connection.buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = connection.buffer[connection.buffer.startIndex..<newline]
            connection.buffer.removeSubrange(connection.buffer.startIndex...newline)
            guard !line.allSatisfy({ $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\r") }) else { continue }
            respond(to: Data(line), on: connection)
        }
        if connection.buffer.count > PipelineBridgeSocket.maximumLineBytes {
            drop(connection)
        }
    }

    private func respond(to line: Data, on connection: Connection) {
        let handler = handler
        Task { [weak self] in
            let reply = await handler(line)
            self?.queue.async { [weak self] in
                guard let self, self.connections[connection.fd] === connection else { return }
                var bytes = [UInt8](reply)
                bytes.append(UInt8(ascii: "\n"))
                var sent = 0
                while sent < bytes.count {
                    let written = bytes[sent...].withUnsafeBytes { write(connection.fd, $0.baseAddress, $0.count) }
                    guard written > 0 else {
                        self.drop(connection)
                        return
                    }
                    sent += written
                }
            }
        }
    }

    private func drop(_ connection: Connection) {
        guard connections.removeValue(forKey: connection.fd) != nil else { return }
        connection.source.cancel()
    }

    private final class Connection: @unchecked Sendable {
        let fd: Int32
        let source: DispatchSourceRead
        var buffer = Data()

        init(fd: Int32, source: DispatchSourceRead) {
            self.fd = fd
            self.source = source
        }
    }
}
