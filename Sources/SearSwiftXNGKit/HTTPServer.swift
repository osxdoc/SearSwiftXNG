import Foundation
import Network
import Synchronization

struct HTTPRequest: Sendable, Equatable {
    var method: String
    var path: String
    var query: [(String, String)]
    var headers: [String: String]
    var body: Data
    /// Address of the client
    var client = ""

    static func == (a: Self, b: Self) -> Bool { a.method == b.method && a.path == b.path && a.query.elementsEqual(b.query, by: ==) && a.headers == b.headers && a.body == b.body }

    enum Parsed: Equatable { case incomplete, invalid(Int), complete(HTTPRequest) }

    /// Parses what has arrived so far. Requests come in any number of pieces.
    static func parse(_ data: Data) -> Parsed {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > 65536 ? .invalid(431) : .incomplete }
        let lines = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count == 3, start[2].hasPrefix("HTTP/1."), start[1].hasPrefix("/") else { return .invalid(400) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .invalid(400) }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else { return .invalid(411) }
        guard let length = Int(headers["content-length"] ?? "0"), length >= 0 else { return .invalid(400) }
        guard length <= 1 << 20 else { return .invalid(413) }
        let body = data[end.upperBound...]
        guard body.count >= length else { return .incomplete }
        let target = start[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        return .complete(HTTPRequest(method: String(start[0]), path: String(target[0]).percentDecoded, query: target.count > 1 ? formDecode(target[1]) : [],
                                     headers: headers, body: Data(body.prefix(length))))
    }

    var cookies: [String: String] {
        Dictionary((headers["cookie"] ?? "").split(separator: ";").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            return parts.count == 2 ? (parts[0], parts[1].percentDecoded) : nil
        }) { $1 }
    }

    /// Body parameters win over URL parameters.
    var form: [String: String] {
        var form = Dictionary(query) { first, _ in first }
        if method == "POST" {
            let type = headers["content-type"] ?? ""
            if type.hasPrefix("application/x-www-form-urlencoded") {
                form.merge(formDecode(String(decoding: body, as: UTF8.self))) { $1 }
            } else if type.hasPrefix("multipart/form-data"), let boundary = type.range(of: "boundary=").map({ type[$0.upperBound...] }) {
                // infinite scroll sends the next page form this way
                for part in String(decoding: body, as: UTF8.self).components(separatedBy: "--" + boundary) {
                    guard let split = part.range(of: "\r\n\r\n"), let name = String(part[..<split.lowerBound]).between("name=\"", "\"") else { continue }
                    form[String(name)] = String(part[split.upperBound...].dropLast(part.hasSuffix("\r\n") ? 1 : 0))
                }
            }
        }
        return form
    }
}

struct HTTPResponse: Sendable {
    static let html = "text/html; charset=utf-8"

    var status = 200
    var headers: [(String, String)] = []
    var body = Data()

    init(_ status: Int, type: String = html, _ body: Data) {
        self.status = status
        self.body = body
        headers = [("Content-Type", type)]
    }

    init(_ status: Int, type: String = html, _ body: String) { self.init(status, type: type, Data(body.utf8)) }
    init(type: String = html, _ body: String) { self.init(200, type: type, Data(body.utf8)) }
    init(type: String, _ body: Data) { self.init(200, type: type, body) }

    static func redirect(_ url: String, status: Int = 302) -> HTTPResponse {
        var response = HTTPResponse(status, "")
        response.headers.append(("Location", url.filter { !$0.isNewline }))
        return response
    }

    func serialized(head: Bool) -> Data {
        let reasons = [200: "OK", 302: "Found", 308: "Permanent Redirect", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed",
                       411: "Length Required", 413: "Content Too Large", 421: "Misdirected Request", 431: "Request Header Fields Too Large", 500: "Internal Server Error"]
        var text = "HTTP/1.1 \(status) \(reasons[status] ?? "Status")\r\n"
        let defaults = [("X-Content-Type-Options", "nosniff"), ("X-Download-Options", "noopen"), ("X-Robots-Tag", "noindex, nofollow"), ("Referrer-Policy", "no-referrer"),
                        ("X-Frame-Options", "SAMEORIGIN"),
                        ("Content-Length", String(body.count)), ("Connection", "close")]
        for (name, value) in headers + defaults { text += "\(name): \(value)\r\n" }
        return Data((text + "\r\n").utf8) + (head ? Data() : body)
    }
}

/// A small HTTP/1.1 server.
/// shortcut: one request per connection, add keep-alive if page loads ever feel slow.
final class HTTPServer: Sendable {
    typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    private let listener: NWListener
    private let queue = DispatchQueue(label: "http", attributes: .concurrent)
    private let handler: Handler
    /// Browsers use 6 connections each, more than this is an attack or a bug.
    private static let maxConnections = 200
    private let connections = Mutex(0)

    init(port: UInt16, network: Bool, handler: @escaping Handler) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: network ? "0.0.0.0" : "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        listener = try NWListener(using: parameters)
        self.handler = handler
    }

    /// Returns when the port is open, throws if that fails, for example because the port is in use.
    func start() async throws {
        let states = AsyncStream<NWListener.State> { continuation in listener.stateUpdateHandler = { continuation.yield($0) } }
        listener.newConnectionHandler = { [self] in serve($0) }
        listener.start(queue: queue)
        for await state in states {
            switch state {
            case .ready: return
            case .failed(let error), .waiting(let error): listener.cancel(); throw error
            default: continue
            }
        }
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        let accepted = connections.withLock { count in
            guard count < Self.maxConnections else { return false }
            count += 1
            return true
        }
        guard accepted else { return connection.cancel() }
        connection.start(queue: queue)
        let reader = Task {
            defer { connections.withLock { $0 -= 1 } }
            var data = Data()
            while true {
                switch HTTPRequest.parse(data) {
                case .incomplete:
                    guard let chunk = await receive(connection) else { connection.cancel(); return }
                    data += chunk
                case .invalid(let status):
                    return send(HTTPResponse(status, ""), on: connection)
                case .complete(var request):
                    if case .hostPort(let host, _) = connection.endpoint { request.client = String("\(host)".prefix { $0 != "%" }) }
                    return send(await handler(request), on: connection, head: request.method == "HEAD")
                }
            }
        }
        // browsers open connections in advance and may never use them
        Task { try? await Task.sleep(for: .seconds(60)); reader.cancel(); connection.cancel() }
    }

    private func receive(_ connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in continuation.resume(returning: data) }
        }
    }

    private func send(_ response: HTTPResponse, on connection: NWConnection, head: Bool = false) {
        connection.send(content: response.serialized(head: head), contentContext: .finalMessage, completion: .contentProcessed { _ in connection.cancel() })
    }
}
