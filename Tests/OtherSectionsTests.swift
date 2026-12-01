import XCTest
@testable import G526CameraDrive

/// Aynı numaralı farklı sorular (kullanıcı kararları 2026-12-01): birinci bölüm bitmeden ikinci bölümün soruları taranınca aynı numaralı cevaplar
/// birbirinin üzerine yazılıyordu. Soru aynıysa yeni cevap eskisinin yerine geçer; soru farklıysa "Başka Bölüm 1…3" diye ayrıca saklanır.
/// Cevaplar dosyasında her satırın başında cevabın hangi bölüme ait olduğu yazar.
@MainActor
final class OtherSectionsTests: XCTestCase {
    private func harness() -> SessionHarness {
        let h = SessionHarness()
        h.settings.askMissingNumber = false
        h.settings.spokenProgress = false
        h.settings.smartResume = false
        return h
    }

    private func reply(_ number: Int, _ option: String, _ text: String, trace: String) -> GeminiReply {
        var reply = FakeAnswering.reply(number, option: option, text: text)
        reply.trace = trace
        return reply
    }

    private func transcript(_ h: SessionHarness) -> [String] {
        guard let folder = h.vm.sessionFolder,
              let text = try? String(contentsOf: folder.appendingPathComponent(AnswerLibrary.transcriptName), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    private let bees = "Arıların polen taşıması yüz milyon yıldır doğadaki || Arılar bal yapar"
    private let fraction = "3/5 − 2/3 işleminin sonucu kaçtır || −4"
    private let factorial = "7!·5!·3! / 16! işleminin sonucu kaçtır || 1/2"
    private let mirror = "İnsan sabah ayna karşısında giyeceğini seçerken aslında günün || Kıyafetin güzelliği"

    // MARK: Soru izi

    func testTheTraceIsCutFromTheAnswerLine() {
        let parsed = AnswerParser.parse("Soru 4, Denizli, Örgütsel Davranış || Aşağıdakilerden hangisi yönetimin işlevlerinden biri değildir || Planlama")
        XCTAssertEqual(parsed.number, 4)
        XCTAssertEqual(parsed.option, "Denizli")
        XCTAssertEqual(parsed.text, "Örgütsel Davranış")
        XCTAssertEqual(parsed.spoken, "Soru 4, Denizli, Örgütsel Davranış", "İz okunmaz")
        XCTAssertEqual(parsed.trace, "Aşağıdakilerden hangisi yönetimin işlevlerinden biri değildir || Planlama")
        XCTAssertEqual(AnswerParser.parse("Soru 4, Denizli, Örgütsel Davranış").trace, "", "İz yazılmadıysa boş")
        XCTAssertEqual(AnswerParser.parse("Soru 10, Ceyhan, -39 || x gerçel sayısı için || -39").text, "-39")
        let lines = AnswerParser.parseLines("Soru 1, Adana, A || Birinci sorunun başı || I\nSoru 2, Bursa, B || İkinci sorunun başı || II")
        XCTAssertEqual(lines.map { $0.spoken }, ["Soru 1, Adana, A", "Soru 2, Bursa, B"])
        XCTAssertEqual(lines.map { $0.trace }, ["Birinci sorunun başı || I", "İkinci sorunun başı || II"])
    }

    func testTheSameQuestionReadSlightlyDifferentlyIsTheSameQuestion() {
        XCTAssertEqual(QuestionTrace.compare(mirror, mirror), .same)
        XCTAssertEqual(QuestionTrace.compare(mirror, "insan sabah ayna karşısında giyeceğini seçerken aslında günün || Kıyafetin güzelliği"), .same, "Büyük harf ve işaret farkı")
        XCTAssertEqual(QuestionTrace.compare(mirror, "İnsan sabah ayna karsisinda giyecegini secerken aslinda günün anlamını || Kiyafetin guzelligi ile"), .same, "Türkçe harfler ve fazladan sözcük")
        XCTAssertEqual(QuestionTrace.compare(mirror, "sabah ayna karşısında giyeceğini seçerken aslında günün"), .same, "Başı kesik okunmuş, şık yazılmamış")
        XCTAssertEqual(QuestionTrace.compare(fraction, "(3/5) - (2/3) işleminin sonucu kaçtır? || -4"), .same, "Formül farklı yazılmış")
    }

    func testADifferentQuestionWithTheSameNumberIsDifferent() {
        XCTAssertEqual(QuestionTrace.compare(mirror, bees), .different)
        XCTAssertEqual(QuestionTrace.compare(fraction, bees), .different)
        XCTAssertEqual(QuestionTrace.compare(fraction, factorial), .different, "Kalıp aynı (işleminin sonucu kaçtır) ama A şıkları farklı")
        XCTAssertEqual(QuestionTrace.compare("Bu parçaya göre aşağıdakilerden hangisi söylenebilir || Estetik yönü belirli içeriklerin",
                                             "Bu parçaya göre aşağıdakilerden hangisi söylenebilir || Küresel romanların yerel kültürleri"), .different)
    }

    func testWithoutATraceNothingIsDecided() {
        XCTAssertNil(QuestionTrace.compare("", mirror))
        XCTAssertNil(QuestionTrace.compare(mirror, " || "))
        XCTAssertNil(QuestionTrace.compare("3", "3"), "Çok kısa iz karşılaştırılmaz")
    }

    // MARK: Yer kararı

    private func known(_ other: Int, _ trace: String, _ answer: String) -> OtherSections.Known {
        return OtherSections.Known(other: other, trace: trace, answer: answer)
    }

    func testTheFirstAnswerOfANumberIsTheSectionsOwn() {
        XCTAssertEqual(OtherSections.place(trace: mirror, answer: "Ceyhan x", known: []), .main(replacing: false))
    }

    func testTheSameQuestionAnsweredAgainReplacesTheOldAnswer() {
        // Kullanıcı 2026-12-01: "aynı soruyu ikinci defa okutup farklı cevap alırsa bunu eskisinin üzerine yazabilmeli"
        XCTAssertEqual(OtherSections.place(trace: mirror, answer: "Denizli başka cevap", known: [known(0, mirror, "Ceyhan x")]), .main(replacing: true))
        XCTAssertEqual(OtherSections.place(trace: bees, answer: "Adana y", known: [known(0, mirror, "Ceyhan x"), known(1, bees, "Erzurum z")]),
                       .other(slot: 1, replacing: true), "Başka bölüm kaydındaki aynı soru da kendi yerinde yenilenir")
    }

    func testADifferentQuestionIsKeptAsAnotherSectionUpToThree() {
        XCTAssertEqual(OtherSections.place(trace: bees, answer: "Erzurum z", known: [known(0, mirror, "Ceyhan x")]), .other(slot: 1, replacing: false))
        XCTAssertEqual(OtherSections.place(trace: fraction, answer: "Bursa -2", known: [known(0, mirror, "Ceyhan x"), known(1, bees, "Erzurum z")]),
                       .other(slot: 2, replacing: false))
        XCTAssertEqual(OtherSections.place(trace: factorial, answer: "Adana 1/2",
                                           known: [known(0, mirror, "Ceyhan x"), known(1, bees, "Erzurum z"), known(2, fraction, "Bursa -2")]),
                       .other(slot: 3, replacing: false))
        // Dört bölümlü sınavda en çok üç başka bölüm olur: beşinci farklı soru eski davranışla bölümün cevabının yerine geçer
        XCTAssertEqual(OtherSections.place(trace: "Aşağıdakilerden hangisi Tanzimat dönemi yazarlarından biridir || Namık Kemal", answer: "Adana Namık Kemal",
                                           known: [known(0, mirror, "Ceyhan x"), known(1, bees, "Erzurum z"), known(2, fraction, "Bursa -2"),
                                                   known(3, factorial, "Adana 1/2")]),
                       .main(replacing: true))
    }

    func testWithoutATraceTheOldBehaviourStays() {
        XCTAssertEqual(OtherSections.place(trace: "", answer: "Bursa y", known: [known(0, mirror, "Ceyhan x")]), .main(replacing: true))
        XCTAssertEqual(OtherSections.place(trace: bees, answer: "Bursa y", known: [known(0, "", "Ceyhan x")]), .main(replacing: true))
    }

    func testAnUnsureQuestionIsNeverLost() {
        let half = "İnsan sabah ayna karşısında bambaşka şeyler düşünür ve hiçbir"   // yarısı benziyor: kararsız
        XCTAssertEqual(QuestionTrace.compare(mirror, half), .unsure)
        XCTAssertEqual(OtherSections.place(trace: half, answer: "Ceyhan x", known: [known(0, mirror, "Ceyhan x")]), .main(replacing: true),
                       "Kararsız ama cevap aynı: aynı soru sayılır")
        XCTAssertEqual(OtherSections.place(trace: half, answer: "Adana y", known: [known(0, mirror, "Ceyhan x")]), .other(slot: 1, replacing: false),
                       "Kararsız ve cevap farklı: üzerine yazılmaz, ayrıca saklanır")
    }

    // MARK: Dosya satırı

    func testTheLineStartsWithTheSectionTheAnswerBelongsTo() {
        let record = AnswerRecord(number: 7, option: "Bursa", text: "1/2", spoken: "Soru 7, Bursa, 1/2")
        XCTAssertEqual(TranscriptLine.line(for: record, section: 1), "1. Bölüm - 7. Soru / Bursa / 1/2")
        XCTAssertEqual(TranscriptLine.line(for: record, section: 0), "7. Soru / Bursa / 1/2", "Bölümsüz sınavda bölüm adı yazılmaz")
        let other = AnswerRecord(number: 7, option: "Erzurum", text: "Arıların polen taşıması", spoken: "Soru 7, Erzurum, Arıların polen taşıması, başka bölüm 1",
                                 other: 1)
        XCTAssertEqual(TranscriptLine.line(for: other, section: 1), "Başka Bölüm 1 - 7. Soru / Erzurum / Arıların polen taşıması")
        let raw = AnswerRecord(number: 3, option: "", text: "", spoken: "Soru 3, anlaşılmayan satır")
        XCTAssertEqual(TranscriptLine.line(for: raw, section: 2), "2. Bölüm - 3. Soru / anlaşılmayan satır")
    }

    func testLinesAreReadBackInBothFormats() {
        let new = TranscriptLine.parse("1. Bölüm - 7. Soru / Bursa / 1/2")
        XCTAssertEqual(new, TranscriptLine.Entry(section: 1, other: 0, number: 7, option: "Bursa", text: "1/2"))
        XCTAssertEqual(new.map { TranscriptLine.record(from: $0).spoken }, "Soru 7, Bursa, 1/2", "Okunan cümle değişmez")
        let other = TranscriptLine.parse("Başka Bölüm 2 - 7. Soru / Erzurum / a / b")
        XCTAssertEqual(other, TranscriptLine.Entry(section: 0, other: 2, number: 7, option: "Erzurum", text: "a / b"))
        XCTAssertEqual(other.map { TranscriptLine.record(from: $0).spoken }, "Soru 7, Erzurum, a / b, başka bölüm 2")
        XCTAssertEqual(TranscriptLine.parse("12. Soru / Adana")?.number, 12)
        let legacy = TranscriptLine.parse("Soru 7, Bursa, 1/2")
        XCTAssertEqual(legacy?.number, 7)
        XCTAssertEqual(legacy.map { TranscriptLine.record(from: $0).spoken }, "Soru 7, Bursa, 1/2", "Eski biçimli dosyalar da okunur")
        XCTAssertNil(TranscriptLine.parse("başka bir satır"))
    }

    // MARK: Cevap deposu

    func testAnotherSectionsLineGoesRightUnderItsNumber() {
        let library = AnswerLibrary(root: makeTempFolder("g526-baska-bolum"))
        let folder = makeTempFolder("g526-baska-bolum-klasor")
        library.appendTranscript("1. Bölüm - 7. Soru / Bursa / 1/2", in: folder)
        library.appendTranscript("1. Bölüm - 8. Soru / Erzurum / 6", in: folder)
        XCTAssertTrue(library.upsertTranscript("Başka Bölüm 1 - 7. Soru / Erzurum / Arılar", number: 7, other: 1, in: folder))
        XCTAssertTrue(library.upsertTranscript("Başka Bölüm 2 - 7. Soru / Ceyhan / Kıyafet", number: 7, other: 2, in: folder))
        XCTAssertTrue(library.upsertTranscript("Başka Bölüm 1 - 7. Soru / Adana / Yeni", number: 7, other: 1, in: folder))
        XCTAssertTrue(library.upsertTranscript("1. Bölüm - 7. Soru / Denizli / 3/4", number: 7, in: folder))
        let text = try? String(contentsOf: folder.appendingPathComponent(AnswerLibrary.transcriptName), encoding: .utf8)
        XCTAssertEqual(text, "1. Bölüm - 7. Soru / Denizli / 3/4\nBaşka Bölüm 1 - 7. Soru / Adana / Yeni\nBaşka Bölüm 2 - 7. Soru / Ceyhan / Kıyafet\n1. Bölüm - 8. Soru / Erzurum / 6\n")
        XCTAssertEqual(library.transcriptRecords(in: folder).map { $0.spoken }, ["Soru 7, Denizli, 3/4", "Soru 8, Erzurum, 6"], "Bölümün kendi cevapları")
        XCTAssertEqual(library.otherRecords(in: folder).map { $0.other }, [1, 2])
        XCTAssertEqual(library.answerCount(in: folder), 2, "Başka bölüm kayıtları bölümün cevap sayısına girmez")
        XCTAssertTrue(library.removeTranscript(number: 7, in: folder))
        XCTAssertEqual(library.transcriptRecords(in: folder).map { $0.number }, [8])
        XCTAssertEqual(library.otherRecords(in: folder).count, 2, "Bölümün cevabı silinince başka bölüm kayıtları kalır")
    }

    func testTracesAreKeptBesideTheAnswers() {
        let library = AnswerLibrary(root: makeTempFolder("g526-iz"))
        let folder = makeTempFolder("g526-iz-klasor")
        XCTAssertTrue(library.traces(in: folder).isEmpty)
        XCTAssertTrue(library.saveTrace("", number: 1, other: 0, in: folder))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(AnswerLibrary.traceName).path), "İz yoksa dosya açılmaz")
        XCTAssertTrue(library.saveTrace(mirror, number: 7, other: 0, in: folder))
        XCTAssertTrue(library.saveTrace(bees, number: 7, other: 1, in: folder))
        XCTAssertEqual(library.traces(in: folder), ["7#0": mirror, "7#1": bees])
        XCTAssertTrue(library.saveTrace("", number: 7, other: 0, in: folder))
        XCTAssertEqual(library.traces(in: folder), ["7#1": bees])
    }

