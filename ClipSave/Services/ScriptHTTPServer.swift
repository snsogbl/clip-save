import Foundation
import Network
import Darwin

final class ScriptHTTPServer {
    static let shared = ScriptHTTPServer()

    private var listener: NWListener?
    private var enabled: [String: String] = [:] // identifier -> script id
    private var connections: [ObjectIdentifier: HTTPConnection] = [:]
    private var isStarting = false

    private init() {}

    func isEnabled(scriptID: String) -> Bool {
        guard let script = Database.shared.script(id: scriptID) else { return false }
        return enabled[script.httpIdentifier] != nil
    }

    func enable(scriptID: String) -> String? {
        guard let script = Database.shared.script(id: scriptID) else { return "脚本不存在" }
        enabled[script.httpIdentifier] = script.id
        return startIfNeeded()
    }

    func disable(scriptID: String) {
        guard let script = Database.shared.script(id: scriptID) else { return }
        enabled.removeValue(forKey: script.httpIdentifier)
        if enabled.isEmpty { stop() }
    }

    func removeScript(scriptID: String) {
        if let script = Database.shared.script(id: scriptID) {
            enabled.removeValue(forKey: script.httpIdentifier)
            if enabled.isEmpty { stop() }
        } else {
            for (key, value) in enabled where value == scriptID {
                enabled.removeValue(forKey: key)
            }
            if enabled.isEmpty { stop() }
        }
    }

    func url(for scriptID: String) -> String? {
        guard let script = Database.shared.script(id: scriptID) else { return nil }
        let ip = Self.localIPAddress() ?? "127.0.0.1"
        return "http://\(ip):6527/clip-save/\(script.httpIdentifier)?content=xx"
    }

