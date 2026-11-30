import XCTest
@testable import G526CameraDrive

final class AnswerParserTests: XCTestCase {
    func testSpecificationExample() {
        let p = AnswerParser.parse("Soru 1, Denizli, Örgütsel Davranış")
        XCTAssertEqual(p.number, 1)
        XCTAssertEqual(p.option, "Denizli")
        XCTAssertEqual(p.text, "Örgütsel Davranış")
        XCTAssertEqual(p.spoken, "Soru 1, Denizli, Örgütsel Davranış")
    }

    func testMarkdownAndDashSeparatorsAreNormalized() {
        let p = AnswerParser.parse("**Soru 12 - Ceyhan - Marketing mix**")
        XCTAssertEqual(p.number, 12)
        XCTAssertEqual(p.option, "Ceyhan")
        XCTAssertEqual(p.text, "Marketing mix")
        XCTAssertEqual(p.spoken, "Soru 12, Ceyhan, Marketing mix")
    }

    func testBracketedFormatFromThePrompt() {
        let p = AnswerParser.parse("[Soru 3] - [Bursa] - [Rekabet stratejisi]")
        XCTAssertEqual(p.number, 3)
        XCTAssertEqual(p.option, "Bursa")
        XCTAssertEqual(p.text, "Rekabet stratejisi")
    }

    func testOptionOnly() {
        let p = AnswerParser.parse("Soru 3: Adana")
        XCTAssertEqual(p.number, 3)
        XCTAssertEqual(p.option, "Adana")
        XCTAssertEqual(p.text, "")
        XCTAssertEqual(p.spoken, "Soru 3, Adana")
    }

    func testOnlyTheFirstLineIsUsed() {
        let p = AnswerParser.parse("\n\nSoru 2, Erzurum, Motivasyon\nÇünkü açıklama burada.")
        XCTAssertEqual(p.number, 2)
        XCTAssertEqual(p.spoken, "Soru 2, Erzurum, Motivasyon")
    }

    func testHyphenInsideTheAnswerTextIsKept() {
        let p = AnswerParser.parse("Soru 4, Denizli, Çok-boyutlu analiz")
        XCTAssertEqual(p.option, "Denizli")
        XCTAssertEqual(p.text, "Çok-boyutlu analiz")
    }

    func testMissingNumberKeepsOptionAndText() {
        let p = AnswerParser.parse("Erzurum, Kalite yönetimi")
        XCTAssertNil(p.number)
        XCTAssertEqual(p.option, "Erzurum")
        XCTAssertEqual(p.text, "Kalite yönetimi")
        XCTAssertEqual(p.spoken, "Erzurum, Kalite yönetimi")
    }

    func testNumberWithDotAndNoWord() {
        let p = AnswerParser.parse("7. Adana, Pazarlama")
        XCTAssertEqual(p.number, 7)
        XCTAssertEqual(p.option, "Adana")
        XCTAssertEqual(p.text, "Pazarlama")
    }

    func testUnparseableLineIsSpokenAsIs() {
        let p = AnswerParser.parse("Emin değilim")
        XCTAssertNil(p.number)
        XCTAssertEqual(p.spoken, "Emin değilim")
    }

    func testEmptyInput() {
        let p = AnswerParser.parse("  \n ")
        XCTAssertNil(p.number)
        XCTAssertEqual(p.spoken, "")
    }