    func testAnotherSectionsSoundFileIsNotCountedAsTheSectionsAnswer() {
        XCTAssertEqual(AnswerLibrary.fileKey(fromFileName: "soru_7.m4a")?.number, 7)
        XCTAssertEqual(AnswerLibrary.fileKey(fromFileName: "soru_7_b2.m4a")?.other, 2)
        XCTAssertNil(AnswerLibrary.questionNumber(fromFileName: "soru_7_b2.m4a"))
        XCTAssertEqual(AnswerLibrary.questionNumber(fromFileName: "soru_7.m4a"), 7)
        XCTAssertNil(AnswerLibrary.fileKey(fromFileName: "soru_7_b0.m4a"))
        XCTAssertNil(AnswerLibrary.fileKey(fromFileName: "soru_x.m4a"))
        let library = AnswerLibrary(root: URL(fileURLWithPath: "/tmp"))
        XCTAssertEqual(library.fileBase(question: 7, other: 2, in: URL(fileURLWithPath: "/tmp/g")).path, "/tmp/g/soru_7_b2")
    }

    // MARK: Akış

    /// Gerçek sınama 29.11.2026: birinci bölüm bitmeden ikinci bölümün 7. sorusu tarandı ve birinci bölümün 7. sorusunun üzerine yazıldı
    func testADifferentQuestionWithTheSameNumberIsKeptAndTheOldAnswerStays() async {
        let h = harness()
        h.answering.results = [.success(reply(7, "Bursa", "1/2", trace: fraction)),
                               .success(reply(7, "Erzurum", "Arıların polen taşıması", trace: bees)),
                               .success(reply(7, "Ceyhan", "Kıyafetler anlam kazanır", trace: mirror))]
        _ = await h.startListening()
        h.ask("Soru 7 birinci bölüm")
        var back = await waitUntil { h.vm.answers.count == 1 && h.vm.phase == .listening }
        XCTAssertTrue(back)
        h.ask("Soru 7 ikinci bölüm")
        back = await waitUntil { h.vm.others.count == 1 && h.vm.phase == .listening }
        XCTAssertTrue(back)
        XCTAssertEqual(h.speaker.spoken.last, "Soru 7, Erzurum, Arıların polen taşıması, başka bölüm 1")
        XCTAssertEqual(h.speaker.calls.last?.saveAs?.lastPathComponent, "soru_7_b1", "Sınav sonundaki tekrarda o da okunur")
        h.ask("Soru 7 üçüncü bölüm")
        back = await waitUntil { h.vm.others.count == 2 && h.vm.phase == .listening }
        XCTAssertTrue(back)
        XCTAssertEqual(h.vm.answers.map { $0.spoken }, ["Soru 7, Bursa, 1/2"], "Bölümün kendi cevabı yerinde")
        XCTAssertEqual(transcript(h), ["7. Soru / Bursa / 1/2", "Başka Bölüm 1 - 7. Soru / Erzurum / Arıların polen taşıması",
                                       "Başka Bölüm 2 - 7. Soru / Ceyhan / Kıyafetler anlam kazanır"])
        XCTAssertFalse(h.speaker.allCalls.contains { $0.text == Say.answerReplaced(7) }, "Hiçbir cevap değiştirilmedi")
    }

