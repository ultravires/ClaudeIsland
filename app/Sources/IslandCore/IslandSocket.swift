import Foundation
import Darwin

public enum UnixSocketError: Error {
    case pathTooLong
    case socketFailed
    case bindFailed(Int32)
    case listenFailed(Int32)
}

/// 基于 Unix domain socket 的本地 IPC：hook / CLI 通过它把事件与查询发给 App。
/// 因为会话状态只保存在 App 内存里，两者之间不再通过会话 JSON 文件传递状态。
public enum UnixSocket {
    /// macOS `sun_path` 长度上限（含结尾 NUL）。
    public static let maxPathBytes = 104

    public static func writeAll(fd: Int32, data: Data) -> Bool {
        var offset = 0
        let total = data.count
        while offset < total {
            let written: Int = data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return -1 }
                return send(fd, base.advanced(by: offset), total - offset, 0)
            }
            if written <= 0 {
                if errno == EINTR { continue }
                return false
            }
            offset += written
        }
        return true
    }

    static func configureAddress(_ addr: inout sockaddr_un, path: String) -> Bool {
        let bytes = Array(path.utf8)
        guard bytes.count < maxPathBytes else { return false }
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return true
    }

    static func disableSIGPIPE(_ fd: Int32) {
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    public static func parseJSONObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

/// App 侧的 Unix socket 服务端：接受 hook / CLI 连接，每行一个 JSON 请求，返回一行 JSON 后关闭连接。
public final class IslandSocketServer: @unchecked Sendable {
    public typealias Handler = @Sendable (Data) async -> Data

    public let socketURL: URL
    private let handler: Handler
    private let acceptQueue = DispatchQueue(label: "dev.ultravires.island.socket.accept", qos: .userInitiated)
    private let connectionQueue = DispatchQueue(
        label: "dev.ultravires.island.socket.conn", qos: .userInitiated, attributes: .concurrent
    )
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?

    public init(socketURL: URL, handler: @escaping Handler) {
        self.socketURL = socketURL
        self.handler = handler
    }

    public func start() throws {
        stop()
        let path = socketURL.path
        guard path.utf8.count < UnixSocket.maxPathBytes else { throw UnixSocketError.pathTooLong }

        let fm = FileManager.default
        try? fm.createDirectory(
            at: socketURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw UnixSocketError.socketFailed }
        UnixSocket.disableSIGPIPE(fd)

        var addr = sockaddr_un()
        guard UnixSocket.configureAddress(&addr, path: path) else {
            close(fd)
            throw UnixSocketError.pathTooLong
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) }
        }
        guard bound == 0 else {
            let code = errno
            close(fd)
            throw UnixSocketError.bindFailed(code)
        }
        chmod(path, 0o600)

        guard listen(fd, 32) == 0 else {
            let code = errno
            close(fd)
            unlink(path)
            throw UnixSocketError.listenFailed(code)
        }
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        listenFD = fd
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        src.setEventHandler { [weak self] in self?.acceptPending() }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()
    }

    public func stop() {
        if let source {
            source.cancel()
            self.source = nil
        }
        listenFD = -1
        unlink(socketURL.path)
    }

    private func acceptPending() {
        let fd = listenFD
        guard fd >= 0 else { return }
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { break }
            // BSD 上 accept 会继承监听 socket 的 O_NONBLOCK，客户端连接需要恢复阻塞
            // 才能让 SO_RCVTIMEO 生效并等待请求行到达。
            let flags = fcntl(client, F_GETFL, 0)
            _ = fcntl(client, F_SETFL, flags & ~O_NONBLOCK)
            UnixSocket.disableSIGPIPE(client)
            connectionQueue.async { [weak self] in self?.serve(client) }
        }
    }

    private final class ResponseBox: @unchecked Sendable {
        var data = Data()
    }

    private func serve(_ fd: Int32) {
        defer { close(fd) }
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        guard let line = readLine(fd: fd), !line.isEmpty else { return }

        let box = ResponseBox()
        let semaphore = DispatchSemaphore(value: 0)
        let handler = self.handler
        Task {
            box.data = await handler(line)
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 4)
        if !box.data.isEmpty {
            _ = UnixSocket.writeAll(fd: fd, data: box.data)
        }
    }

    private func readLine(fd: Int32, limit: Int = 4 * 1024 * 1024) -> Data? {
        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while out.count < limit {
            let n = recv(fd, &buffer, buffer.count, 0)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { break }
            if let newline = buffer[0..<n].firstIndex(of: 0x0A) {
                out.append(buffer, count: newline)
                break
            }
            out.append(buffer, count: n)
        }
        return out
    }
}

/// 客户端辅助：发送一行 JSON 并读取一行响应（供测试与工具使用）。
public enum UnixSocketClient {
    public static func request(_ message: [String: Any], to socketURL: URL, timeout: TimeInterval = 2) -> [String: Any]? {
        guard JSONSerialization.isValidJSONObject(message),
              let payload = try? JSONSerialization.data(withJSONObject: message),
              let response = sendRaw(appendNewline(payload), path: socketURL.path, timeout: timeout)
        else { return nil }
        return UnixSocket.parseJSONObject(response)
    }

    public static func sendRaw(
        _ payload: Data, path: String, timeout: TimeInterval = 2, delayBeforeWrite: TimeInterval = 0
    ) -> Data? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        UnixSocket.disableSIGPIPE(fd)

        let seconds = max(0, Int(timeout))
        let micros = Int32(max(0, timeout - Double(seconds)) * 1_000_000)
        var tv = timeval(tv_sec: seconds, tv_usec: micros)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        guard UnixSocket.configureAddress(&addr, path: path) else { return nil }
        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { return nil }
        if delayBeforeWrite > 0 {
            usleep(useconds_t(delayBeforeWrite * 1_000_000))
        }
        guard UnixSocket.writeAll(fd: fd, data: payload) else { return nil }

        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while out.count < 8 * 1024 * 1024 {
            let n = recv(fd, &buffer, buffer.count, 0)
            if n <= 0 { break }
            out.append(buffer, count: n)
            if buffer[0..<n].contains(0x0A) { break }
        }
        return out.isEmpty ? nil : out
    }

    private static func appendNewline(_ data: Data) -> Data {
        var copy = data
        copy.append(0x0A)
        return copy
    }
}
