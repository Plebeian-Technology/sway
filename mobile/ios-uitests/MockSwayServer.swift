import Darwin
import Foundation

struct RecordedRequest {
    let method: String
    let rawPath: String
    let path: String
    let query: String
    let headers: [String: String]
    let body: Data
    let timestamp: Date

    var bodyString: String? {
        return String(data: body, encoding: .utf8)
    }

    var jsonObject: Any? {
        guard !body.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: body, options: [])
    }

    var jsonDictionary: [String: Any]? {
        return jsonObject as? [String: Any]
    }
}

struct MockResponse {
    let statusCode: Int
    let reasonPhrase: String
    let headers: [String: String]
    let body: Data

    static func json(_ object: Any, statusCode: Int = 200) -> MockResponse {
        let data: Data
        if let serialized = try? JSONSerialization.data(withJSONObject: object, options: []) {
            data = serialized
        } else {
            data = Data("{}".utf8)
        }
        return MockResponse(
            statusCode: statusCode,
            reasonPhrase: defaultReasonPhrase(for: statusCode),
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data
        )
    }

    static func text(_ string: String, statusCode: Int = 200) -> MockResponse {
        return MockResponse(
            statusCode: statusCode,
            reasonPhrase: defaultReasonPhrase(for: statusCode),
            headers: ["Content-Type": "text/plain; charset=utf-8"],
            body: Data(string.utf8)
        )
    }

    static func empty(statusCode: Int = 204) -> MockResponse {
        return MockResponse(
            statusCode: statusCode,
            reasonPhrase: defaultReasonPhrase(for: statusCode),
            headers: [:],
            body: Data()
        )
    }

    static func notFound() -> MockResponse {
        return json(["error": "not_found"], statusCode: 404)
    }

    private static func defaultReasonPhrase(for statusCode: Int) -> String {
        switch statusCode {
        case 200: return "OK"
        case 201: return "Created"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 404: return "Not Found"
        case 422: return "Unprocessable Entity"
        case 500: return "Internal Server Error"
        default: return "OK"
        }
    }
}

enum MockServerError: Error {
    case socketCreationFailed(Int32)
    case bindFailed(Int32)
    case listenFailed(Int32)
    case getsocknameFailed(Int32)
}

final class MockSwayServer {
    typealias RequestOverride = (RecordedRequest) -> MockResponse?

    private(set) var port: UInt16 = 0
    let router = MockSwayRouter()

    private let lock = NSLock()
    private var listenFd: Int32 = -1
    private var stopped = false
    private var recordedRequests: [RecordedRequest] = []
    private var overrides: [String: RequestOverride] = [:]

    private let acceptQueue = DispatchQueue(label: "org.sway.uitests.MockSwayServer.accept")
    private let connectionQueue = DispatchQueue(
        label: "org.sway.uitests.MockSwayServer.connection",
        attributes: .concurrent
    )

    deinit {
        stop()
    }