    /// Gerçek sınama 26.11.2026 (ALES 2023/3): cevabı -39 ve -1/3 olan sorular "39" ve "1/3" diye yazılıp okundu; değerin hemen önündeki tire
    /// ayraç sanılıp atılıyordu. Kullanıcı 30.11.2026: "program eksileri tanımıyor"
    func testTheMinusSignInFrontOfTheAnswerIsKept() {
        let cases: [(raw: String, option: String, text: String)] = [
            ("Soru 10, Ceyhan, -39", "Ceyhan", "-39"),
            ("Soru 11, Ceyhan,-1/3", "Ceyhan", "-1/3"),
            ("Soru 10, Ceyhan, −39", "Ceyhan", "-39"),          // U+2212
            ("Soru 12: Ceyhan: –7", "Ceyhan", "-7"),            // kısa uzun tire
            ("Soru 10, Ceyhan -39", "Ceyhan", "-39"),
            ("Soru 10, Ceyhan −39", "Ceyhan", "-39"),
            ("Soru 3, Bursa, -0,4", "Bursa", "-0,4"),
            ("Soru 9: Bursa: -√2", "Bursa", "-√2"),
            ("Soru 9, Bursa, -x + 3", "Bursa", "-x + 3"),
            ("Soru 5, Adana, -a/b", "Adana", "-a/b"),
            ("Soru 5, Adana, -(x+1)", "Adana", "-(x+1)"),
            ("Soru 7, Bursa, -2x + 1", "Bursa", "-2x + 1"),
            ("Soru 6, Denizli, a < -2", "Denizli", "a < -2"),
            ("Soru 4, Adana, (-2, 3)", "Adana", "(-2, 3)")
        ]
        for item in cases {
            let parsed = AnswerParser.parse(item.raw)
            XCTAssertEqual(parsed.option, item.option, item.raw)
            XCTAssertEqual(parsed.text, item.text, item.raw)
            XCTAssertEqual(parsed.spoken, "Soru \(parsed.number ?? 0), \(item.option), \(item.text)", item.raw)
        }
        XCTAssertEqual(AnswerParser.parse("Soru 3, -5").spoken, "Soru 3, -5", "Şıksız sorunun eksi cevabı")
        XCTAssertEqual(AnswerParser.parse("5. soru, Denizli, -8").spoken, "Soru 5, Denizli, -8")
    }

    /// Tire ayraç olarak kullanıldıysa sayı artı kalır; aralıklar, sözcükler ve şık harfi değişmez
    func testADashUsedAsASeparatorIsNotAMinusSign() {
        XCTAssertEqual(AnswerParser.parse("Soru 4 - Denizli - 39").spoken, "Soru 4, Denizli, 39")
        XCTAssertEqual(AnswerParser.parse("Soru 4-Denizli-39").text, "39")
        XCTAssertEqual(AnswerParser.parse("Soru 5, Adana, – 12").text, "12", "Tire ile sayı arasında boşluk varsa ayraçtır")
        XCTAssertEqual(AnswerParser.parse("Soru 10, Ceyhan, - 39").text, "39")
        XCTAssertEqual(AnswerParser.parse("Soru 7, Erzurum, 3-5").text, "3-5")
        XCTAssertEqual(AnswerParser.parse("Soru 7, Bursa, x-y").text, "x-y")
        XCTAssertEqual(AnswerParser.parse("Soru 13, Ceyhan, - Örgütsel").text, "Örgütsel")
        XCTAssertEqual(AnswerParser.parse("Soru 13, Ceyhan, -Örgütsel Davranış").text, "Örgütsel Davranış", "Sözcüğün önündeki tire eksi değildir")
        XCTAssertEqual(AnswerParser.parse("Soru 2, Bursa, Yönetim -").text, "Yönetim")
        XCTAssertEqual(AnswerParser.parse("Soru 3 - 5").spoken, "Soru 3, 5")
        XCTAssertEqual(AnswerParser.parse("Soru 3-5").spoken, "Soru 3, 5")
        XCTAssertEqual(AnswerParser.parse("Soru 4 -A").option, "A", "Şık harfi eksi sayılmaz")
        XCTAssertEqual(AnswerParser.parse("Soru 6, Ceyhan, +, +").text, "+, +")
        XCTAssertEqual(AnswerParser.parse("Soru 1 - Adana").spoken, "Soru 1, Adana")
    }