    private func startIfNeeded() -> String? {
        if listener != nil { return nil }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let port = NWEndpoint.Port(rawValue: 6527) else { return "端口无效" }
            let listener = try NWListener(using: params, on: port)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.stateUpdateHandler = { state in
                if case .failed(let error) = state {
                    NSLog("ClipSave HTTP server failed: %@", error.localizedDescription)
                }
            }
            listener.start(queue: .main)
            self.listener = listener
            return nil
        } catch {
            return "启动 HTTP 服务器失败: \(error.localizedDescription)"
        }
    }

    private func stop() {
        listener?.cancel()
        listener = nil
        for (_, conn) in connections { conn.connection.cancel() }
        connections.removeAll()
    }

    private func accept(_ connection: NWConnection) {
        let conn = HTTPConnection(connection: connection)
        let key = ObjectIdentifier(conn)
        connections[key] = conn
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                if case .failed = state { self?.drop(key) }
                if case .cancelled = state { self?.drop(key) }
            }
        }
        connection.start(queue: .main)
        receive(conn, key: key)
    }

    private func drop(_ key: ObjectIdentifier) {
        connections.removeValue(forKey: key)
    }

    private func receive(_ conn: HTTPConnection, key: ObjectIdentifier) {
        conn.connection.receive(minimumIncompleteLength: 1, maximumLength: 1_048_576) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                if error != nil {
                    self.drop(key)
                    return
                }
                if let data, !data.isEmpty {
                    conn.buffer.append(data)
                }
                if let request = Self.tryParseRequest(conn.buffer) {
                    self.handle(request, conn: conn, key: key)
                    return
                }
                if isComplete {
                    self.drop(key)
                    return
                }
                self.receive(conn, key: key)
            }
        }
    }

    private struct HTTPRequest {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
        let body: Data
    }

    private static func tryParseRequest(_ buffer: Data) -> HTTPRequest? {
        guard let headerRange = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = buffer.subdata(in: 0..<headerRange.lowerBound)
        guard let headerString = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ").map(String.init)
        guard parts.count >= 2 else { return nil }
        let method = parts[0]
        let target = parts[1]
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerRange.upperBound
        let availableBody = buffer.count - bodyStart
        guard availableBody >= contentLength else { return nil }
        let body = buffer.subdata(in: bodyStart..<(bodyStart + contentLength))

        var path = target
        var queryString = ""
        if let q = target.firstIndex(of: "?") {
            path = String(target[..<q])
            queryString = String(target[target.index(after: q)...])
        } else if let hash = target.firstIndex(of: "#") {
            path = String(target[..<hash])
        }
        let query = parseQuery(queryString)
        return HTTPRequest(method: method, path: path, query: query, headers: headers, body: body)
    }

    private static func parseQuery(_ string: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in string.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = decodeQueryComponent(String(parts[0]))
            let value = parts.count > 1 ? decodeQueryComponent(String(parts[1])) : ""
            result[key] = value
        }
        return result
    }

    private static func decodeQueryComponent(_ s: String) -> String {
        let plus = s.replacingOccurrences(of: "+", with: " ")
        return plus.removingPercentEncoding ?? plus
    }

    private func handle(_ request: HTTPRequest, conn: HTTPConnection, key: ObjectIdentifier) {
        if request.method == "OPTIONS" {
            sendResponse(conn: conn, key: key, status: 200, reason: "OK", contentType: "text/plain", body: Data())
            return
        }

        guard request.path.hasPrefix("/clip-save/") else {
            sendText(conn: conn, key: key, status: 404, reason: "Not Found", text: "Not Found")
            return
        }
        let identifier = String(request.path.dropFirst("/clip-save/".count))
        guard !identifier.isEmpty else {
            sendText(conn: conn, key: key, status: 400, reason: "Bad Request", text: "缺少脚本标识符")
            return
        }
        guard let scriptID = enabled[identifier], let script = Database.shared.script(id: scriptID) else {
            sendText(conn: conn, key: key, status: 404, reason: "Not Found", text: "脚本未启用 HTTP 服务")
            return
        }

        var content = ""
        if request.method == "GET" {
            content = request.query["content"] ?? ""
        } else if request.method == "POST" {
            let contentType = request.headers["content-type"] ?? ""
            if contentType.contains("application/json") {
                if let obj = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
                   let value = obj["content"] as? String {
                    content = value
                } else {
                    sendText(conn: conn, key: key, status: 400, reason: "Bad Request", text: "解析 JSON 失败")
                    return
                }
            } else {
                let bodyString = String(data: request.body, encoding: .utf8) ?? ""
                content = Self.parseQuery(bodyString)["content"] ?? ""
            }
        } else {
            sendText(conn: conn, key: key, status: 405, reason: "Method Not Allowed", text: "不支持的 HTTP 方法")
            return
        }

        let now = Date.now
        let item = ClipboardItem(
            id: "http-\(Int(now.timeIntervalSince1970 * 1000))",
            content: content,
            contentType: "Text",
            contentHash: "",
            imageData: nil,
            filePaths: "",
            fileInfo: "",
            timestamp: now,
            source: "HTTP",
            charCount: content.count,
            wordCount: 0,
            isFavorite: 0,
            ocrText: ""
        )

        var responded = false
        let respond: (ScriptResult) -> Void = { [weak self] result in
            guard let self, !responded else { return }
            responded = true
            var payload: [String: Any] = [:]
            if let error = result.error, !error.isEmpty {
                payload["error"] = error
            } else {
                payload["code"] = 0
                payload["data"] = result.returnValue ?? NSNull()
            }
            var body = Data()
            if JSONSerialization.isValidJSONObject(payload),
               let data = try? JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed]) {
                body = data
            } else {
                body = Data("{\"error\":\"序列化结果失败\"}".utf8)
            }
            self.sendResponse(conn: conn, key: key, status: 200, reason: "OK", contentType: "application/json", body: body)
        }

        ScriptEngine.shared.execute(script: script, item: item, completion: respond)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard !responded else { return }
            responded = true
            self?.sendText(conn: conn, key: key, status: 408, reason: "Request Timeout", text: "脚本执行超时")
        }
    }

    private func sendText(conn: HTTPConnection, key: ObjectIdentifier, status: Int, reason: String, text: String) {
        sendResponse(conn: conn, key: key, status: status, reason: reason, contentType: "text/plain; charset=utf-8", body: Data(text.utf8))
    }

    private func sendResponse(conn: HTTPConnection, key: ObjectIdentifier, status: Int, reason: String, contentType: String, body: Data) {
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Access-Control-Allow-Origin: *\r\n"
        header += "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
        header += "Access-Control-Allow-Headers: Content-Type\r\n"
        header += "Connection: close\r\n\r\n"
        var data = Data(header.utf8)
        data.append(body)
        conn.connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in
                conn.connection.cancel()
                self?.drop(key)
            }
        })
    }

    static func localIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let interface = current.pointee
            let family = interface.ifa_addr.pointee.sa_family
            if family == UInt8(AF_INET) {
                let flags = Int32(interface.ifa_flags)
                if (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0 {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                                   &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostname)
                        let name = String(cString: interface.ifa_name)
                        if name == "en0" { address = ip; break }
                        if fallback == nil { fallback = ip }
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return address ?? fallback
    }
}

final class HTTPConnection {
    let connection: NWConnection
    var buffer = Data()

    init(connection: NWConnection) {
        self.connection = connection
    }
}
