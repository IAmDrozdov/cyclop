import Foundation
import Testing
@testable import Cyclop

/// Сквозная проверка с настоящим dota-autoq на записанных кадрах: Dota не открывается, мышь не
/// двигается. Идёт только с `CYCLOP_DOTA_REPLAY` (папка кадров до принятого матча); как их
/// сделать, в docs/architecture.md, «Dota». `CYCLOP_DOTA_DRAFT` — кадры до выбранного Bounty
/// Hunter, `CYCLOP_DOTA_QUEUE` — папка, где поиск не кончается, `CYCLOP_DOTA_CONFIG` — конфиг отдельного экземпляра сервиса.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CYCLOP_DOTA_REPLAY"] != nil))
struct DotaServiceTests {
    private static let environment = ProcessInfo.processInfo.environment

    private static func bench(_ folder: String) -> (store: DotaStore, ears: DotaStoreTests.Ears) {
        let config = environment["CYCLOP_DOTA_CONFIG"].map { URL(fileURLWithPath: $0) } ?? DotaConfig.file
        let ears = DotaStoreTests.Ears()
        let store = DotaStore(
            client: DotaClient(configFile: config), announcer: ears, source: "replay:\(folder)")
        return (store, ears)
    }

    private static func until(_ seconds: Int, _ done: () -> Bool) async {
        for _ in 0..<(seconds * 50) where !done() { try? await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func aReplayedMatchIsFollowedToTheAccept() async throws {
        let (store, ears) = Self.bench(try #require(Self.environment["CYCLOP_DOTA_REPLAY"]))
        store.findMatch()
        await Self.until(60) { store.problem != nil || store.session?.hasEnded == true }
        #expect(store.problem == nil)
        #expect(store.session?.transitions.map(\.toState) == [.ensureClient, .startSearch, .queueing, .matchFound, .accepted, .idle])
        #expect(store.session?.outcome == .accepted)
        #expect(ears.news == [.accepted, .started])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYCLOP_DOTA_DRAFT"] != nil))
    func aReplayedDraftIsFollowedToTheHero() async throws {
        let (store, ears) = Self.bench(try #require(Self.environment["CYCLOP_DOTA_DRAFT"]))
        store.settings.mode = .turbo
        store.settings.put("bounty_hunter", into: 0)
        store.settings.put("zuus", into: 2)
        store.findMatch()
        await Self.until(120) { store.problem != nil || store.session?.hasEnded == true }
        #expect(store.problem == nil)
        #expect(store.session?.mode == "turbo")
        #expect(store.session?.heroList == ["bounty_hunter", "zuus"])
        #expect(store.session?.transitions.map(\.toState).suffix(5) == [.accepted, .drafting, .picking, .picked, .idle])
        #expect(store.session?.outcome == .picked)
        #expect(ears.news == [.willPick, .picked("Bounty Hunter")])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CYCLOP_DOTA_QUEUE"] != nil))
    func aReplayedQueueIsStopped() async throws {
        let (store, ears) = Self.bench(try #require(Self.environment["CYCLOP_DOTA_QUEUE"]))
        store.findMatch()
        await Self.until(30) { store.canStop || store.problem != nil }
        #expect(store.canStop)
        store.stopSearch()
        await Self.until(60) { store.step == nil }
        #expect(store.stopRefusal == nil)
        #expect(store.session?.outcome == .cancelled)
        #expect(ears.news.isEmpty)
    }
}