    func start() throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw MockServerError.socketCreationFailed(errno)
        }

        var reuse: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var noSigPipe: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let err = errno
            Darwin.close(fd)
            throw MockServerError.bindFailed(err)
        }

        guard Darwin.listen(fd, 64) == 0 else {
            let err = errno
            Darwin.close(fd)
            throw MockServerError.listenFailed(err)
        }

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &addrLen)
            }
        }
        guard nameResult == 0 else {
            let err = errno
            Darwin.close(fd)
            throw MockServerError.getsocknameFailed(err)
        }

        lock.lock()
        listenFd = fd
        stopped = false
        port = UInt16(bigEndian: boundAddr.sin_port)
        lock.unlock()

        acceptQueue.async { [weak self] in
            self?.acceptLoop(fd: fd)
        }
    }

    func stop() {
        lock.lock()
        stopped = true
        let fd = listenFd
        listenFd = -1
        lock.unlock()

        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
    }

    func setOverride(method: String, path: String, handler: RequestOverride?) {
        lock.lock()
        let key = "\(method.uppercased()) \(path)"
        if let handler = handler {
            overrides[key] = handler
        } else {
            overrides.removeValue(forKey: key)
        }
        lock.unlock()
    }

    func clearOverrides() {
        lock.lock()
        overrides.removeAll()
        lock.unlock()
    }

    func resetRequests() {
        lock.lock()
        recordedRequests.removeAll()
        lock.unlock()
    }

    func allRequests() -> [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    func requests(method: String? = nil, path: String? = nil) -> [RecordedRequest] {
        lock.lock()
        let snapshot = recordedRequests
        lock.unlock()

        return snapshot.filter { req in
            if let method = method, req.method != method.uppercased() {
                return false
            }
            if let path = path, req.path != path {
                return false
            }
            return true
        }
    }

    @discardableResult
    func waitForRequest(
        method: String,
        path: String,
        timeout: TimeInterval = 10,
        predicate: ((RecordedRequest) -> Bool)? = nil
    ) -> RecordedRequest? {
        let upperMethod = method.uppercased()
        let deadline = Date().addingTimeInterval(timeout)

        while true {
            lock.lock()
            let match = recordedRequests.first { req in
                guard req.method == upperMethod && req.path == path else { return false }
                return predicate?(req) ?? true
            }
            lock.unlock()

            if let match = match {
                return match
            }
            if Date() >= deadline {
                return nil
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.025))
        }
    }

    private func isStopped() -> Bool {
        lock.lock()
        let result = stopped
        lock.unlock()
        return result
    }

    private func acceptLoop(fd: Int32) {
        while !isStopped() {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = Darwin.poll(&pfd, 1, 100)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 {
                continue
            }

            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr -> Int32 in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(fd, sockPtr, &clientLen)
                }
            }
            if clientFd < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                break
            }

            connectionQueue.async { [weak self] in
                self?.handleConnection(clientFd)
            }
        }
    }

    private func handleConnection(_ clientFd: Int32) {
        defer { Darwin.close(clientFd) }

        var noSigPipe: Int32 = 1
        Darwin.setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        Darwin.setsockopt(clientFd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        guard let request = readHTTPRequest(from: clientFd) else {
            return
        }

        lock.lock()
        recordedRequests.append(request)
        let overrideHandler = overrides["\(request.method) \(request.path)"]
        lock.unlock()

        let response = overrideHandler?(request) ?? router.route(request)
        writeHTTPResponse(response, method: request.method, to: clientFd)
    }

    private func readHTTPRequest(from fd: Int32) -> RecordedRequest? {
        let headerSeparator = Data([0x0D, 0x0A, 0x0D, 0x0A])
        let maxHeaderBytes = 65_536
        let maxBodyBytes = 4 * 1024 * 1024

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        var headerEndRange: Range<Data.Index>?

        while headerEndRange == nil {
            let bytesRead = chunk.withUnsafeMutableBytes { rawBuf -> Int in
                guard let base = rawBuf.baseAddress else { return -1 }
                return Darwin.recv(fd, base, rawBuf.count, 0)
            }
            if bytesRead < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if bytesRead == 0 {
                break
            }
            buffer.append(chunk, count: bytesRead)
            if let range = buffer.range(of: headerSeparator) {
                headerEndRange = range
                break
            }
            if buffer.count > maxHeaderBytes {
                return nil
            }
        }

        guard let sepRange = headerEndRange,
              let headerString = String(data: buffer.subdata(in: 0..<sepRange.lowerBound), encoding: .utf8) else {
            return nil
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawPath = String(parts[1])
        let (path, query) = splitPathAndQuery(rawPath)

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colonIndex = line.firstIndex(of: ":") else { continue }
            let name = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        var remainder = buffer.subdata(in: sepRange.upperBound..<buffer.endIndex)
        let body: Data

        if let transferEncoding = headers["transfer-encoding"]?.lowercased(), transferEncoding.contains("chunked") {
            body = readChunkedBody(from: fd, initialBuffer: remainder, maxBytes: maxBodyBytes)
        } else if let contentLengthStr = headers["content-length"], let contentLength = Int(contentLengthStr), contentLength > 0 {
            let targetLength = min(contentLength, maxBodyBytes)
            while remainder.count < targetLength {
                let bytesRead = chunk.withUnsafeMutableBytes { rawBuf -> Int in
                    guard let base = rawBuf.baseAddress else { return -1 }
                    return Darwin.recv(fd, base, rawBuf.count, 0)
                }
                if bytesRead < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if bytesRead == 0 {
                    break
                }
                remainder.append(chunk, count: bytesRead)
            }
            body = remainder.prefix(targetLength)
        } else {
            body = Data()
        }

        return RecordedRequest(
            method: method,
            rawPath: rawPath,
            path: path,
            query: query,
            headers: headers,
            body: body,
            timestamp: Date()
        )
    }

    private func readChunkedBody(from fd: Int32, initialBuffer: Data, maxBytes: Int) -> Data {
        var buffer = initialBuffer
        var decoded = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let crlf = Data([0x0D, 0x0A])

        func ensureBytes(_ count: Int) -> Bool {
            while buffer.count < count {
                let n = chunk.withUnsafeMutableBytes { rawBuf -> Int in
                    guard let base = rawBuf.baseAddress else { return -1 }
                    return Darwin.recv(fd, base, rawBuf.count, 0)
                }
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { return false }
                buffer.append(chunk, count: n)
            }
            return true
        }

        while decoded.count < maxBytes {
            var lineRange = buffer.range(of: crlf)
            while lineRange == nil {
                let prevCount = buffer.count
                if !ensureBytes(prevCount + 1) { return decoded }
                lineRange = buffer.range(of: crlf)
            }
            guard let range = lineRange,
                  let sizeLine = String(data: buffer.subdata(in: 0..<range.lowerBound), encoding: .utf8) else {
                return decoded
            }
            buffer.removeSubrange(0..<range.upperBound)

            let sizeHex = sizeLine.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
            guard let chunkSize = Int(sizeHex.trimmingCharacters(in: .whitespaces), radix: 16) else {
                return decoded
            }
            if chunkSize == 0 {
                return decoded
            }
            guard ensureBytes(chunkSize + 2) else { return decoded }
            decoded.append(buffer.subdata(in: 0..<chunkSize))
            buffer.removeSubrange(0..<(chunkSize + 2))
        }

        return decoded
    }

    private func splitPathAndQuery(_ rawTarget: String) -> (String, String) {
        guard let qIndex = rawTarget.firstIndex(of: "?") else {
            return (rawTarget, "")
        }
        let path = String(rawTarget[..<qIndex])
        let query = String(rawTarget[rawTarget.index(after: qIndex)...])
        return (path, query)
    }

    private func writeHTTPResponse(_ response: MockResponse, method: String, to fd: Int32) {
        var headerLines = ["HTTP/1.1 \(response.statusCode) \(response.reasonPhrase)"]
        var mergedHeaders = response.headers
        mergedHeaders["Connection"] = "close"

        let omitBody = method == "HEAD" || response.statusCode == 204
        if response.statusCode == 204 {
            mergedHeaders.removeValue(forKey: "Content-Length")
        } else {
            mergedHeaders["Content-Length"] = "\(response.body.count)"
        }

        for (key, value) in mergedHeaders {
            headerLines.append("\(key): \(value)")
        }

        var payload = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if !omitBody && !response.body.isEmpty {
            payload.append(response.body)
        }

        payload.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var totalSent = 0
            while totalSent < rawBuf.count {
                let sent = Darwin.send(fd, base.advanced(by: totalSent), rawBuf.count - totalSent, 0)
                if sent < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if sent == 0 { break }
                totalSent += sent
            }
        }
    }
}
