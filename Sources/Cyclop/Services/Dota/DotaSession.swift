import Foundation

/// What the dota-autoq service says about a search, as far as Cyclop reads it.
enum DotaState: String, Decodable, Sendable {
    case idle
    case ensureClient = "ensure_client"
    case startSearch = "start_search"
    case queueing
    case matchFound = "match_found"
    case accepted
    /// In the match, waiting for the owner's turn to pick.
    case drafting
    /// The transition's `detail` names the hero; none is a random one.
    case picking
    case picked
    case cancelled
    /// One a newer service has added.
    case unknown

    init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

enum DotaOutcome: String, Decodable, Sendable {
    case accepted, picked, unpicked, cancelled, failed, missed, interrupted, rehearsed
    case unknown

    init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

struct DotaTransition: Decodable, Equatable, Sendable {
    var sessionId: String
    var seq: Int
    var toState: DotaState
    var at: Date
    var trigger: String
    var detail: String?
}

/// One search, from the press to its end.
struct DotaSession: Decodable, Equatable, Sendable {
    var id: String
    var source: String
    var state: DotaState
    var startedAt: Date
    var endedAt: Date?
    var outcome: DotaOutcome?
    var transitions: [DotaTransition]
    var mode: String?
    /// Keys of the heroes to pick, the most wanted first.
    var heroList: [String]?
    /// The Ranked roles it asked for; none are the ones ticked in Dota.
    var roles: [String]?

    var hasEnded: Bool { endedAt != nil || outcome != nil }
    var lastSeq: Int { transitions.last?.seq ?? 0 }
    /// When the queue began; a requeue goes on with the same wait.
    var queuedAt: Date? { transitions.first { $0.toState == .queueing }?.at }
    /// Tells one found match from the next after a requeue.
    var lastMatch: Int { transitions.last { $0.toState == .matchFound }?.seq ?? 0 }
    /// At the end of an accepted match: whether the service saw its draft open. Before that a match
    /// can still fall through, so an end without it says nothing about the game.
    var sawStart: Bool { transitions.last?.trigger == "screen:in_match" }
    /// Whether the service was asked to pick a hero too.
    var picksHero: Bool { heroList?.isEmpty == false }
    /// The hero it is picking, or has picked; a nil name is a random one, or one it could not read.
    var pick: DotaTransition? { transitions.last { $0.toState == .picking || $0.toState == .picked } }
    /// A search in the real Dota, not a replay of saved frames.
    var isLive: Bool { source == "live" || source.hasPrefix("live:") }
}

struct DotaStatus: Decodable, Equatable, Sendable {
    /// The running session, or the last one.
    var session: DotaSession?
}

struct DotaHealth: Decodable, Equatable, Sendable {
    var missingPermissions: [String]
}

/// What to search for: the whole body of the request that starts a session.
struct DotaSearch: Encodable, Equatable, Sendable {
    var preset = "ranked"
    var source = "live"
    var heroList: [String] = []
    /// Ranked roles; an empty list leaves them as they are ticked in Dota.
    var roles: [String] = []
}

enum DotaWire {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = date(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a date: \(text)")
            }
            return date
        }
        return decoder
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }

    /// ISO 8601 with microseconds, which the service leaves out when they are zero.
    static func date(_ text: String) -> Date? {
        let fraction = text.firstMatch(of: /\.\d+/)
        guard let whole = try? Date(text.replacing(/\.\d+/, with: ""), strategy: .iso8601) else { return nil }
        return whole.addingTimeInterval(fraction.flatMap { Double("0\($0.output)") } ?? 0)
    }
}