    /// Gerçek sınama 29.11.2026 (ALES, a, b ve c'nin işaretleri): cevap "+, +, −" iken "+, +" yazıldı; sondaki eksi ayraç sanılıp atılıyordu
    func testTheSignsInASignListAreAllKept() {
        XCTAssertEqual(AnswerParser.parse("Soru 6, Ceyhan, +, +, −").text, "+, +, -")
        XCTAssertEqual(AnswerParser.parse("Soru 6, Ceyhan, +, +, −").spoken, "Soru 6, Ceyhan, +, +, -")
        XCTAssertEqual(AnswerParser.parse("Soru 6, Erzurum, −, +, +").text, "-, +, +")
        XCTAssertEqual(AnswerParser.parse("Soru 6, Bursa, -, +, -").text, "-, +, -")
        XCTAssertEqual(AnswerParser.parse("Soru 6, Ceyhan: + + -").text, "+, +, -")
        XCTAssertEqual(AnswerParser.parse("Soru 6, Ceyhan, +,+,–").text, "+, +, -")
        XCTAssertEqual(AnswerParser.parse("Soru 6, Ceyhan, -, -").text, "-, -")
        XCTAssertEqual(AnswerParser.parse("Soru 6, Ceyhan, +, +").text, "+, +")
        // Tek tire ve sözcükten sonraki tire ayraç kalır
        XCTAssertEqual(AnswerParser.parse("Soru 7, Adana, -").text, "")
        XCTAssertEqual(AnswerParser.parse("Soru 2, Bursa, Yönetim -").text, "Yönetim")
        XCTAssertEqual(AnswerParser.parse("Soru 10, Ceyhan, -39").text, "-39")
        // Seslendirme: "artı, artı, eksi"
        XCTAssertEqual(SpokenText.forVoice("Soru 6, Ceyhan, +, +, -"), "Soru 6, Ceyhan, artı, artı, eksi")
        XCTAssertEqual(SpokenText.forVoice("Soru 6, Erzurum, -, +, +"), "Soru 6, Erzurum, eksi, artı, artı")
        XCTAssertEqual(SpokenText.forVoice("Soru 9, Bursa, -x + 3"), "Soru 9, Bursa, eksi x + 3")
        XCTAssertEqual(SpokenText.forVoice("Sonuç -"), "Sonuç -")
    }

    /// Telefonun sesi tireyi okumaz: seslendirilirken değerin önündeki eksi "eksi" diye söylenir; yazıda "-" kalır
    func testTheMinusSignIsSpokenAsEksi() {
        XCTAssertEqual(SpokenText.forVoice("Soru 10, Ceyhan, -39"), "Soru 10, Ceyhan, eksi 39")
        XCTAssertEqual(SpokenText.forVoice("Soru 11, Ceyhan, -1/3"), "Soru 11, Ceyhan, eksi 1/3")
        XCTAssertEqual(SpokenText.forVoice("Soru 6, Bursa, −7"), "Soru 6, Bursa, eksi 7")
        XCTAssertEqual(SpokenText.forVoice("Soru 9, Bursa, -x + 3"), "Soru 9, Bursa, eksi x + 3")
        XCTAssertEqual(SpokenText.forVoice("Soru 5, Adana, -(x+1)"), "Soru 5, Adana, eksi (x+1)")
        XCTAssertEqual(SpokenText.forVoice("Soru 6, Denizli, a < -2"), "Soru 6, Denizli, a < eksi 2")
        XCTAssertEqual(SpokenText.forVoice("Soru 4, Adana, (-2, 3)"), "Soru 4, Adana, (eksi 2, 3)")
        XCTAssertEqual(SpokenText.forVoice("Soru 3, -5"), "Soru 3, eksi 5")
        // Aralık, ayraç tiresi ve sözcük tiresi olduğu gibi kalır
        XCTAssertEqual(SpokenText.forVoice("Soru 7, Erzurum, 3-5"), "Soru 7, Erzurum, 3-5")
        XCTAssertEqual(SpokenText.forVoice("2020 - 2021"), "2020 - 2021")
        XCTAssertEqual(SpokenText.forVoice("Soru 4, Denizli, Çok-boyutlu analiz"), "Soru 4, Denizli, Çok-boyutlu analiz")
        XCTAssertEqual(SpokenText.forVoice("Soru 13, Ceyhan, -Örgütsel"), "Soru 13, Ceyhan, -Örgütsel")
        XCTAssertEqual(SpokenText.forVoice("Birinci sayfa tamam. Sonraki sayfaya geçin."), "Birinci sayfa tamam. Sonraki sayfaya geçin.")
    }
}
