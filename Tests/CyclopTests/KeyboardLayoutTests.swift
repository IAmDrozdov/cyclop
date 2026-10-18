import Testing
@testable import Cyclop

/// Текст, набранный не в той раскладке, перебивается по клавишам: ABC ↔ Русская – ПК.
struct KeyboardLayoutTests {
    @Test func latinGibberishBecomesTheRussianItWasMeantToBe() {
        #expect(KeyboardLayout.retype("ghbdtn? rfr ltkf&") == "привет, как дела?")
    }

    @Test func cyrillicGibberishBecomesTheEnglishItWasMeantToBe() {
        #expect(KeyboardLayout.retype("руддщ") == "hello")
        #expect(KeyboardLayout.retype("привет, как дела?") == "ghbdtn? rfr ltkf&")
    }

    @Test func punctuationGoesByKey() {
        // «/» на месте точки, «,» на месте «б».
        #expect(KeyboardLayout.retype("ns ult/ vs, ckjdj") == "ты где. мыб слово")
    }

    @Test func capitalsAndShiftSymbolsSurvive() {
        #expect(KeyboardLayout.retype("Ghbdtn") == "Привет")
        #expect(KeyboardLayout.retype("{jhjij") == "Хорошо")
        #expect(KeyboardLayout.retype("<>:\"|") == "БЮЖЭ/")
        #expect(KeyboardLayout.retype("БЮЖЭ/") == "<>:\"|")
    }

    @Test func yoAndTheShiftDigitRowMapBothWays() {
        #expect(KeyboardLayout.retype("`krf ~krf") == "ёлка Ёлка")
        #expect(KeyboardLayout.retype("ёлка Ёлка") == "`krf ~krf")
        #expect(KeyboardLayout.retype("ljv #5 @f$ f^ b&") == "дом №5 \"а; а: и?")
        #expect(KeyboardLayout.retype("дом №5 \"а; а: и?") == "ljv #5 @f$ f^ b&")
    }

    @Test func digitsSpacesLineBreaksAndEmojiPassThrough() {
        #expect(KeyboardLayout.retype("ghb 2024\n\tdtn 👋") == "при 2024\n\tвет 👋")
    }

    @Test func textWithNoLettersGoesToRussian() {
        // «?» — это «,» в русской раскладке, а цифры остаются.
        #expect(KeyboardLayout.retype("12? 34") == "12, 34")
        #expect(KeyboardLayout.retype("") == "")
    }

    @Test func theMajorityDecidesAndATieGoesToRussian() {
        // Три латинские против двух кириллических — всё в русскую.
        #expect(KeyboardLayout.retype("abc ая") == "фис ая")
        // Три кириллические против двух латинских — всё в ABC.
        #expect(KeyboardLayout.retype("абв ab") == "f,d ab")
        // Поровну — в русскую.
        #expect(KeyboardLayout.retype("ab ая") == "фи ая")
    }

    @Test func retypingTwiceGivesTheTextBack() {
        for text in ["ghbdtn? rfr ltkf&", "Ghbdtn, vbh! {jhjij/", "Привет, мир. Как дела?", "`~@#$^&"] {
            #expect(KeyboardLayout.retype(KeyboardLayout.retype(text)) == text)
        }
    }
}
