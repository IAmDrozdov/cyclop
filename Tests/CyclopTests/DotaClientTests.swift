import Foundation
import Testing
@testable import Cyclop

/// Тесты на `DotaClient`: конфиг сервиса, запросы и коды ответов, поток событий. Сети нет:
/// запросы перехватывает `URLProtocol`, у каждого теста свой порт.
struct DotaClientTests {
    // MARK: - Конфиг

    @Test func thePortAndTheTokenComeFromTheApiTableOnly() {
        let config = DotaConfig(toml: """
            display_profile = "x"
            token = "outside"
            [api] # local
            port = 9100 # changed
            token = "s3cret-_token"
            [presets.ranked]
            token = "another"
            port = 1
            """)
        #expect(config?.port == 9100)
        #expect(config?.token == "s3cret-_token")
    }

    @Test func thePortIs8765UnlessTheConfigSaysOtherwise() {
        #expect(DotaConfig(toml: "[api]\ntoken = 'single'")?.port == 8765)
        #expect(DotaConfig(toml: "[api]\ntoken = 'single'")?.token == "single")
        #expect(DotaConfig(toml: "[api]\nport = 8765") == nil)
        #expect(DotaConfig(toml: "") == nil)
    }

    // MARK: - Запросы

    final class Stub: URLProtocol, @unchecked Sendable {
        struct Answer { var status = 200; var body = "" }
        private static let lock = NSLock()
        nonisolated(unsafe) private static var answers: [Int: Answer] = [:]
        nonisolated(unsafe) private static var seen: [Int: [(request: URLRequest, body: String)]] = [:]
        nonisolated(unsafe) private static var nextPort = 20000

        static func port(answering answer: Answer) -> Int {
            lock.withLock {
                nextPort += 1
                answers[nextPort] = answer
                return nextPort
            }
        }

        static func requests(to port: Int) -> [(request: URLRequest, body: String)] { lock.withLock { seen[port] ?? [] } }