    /// Kullanıcı 2026-12-01: "sorular aynı ise başka bölüm olarak yazılmamalı; aynı soruyu ikinci defa okutup farklı cevap alırsa eskisinin üzerine yazabilmeli"
    func testTheSameQuestionScannedAgainOverwritesItsAnswer() async {
        let h = harness()
        h.answering.results = [.success(reply(9, "Bursa", "II", trace: "I. Araştırmada elde edilen bulgulara göre imparatorluğu yok || I")),
                               .success(reply(9, "Erzurum", "V", trace: "I. Araştırmada elde edilen bulgulara göre, imparatorluğu yok olmaya || I"))]
        _ = await h.startListening()
        h.ask("Soru 9 ilk tarama")
        var back = await waitUntil { h.vm.answers.count == 1 && h.vm.phase == .listening }
        XCTAssertTrue(back)
        h.ask("Soru 9 ikinci tarama")
        back = await waitUntil { h.vm.answers.first?.option == "Erzurum" && h.vm.phase == .listening }
        XCTAssertTrue(back)
        XCTAssertTrue(h.vm.others.isEmpty, "Aynı soru başka bölüm olarak yazılmaz")
        XCTAssertEqual(transcript(h), ["9. Soru / Erzurum / V"])
        let told = await waitUntil(45) { h.speaker.announcements.contains(Say.answerReplaced(9)) }
        XCTAssertTrue(told, "Aynı sorunun cevabı değişince söylenir: \(h.speaker.allCalls.map { $0.text })")
    }

