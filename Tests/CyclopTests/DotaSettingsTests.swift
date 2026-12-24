import Foundation
import Testing
@testable import Cyclop

/// Тесты на выбор героев: слоты и их порядок, чтение из config.json, поиск по имени.
/// Список героев берётся из файла сервиса в репозитории: бандла у тестов нет.
struct DotaSettingsTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let heroes = DotaHeroes.load(root.appendingPathComponent("dota-autoq/src/autoq/heroes.json"))

    private func found(_ query: String) -> [String] { DotaHeroes.matching(query, in: Self.heroes).map(\.key) }

    // MARK: - Слоты

    @Test func anEmptySlotKeepsItsPlaceAndIsNotSent() {
        var settings = DotaSettings()
        settings.put("axe", into: 0)
        settings.put("zuus", into: 2)
        #expect(settings.slots == ["axe", nil, "zuus"])
        #expect(settings.heroes == ["axe", "zuus"])
        settings.clear(0)
        #expect(settings.slots == [nil, nil, "zuus"])
    }

    @Test func aHeroFromAnotherSlotTradesPlaces() {
        var settings = DotaSettings()
        settings.put("axe", into: 0)
        settings.put("zuus", into: 1)
        settings.put("axe", into: 1)
        #expect(settings.slots == ["zuus", "axe", nil])
        settings.put("axe", into: 2)
        #expect(settings.slots == ["zuus", nil, "axe"])
        settings.put("axe", into: 2)
        #expect(settings.slots == ["zuus", nil, "axe"])
    }

    // MARK: - Роли

    @Test func theRolesAreSentInDotasOrderAndOnlyForRanked() {
        var settings = DotaSettings()
        #expect(settings.search(source: "live").roles.isEmpty)
        settings.roles = [.safeLane, .support]
        #expect(settings.search(source: "live").roles == ["support", "safe_lane"])
        settings.mode = .turbo
        #expect(settings.search(source: "live").roles.isEmpty)
        settings.mode = .ranked
        #expect(settings.roles == [.support, .safeLane])
    }

    // MARK: - config.json

    @Test func theSettingsSurviveTheFile() throws {
        var settings = DotaSettings()
        settings.mode = .turbo
        settings.roles = [.safeLane, .hardSupport]
        settings.put("axe", into: 1)
        let file = try JSONEncoder().encode(settings.config)
        let read = try JSONDecoder().decode(ConfigStore.Dota.self, from: file)
        #expect(DotaSettings(read, known: Self.heroes) == settings)
    }

    @Test func whatAHandEditGotWrongReadsAsEmpty() {
        let config = ConfigStore.Dota(mode: "allpick", heroes: ["axe", "axe", "nobody", "zuus"], roles: ["jungle", "mid_lane", "mid_lane"])
        let settings = DotaSettings(config, known: Self.heroes)
        #expect(settings.mode == .ranked)
        #expect(settings.slots == ["axe", nil, nil])
        #expect(settings.roles == [.midLane])
    }

    @Test func aFileWithoutTheKeysReadsAsTheDefault() throws {
        let read = try JSONDecoder().decode(ConfigStore.Dota.self, from: Data("{}".utf8))
        #expect(DotaSettings(read, known: Self.heroes) == DotaSettings())
    }

    // MARK: - Поиск

    @Test func everyHeroHasAPortrait() {
        #expect(Self.heroes.count > 120)
        for hero in Self.heroes {
            let file = Self.root.appendingPathComponent("Resources/Heroes/\(hero.key).jpg")
            #expect(FileManager.default.fileExists(atPath: file.path), "\(hero.name)")
        }
    }

    @Test(arguments: [
        ("axe", "axe"), ("am", "antimage"), ("anti-m", "antimage"), ("cm", "crystal_maiden"), ("QoP", "queenofpain"),
        ("mage", "antimage"), ("natures", "furion"), ("furion", "furion"), ("фчу", "axe"), ("ЯУГЫ", "zuus"), ("  lina ", "lina"),
    ])
    func aHeroIsFoundFirst(query: String, key: String) {
        #expect(found(query).first == key)
    }

    @Test func anEmptyQueryIsEveryHeroAndNonsenseIsNone() {
        #expect(found("").count == Self.heroes.count)
        #expect(found("  ").count == Self.heroes.count)
        for nonsense in ["qqq", "1", "б", "linф"] { #expect(found(nonsense).isEmpty, "\(nonsense)") }
    }
}
