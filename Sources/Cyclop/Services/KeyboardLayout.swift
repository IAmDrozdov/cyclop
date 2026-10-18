import Foundation

/// Text typed in the wrong layout, retyped key for key in the other one:
/// ABC ↔ Russian – PC. U.S. matches ABC on every key here, so it works too.
enum KeyboardLayout {
    /// What each ABC key types in Russian – PC, unshifted and shifted. Keys
    /// that type the same in both (digits, `!`, `%`, `*`, `(`, `)`, `\`) are left out.
    private static let abcKeys = "`qwertyuiop[]asdfghjkl;'zxcvbnm,./~QWERTYUIOP{}|ASDFGHJKL:\"ZXCVBNM<>?@#$^&"
    private static let russianKeys = "ёйцукенгшщзхъфывапролджэячсмитьбю.ЁЙЦУКЕНГШЩЗХЪ/ФЫВАПРОЛДЖЭЯЧСМИТЬБЮ,\"№;:?"

    private static let toRussian = Dictionary(uniqueKeysWithValues: zip(abcKeys, russianKeys))
    private static let toABC = Dictionary(uniqueKeysWithValues: zip(russianKeys, abcKeys))

    /// Mostly Cyrillic goes to ABC, everything else to Russian; a character
    /// the chosen table lacks passes through.
    static func retype(_ text: String) -> String {
        let table = isMostlyCyrillic(text) ? toABC : toRussian
        return String(text.map { table[$0] ?? $0 })
    }

    private static func isMostlyCyrillic(_ text: String) -> Bool {
        var balance = 0
        for scalar in text.unicodeScalars {
            if (0x0400...0x04FF).contains(scalar.value), scalar.properties.isAlphabetic {
                balance += 1
            } else if scalar.isASCII, scalar.properties.isAlphabetic {
                balance -= 1
            }
        }
        return balance > 0
    }
}