    func testTheSectionNameIsWrittenInFrontOfEveryAnswer() async {
        let h = harness()
        h.settings.setSection(0, on: true)
        h.settings.setSectionQuestions(0, 50)
        h.settings.setSection(1, on: true)
        h.settings.setSectionQuestions(1, 50)
        h.answering.results = [.success(reply(1, "Ceyhan", "Arıların polenlerden bal toplaması", trace: bees)),
                               .success(reply(1, "Adana", "Kıyafet", trace: mirror))]
        _ = await h.startListening()
        h.ask("Soru 1 birinci")
        var back = await waitUntil { h.vm.answers.count == 1 && h.vm.phase == .listening }
        XCTAssertTrue(back)
        h.ask("Soru 1 başka")
        back = await waitUntil { h.vm.others.count == 1 && h.vm.phase == .listening }
        XCTAssertTrue(back)
        XCTAssertEqual(transcript(h), ["1. Bölüm - 1. Soru / Ceyhan / Arıların polenlerden bal toplaması", "Başka Bölüm 1 - 1. Soru / Adana / Kıyafet"])
    }

    func testRecordsAndTracesAreLoadedBackFromTheFolder() async {
        let h = harness()
        h.answering.results = [.success(reply(7, "Bursa", "1/2", trace: fraction)),
                               .success(reply(7, "Erzurum", "Arıların polen taşıması", trace: bees))]
        _ = await h.startListening()
        h.ask("Soru 7 birinci bölüm")
        var back = await waitUntil { h.vm.answers.count == 1 && h.vm.phase == .listening }
        XCTAssertTrue(back)
        h.ask("Soru 7 ikinci bölüm")
        back = await waitUntil { h.vm.others.count == 1 && h.vm.phase == .listening }
        XCTAssertTrue(back)
        guard let folder = h.vm.sessionFolder else { return XCTFail("klasör yok") }
        h.vm.answers = []
        h.vm.others = []
        h.vm.loadRecords(from: folder)
        XCTAssertEqual(h.vm.answers.map { $0.trace }, [fraction])
        XCTAssertEqual(h.vm.others.map { $0.trace }, [bees])
        XCTAssertEqual(h.vm.others.first?.spoken, "Soru 7, Erzurum, Arıların polen taşıması, başka bölüm 1")
        // Yeniden yüklenen kayıtlarla da karar aynıdır: aynı soru yerinde yenilenir, yeni soru yeni sıraya gider
        let again = AnswerRecord(number: 7, option: "Adana", text: "x", spoken: "Soru 7, Adana, x", trace: bees)
        XCTAssertEqual(h.vm.placeForAnswer(again), .other(slot: 1, replacing: true))
        let third = AnswerRecord(number: 7, option: "Adana", text: "x", spoken: "Soru 7, Adana, x", trace: mirror)
        XCTAssertEqual(h.vm.placeForAnswer(third), .other(slot: 2, replacing: false))
    }
}
