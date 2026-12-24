import Foundation

enum DotaError: Error, Equatable {
    /// Nobody answers, or the service has not written its config yet.
    case unreachable
    case unauthorized
    case notFound(String)
    case conflict(String)
    case invalid(String)
    /// The service itself is broken, by its own code: it needs installing again.
    case broken(Int)
    case other(String)

    init(status: Int, detail: String) {
        switch status {
        case 401: self = .unauthorized
        case 404: self = .notFound(detail)
        case 409: self = .conflict(detail)
        case 422: self = .invalid(detail)
        case 500...: self = .broken(status)
        default: self = .other(detail.isEmpty ? "HTTP \(status)" : detail)
        }
    }
}

enum DotaSignal: Equatable, Sendable {
    /// The stream has just begun or could not be read: ask for the session, events before this are gone.
    case catchUp
    case transition(DotaTransition)
}

/// The store's only way to the service.
protocol DotaConnecting: Sendable {
    func health() async throws -> DotaHealth
    func start(_ search: DotaSearch) async throws -> DotaSession
    func status() async throws -> DotaStatus
    func cancel() async throws -> DotaSession
    /// The request goes out at once; the stream ends or throws when the connection does.
    func signals() -> AsyncThrowingStream<DotaSignal, Error>
    /// Has launchd start the service if it is not running.
    func wake() async
}

/// Where the service listens and the token it wants, read from its own config at every request.
struct DotaConfig: Equatable {
    var port: Int
    var token: String

    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("dota-autoq/config.toml")

    /// The `[api]` table; nil without a token.
    init?(toml: String) {
        var table = ""
        var values: [String: String] = [:]
        for line in toml.split(whereSeparator: \.isNewline) {
            if let header = line.firstMatch(of: /^\s*\[\s*([^\[\]]+?)\s*\]/) {
                table = String(header.1)
            } else if table == "api", let pair = line.firstMatch(of: /^\s*(\w+)\s*=\s*(?:"([^"]*)"|'([^']*)'|(\w+))/) {
                values[String(pair.1)] = String(pair.2 ?? pair.3 ?? pair.4 ?? "")
            }
        }
        guard let token = values["token"], !token.isEmpty else { return nil }
        self.token = token
        port = values["port"].flatMap(Int.init) ?? 8765
    }
}

/// The service over HTTP on 127.0.0.1.
struct DotaClient: DotaConnecting {
    static let label = "dev.autoq.daemon"

    var configFile = DotaConfig.file
    var session = DotaClient.makeSession()

    /// No proxy: the token must not leave the Mac by way of one.
    static func makeSession(_ configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
        configuration.connectionProxyDictionary = [:]
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }

    func health() async throws -> DotaHealth { try await send("GET", "/health", timeout: 5) }

    func start(_ search: DotaSearch) async throws -> DotaSession {
        try await send("POST", "/session", body: DotaWire.encoder().encode(search), timeout: 30)
    }

    func status() async throws -> DotaStatus { try await send("GET", "/session", timeout: 5) }

    /// The service clicks Cancel in Dota and waits to see it work.
    func cancel() async throws -> DotaSession { try await send("POST", "/session/cancel", timeout: 90) }

    func signals() -> AsyncThrowingStream<DotaSignal, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    // A ping comes every 15 s, so a longer silence is a dead connection.
                    let request = try request("GET", "/events", timeout: 40)
                    // Returns with the first byte and not with the headers: up to one ping after connecting.
                    let (bytes, response) = try await session.bytes(for: request)
                    guard Self.status(of: response) == 200 else {
                        throw DotaError(status: Self.status(of: response), detail: "")
                    }
                    continuation.yield(.catchUp)
                    var parser = DotaEventParser()
                    var line = Data()
                    for try await byte in bytes {
                        guard byte == UInt8(ascii: "\n") else { line.append(byte); continue }
                        if let signal = parser.take(line: String(decoding: line, as: UTF8.self)) {
                            continuation.yield(signal)
                        }
                        line.removeAll(keepingCapacity: true)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.readable(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func wake() async {
        // Not waited for: launchctl can hang while the old process is still stopping.
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["kickstart", "gui/\(getuid())/\(Self.label)"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return }
            process.waitUntilExit()
        }
    }

    // MARK: - HTTP

    private func request(_ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval) throws -> URLRequest {
        guard let text = try? String(contentsOf: configFile, encoding: .utf8), let config = DotaConfig(toml: text),
            let url = URL(string: "http://127.0.0.1:\(config.port)\(path)")
        else { throw DotaError.unreachable }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func send<Answer: Decodable>(
        _ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval
    ) async throws -> Answer {
        let request = try request(method, path, body: body, timeout: timeout)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.readable(error)
        }
        let status = Self.status(of: response)
        guard (200..<300).contains(status) else {
            throw DotaError(status: status, detail: Self.detail(of: data))
        }
        do {
            return try DotaWire.decoder().decode(Answer.self, from: data)
        } catch {
            NSLog("Cyclop: cannot read the answer of dota-autoq to \(method) \(path): \(error)")
            throw DotaError.other(localized("the service's answer could not be read"))
        }
    }

    private static func status(of response: URLResponse) -> Int { (response as? HTTPURLResponse)?.statusCode ?? 0 }

    private static func readable(_ error: Error) -> Error {
        if error is DotaError || error is CancellationError { return error }
        return (error as? URLError)?.code == .cancelled ? CancellationError() : DotaError.unreachable
    }

    /// `detail` is a sentence, or a list of what is wrong with each field of the request.
    static func detail(of data: Data) -> String {
        struct Sentence: Decodable { var detail: String }
        struct Fields: Decodable {
            struct Field: Decodable { var msg: String }
            var detail: [Field]
        }
        if let answer = try? JSONDecoder().decode(Sentence.self, from: data) { return answer.detail }
        if let answer = try? JSONDecoder().decode(Fields.self, from: data) {
            return answer.detail.map(\.msg).joined(separator: "; ")
        }
        return ""
    }
}

/// Server-sent events line by line; only transitions come out.
struct DotaEventParser {
    private var event = ""
    private var data: [String] = []

    mutating func take(line raw: String) -> DotaSignal? {
        let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
        guard !line.isEmpty else {
            defer { event = ""; data = [] }
            guard event == "transition" else { return nil }
            let transition = try? DotaWire.decoder().decode(DotaTransition.self, from: Data(data.joined(separator: "\n").utf8))
            return transition.map(DotaSignal.transition) ?? .catchUp
        }
        let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let value = parts.count > 1 ? String(parts[1].hasPrefix(" ") ? parts[1].dropFirst() : parts[1]) : ""
        switch parts[0] {
        case "event": event = value
        case "data": data.append(value)
        default: break
        }
        return nil
    }
}
