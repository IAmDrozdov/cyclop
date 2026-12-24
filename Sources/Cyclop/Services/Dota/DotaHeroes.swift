import AppKit

/// A hero as the service knows it: `key` is Valve's own name (Zeus is `zuus`).
struct DotaHero: Decodable, Hashable, Identifiable, Sendable {
    let key: String
    let name: String
    var id: String { key }
}

/// The game's heroes with their portraits, both bundled by `Scripts/bundle.sh`. The list is the
/// service's own file, so a hero picked here is one it can find; `Scripts/heroes.py` updates it.
enum DotaHeroes {
    static let all = load(Bundle.main.url(forResource: "heroes", withExtension: "json"))
    private static let byKey = Dictionary(all.map { ($0.key, $0) }) { first, _ in first }

    static func load(_ file: URL?) -> [DotaHero] {
        guard let file, let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([DotaHero].self, from: data)) ?? []
    }

    /// One the list lacks goes by its key.
    static func hero(_ key: String) -> DotaHero { byKey[key] ?? DotaHero(key: key, name: key) }

    /// The heroes a query means, the likeliest first: by the start of the name or of a word in it,
    /// by initials (`cm`), by the old name in the key (`furion`), in either keyboard layout.
    static func matching(_ query: String, in heroes: [DotaHero] = all) -> [DotaHero] {
        let isCyrillic = query.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) }
        let wanted = letters(isCyrillic ? KeyboardLayout.retype(query) : query)
        guard !wanted.isEmpty else { return query.allSatisfy(\.isWhitespace) ? heroes : [] }
        let ranked = heroes.compactMap { hero in rank(hero, wanted).map { (hero, $0) } }
        return (0...3).flatMap { rank in ranked.filter { $0.1 == rank }.map(\.0) }
    }

    private static func rank(_ hero: DotaHero, _ wanted: String) -> Int? {
        let words = hero.name.split { $0 == " " || $0 == "-" }.map { letters(String($0)) }
        let initials = String(words.compactMap(\.first))
        let name = words.joined()
        if name.hasPrefix(wanted) || (words.count > 1 && initials == wanted) { return 0 }
        if words.contains(where: { $0.hasPrefix(wanted) }) { return 1 }
        if name.contains(wanted) { return 2 }
        return letters(hero.key).contains(wanted) ? 3 : nil
    }

    private static func letters(_ text: String) -> String {
        text.lowercased().filter { $0.isASCII && $0.isLetter }
    }

    @MainActor private static var portraits: [String: NSImage] = [:]

    @MainActor static func portrait(of key: String) -> NSImage? {
        if let ready = portraits[key] { return ready }
        let file = Bundle.main.url(forResource: key, withExtension: "jpg", subdirectory: "Heroes")
        guard let image = file.flatMap(NSImage.init(contentsOf:)) else { return nil }
        portraits[key] = image
        return image
    }
}
