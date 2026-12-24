import Foundation

/// Which match to search for; the raw values are the service's presets.
enum DotaMode: String, CaseIterable, Sendable { case ranked, turbo }

/// A Ranked role, in the order of Dota's own list; the raw values are the service's.
enum DotaRole: String, CaseIterable, Sendable {
    case hardSupport = "hard_support"
    case support
    case offLane = "off_lane"
    case midLane = "mid_lane"
    case safeLane = "safe_lane"
}

/// What the tab asks for with a press: the mode, the roles, and up to three heroes, the most wanted first.
struct DotaSettings: Equatable, Sendable {
    static let slotCount = 3

    var mode = DotaMode.ranked
    /// For Ranked only. With none, Dota keeps the roles that are ticked in it.
    var roles: Set<DotaRole> = []
    /// Hero keys. An empty slot keeps its place: clearing the first does not move the others.
    private(set) var slots = [String?](repeating: nil, count: slotCount)

    /// Without heroes the service leaves the pick to the owner.
    var heroes: [String] { slots.compactMap { $0 } }

    /// A hero already in another slot trades places with the one here.
    mutating func put(_ hero: String, into slot: Int) {
        if let other = slots.firstIndex(of: hero) { slots[other] = slots[slot] }
        slots[slot] = hero
    }

    mutating func clear(_ slot: Int) { slots[slot] = nil }

    func search(source: String) -> DotaSearch {
        DotaSearch(preset: mode.rawValue, source: source, heroList: heroes, roles: mode == .ranked ? roleKeys : [])
    }

    private var roleKeys: [String] { DotaRole.allCases.filter(roles.contains).map(\.rawValue) }
}

extension DotaSettings {
    /// The file is edited by hand: an unknown mode, role or hero and a repeated one read as none.
    init(_ config: ConfigStore.Dota, known: [DotaHero] = DotaHeroes.all) {
        self.init()
        mode = DotaMode(rawValue: config.mode) ?? mode
        roles = Set(config.roles.compactMap(DotaRole.init))
        for (slot, key) in config.heroes.prefix(Self.slotCount).enumerated() {
            guard !slots.contains(key), known.isEmpty ? !key.isEmpty : known.contains(where: { $0.key == key }) else { continue }
            slots[slot] = key
        }
    }

    var config: ConfigStore.Dota { .init(mode: mode.rawValue, heroes: slots.map { $0 ?? "" }, roles: roleKeys) }
}