        override static func canInit(with request: URLRequest) -> Bool { true }
        override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let port = request.url!.port!
            var body = Data()
            if let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            }
            let answer = Self.lock.withLock { () -> Answer? in
                Self.seen[port, default: []].append((request, String(decoding: body, as: UTF8.self)))
                return Self.answers[port]
            }
            guard let answer else {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
                return
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private static func client(port: Int) throws -> DotaClient {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cyclop-dota-\(port)-\(UUID().uuidString).toml")
        try "[api]\nport = \(port)\ntoken = \"token-of-\(port)\"\n".write(to: file, atomically: true, encoding: .utf8)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return DotaClient(configFile: file, session: DotaClient.makeSession(configuration))
    }

    private static let running = """
        {"id":"abc","preset":"ranked","mode":"ranked","hero_list":[],"pick_timing":"early","source":"live","rehearsal":false,
        "state":"queueing","started_at":"2026-12-23T19:54:58Z","ended_at":null,"outcome":null,"transitions":[
        {"session_id":"abc","seq":1,"from_state":"idle","to_state":"ensure_client","at":"2026-12-23T19:54:58.528349Z","trigger":"command:start","frame":null,"detail":null},
        {"session_id":"abc","seq":2,"from_state":"start_search","to_state":"queueing","at":"2026-12-23T19:55:00.5Z","trigger":"screen:queue_searching","frame":"/x.png","detail":null}]}
        """

    @Test func theStartSendsThePresetTheSourceTheHeroesTheRolesAndTheTokenAndNoRehearsal() async throws {
        let port = Stub.port(answering: .init(status: 201, body: Self.running))
        let search = DotaSearch(preset: "ranked", heroList: ["axe", "zuus"], roles: ["support", "mid_lane"])
        let session = try await Self.client(port: port).start(search)
        #expect(session.state == .queueing)
        #expect(session.queuedAt == DotaWire.date("2026-12-23T19:55:00.500000Z"))
        let sent = try #require(Stub.requests(to: port).first)
        #expect(sent.request.url?.absoluteString == "http://127.0.0.1:\(port)/session")
        #expect(sent.request.httpMethod == "POST")
        #expect(sent.request.value(forHTTPHeaderField: "Authorization") == "Bearer token-of-\(port)")
        let body = try #require(try JSONSerialization.jsonObject(with: Data(sent.body.utf8)) as? NSDictionary)
        #expect(body == ["preset": "ranked", "source": "live", "hero_list": ["axe", "zuus"], "roles": ["support", "mid_lane"]])
    }

    /// Без героев уходит пустой список, а не пропуск: пропуск значил бы список из конфига сервиса.
    @Test func noHeroesAreSentAsAnEmptyList() throws {
        let body = String(decoding: try DotaWire.encoder().encode(DotaSearch()), as: UTF8.self)
        #expect(body.contains(#""hero_list":[]"#))
    }

    @Test func theDraftIsReadFromTheSession() throws {
        let body = """
            {"id":"abc","preset":"turbo","mode":"turbo","hero_list":["axe","zuus"],"pick_timing":"early","source":"live","rehearsal":false,
            "state":"picking","started_at":"2026-12-24T19:54:58Z","ended_at":null,"outcome":null,"transitions":[
            {"session_id":"abc","seq":6,"from_state":"accepted","to_state":"drafting","at":"2026-12-24T19:55:00Z","trigger":"screen:in_match","frame":null,"detail":null},
            {"session_id":"abc","seq":7,"from_state":"drafting","to_state":"picking","at":"2026-12-24T19:56:00Z","trigger":"turn","frame":null,"detail":"Axe"}]}
            """
        let session = try DotaWire.decoder().decode(DotaSession.self, from: Data(body.utf8))
        #expect(session.mode == "turbo")
        #expect(session.heroList == ["axe", "zuus"])
        #expect(session.picksHero)
        #expect(session.state == .picking)
        #expect(session.pick?.detail == "Axe")
    }

    @Test func theCancelWaitsAtLeastAMinute() async throws {
        let port = Stub.port(answering: .init(body: Self.running))
        _ = try await Self.client(port: port).cancel()
        let sent = try #require(Stub.requests(to: port).first?.request)
        #expect(sent.url?.path == "/session/cancel")
        #expect(sent.timeoutInterval >= 60)
    }

    @Test(arguments: [
        (401, #"{"detail":"missing or wrong bearer token"}"#, DotaError.unauthorized),
        (404, #"{"detail":"no session is running"}"#, .notFound("no session is running")),
        (409, #"{"detail":"session abc is already running"}"#, .conflict("session abc is already running")),
        (422, #"{"detail":"missing macOS permission: Accessibility"}"#, .invalid("missing macOS permission: Accessibility")),
        (422, #"{"detail":[{"loc":["body","x"],"msg":"Extra inputs are not permitted","type":"t"}]}"#, .invalid("Extra inputs are not permitted")),
        (500, "Internal Server Error", .broken(500)),
    ])
    func anErrorCarriesTheReasonOfTheService(status: Int, body: String, error: DotaError) async throws {
        let client = try Self.client(port: Stub.port(answering: .init(status: status, body: body)))
        await #expect(throws: error) { try await client.start(DotaSearch()) }
    }

    @Test func nobodyOnThePortAndNoConfigAreTheSameSilence() async throws {
        let client = try Self.client(port: 19999)
        await #expect(throws: DotaError.unreachable) { try await client.health() }
        let empty = DotaClient(configFile: URL(fileURLWithPath: "/nonexistent/config.toml"))
        await #expect(throws: DotaError.unreachable) { try await empty.status() }
    }

    @Test func missingPermissionsAndTheLastSessionAreRead() async throws {
        let health = try Self.client(port: Stub.port(answering: .init(
            body: #"{"status":"degraded","version":"0.1.0","state":"idle","missing_permissions":["Accessibility"]}"#)))
        #expect(try await health.health().missingPermissions == ["Accessibility"])
        let none = try Self.client(port: Stub.port(answering: .init(body: #"{"state":"idle","session":null}"#)))
        #expect(try await none.status().session == nil)
    }

    @Test func aStateAndAnOutcomeOfANewerServiceAreNotAnError() throws {
        let text = Self.running.replacingOccurrences(of: #""state":"queueing""#, with: #""state":"recovering""#)
            .replacingOccurrences(of: #""outcome":null"#, with: #""outcome":"abandoned""#)
        let session = try DotaWire.decoder().decode(DotaSession.self, from: Data(text.utf8))
        #expect(session.state == .unknown)
        #expect(session.outcome == .unknown)
    }

    // MARK: - Поток

    private static let event = """
        : ping\r
        \r
        event: transition\r
        data: {"session_id":"abc","seq":3,"from_state":"queueing","to_state":"match_found","at":"2026-12-23T19:55:01.045403Z","trigger":"screen:match_found","frame":null,"detail":null}\r
        id: abc:3\r
        \r

        """

    @Test func theStreamAsksForACatchUpFirstAndThenGivesTransitions() async throws {
        let client = try Self.client(port: Stub.port(answering: .init(body: Self.event)))
        var signals: [DotaSignal] = []
        for try await signal in client.signals() { signals.append(signal) }
        #expect(signals.count == 2)
        #expect(signals.first == .catchUp)
        guard case .transition(let next)? = signals.last else { Issue.record("no transition"); return }
        #expect(next.sessionId == "abc")
        #expect(next.seq == 3)
        #expect(next.toState == .matchFound)
    }

    @Test func aRefusedStreamThrowsTheReason() async throws {
        let client = try Self.client(port: Stub.port(answering: .init(status: 401)))
        await #expect(throws: DotaError.unauthorized) { for try await _ in client.signals() {} }
    }

    @Test func otherEventsAreSkippedAndAnUnreadableOneAsksForACatchUp() {
        var parser = DotaEventParser()
        #expect(["event: hello", "data: {}", ""].compactMap { parser.take(line: $0) }.isEmpty)
        #expect(["event: transition", "data: {broken", ""].compactMap { parser.take(line: $0) } == [.catchUp])
        #expect(["data: {}", ""].compactMap { parser.take(line: $0) }.isEmpty)
    }
}
