import XCTest
import CoreVideo
import CoreGraphics
@testable import G526CameraDrive

/// Kullanıcı kararı 2026-11-30: "bozulmalarla hatalı çekimleri aynı uyarıda veriyor; hangisi mevcut durumu anlatıyor anlaşılamıyor. Ekranda blok bozulmalar
/// mı var, netlik problemi mi var, yoksa sorular kadraja girmiyor, yamuk mu çekiliyor; sağa sola yukarı aşağı kaydırılarak nasıl kadraja alınabilir,
/// bunu doğru şekilde anlatabilmeli." Her karenin sorunu ayrı ayrı sayılır; uyarı sorunu ADIYLA söyler ve ona özgü ne yapılacağını ekler.
final class ShotIssueTests: XCTestCase {
    private func decision(_ advice: GuidanceAdvice, fill: Double = 0.5) -> GuidanceDecision {
        return GuidanceDecision(advice: advice, fill: fill)
    }

    // MARK: Karenin hükmü

    func testABrokenFrameIsBlockDamageWhateverElseIsMeasured() {
        XCTAssertEqual(ShotIssue.judge(damaged: true, unreadable: true, still: false, advice: decision(.noText), tilt: 30), .damaged)
        XCTAssertEqual(ShotIssue.judge(damaged: true, unreadable: false, still: true, advice: nil, tilt: nil), .damaged)
    }

    func testAnUnreadableFrameIsNamedByItsCause() {
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: false, advice: decision(.blurry), tilt: nil), .motion,
                       "Kamera hareket ederken okunamadı: hareket bulanıklığı")
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: false, advice: nil, tilt: nil), .motion)
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: true, advice: decision(.blurry, fill: 0.4), tilt: nil), .focus,
                       "Kamera dururken de net değil: netlik")
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: true, advice: decision(.blurry, fill: 0.8), tilt: nil), .tooClose,
                       "Net değil ve yazı kadrajı dolduruyor: çok yakın")
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: true, advice: decision(.farther), tilt: nil), .tooClose)
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: true, advice: decision(.glare), tilt: nil), .glare)
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: true, advice: decision(.closer), tilt: nil), .small)
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: true, advice: decision(.noText), tilt: nil), .noText)
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: false, advice: decision(.noText), tilt: nil), .noText,
                       "Kamera sayfaya bakmıyorsa hareket de etse neden 'yazı yok'tur")
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: true, advice: decision(.moveLeft), tilt: nil), .cutLeft)
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: true, advice: nil, tilt: nil), .focus, "Ölçü yoksa: netlik")
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: true, still: true, advice: decision(.ok), tilt: nil), .focus)
    }

    func testAReadableFrameOnlyGetsFramingHints() {
        XCTAssertNil(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: decision(.ok), tilt: 3))
        XCTAssertNil(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: decision(.blurry), tilt: nil), "Okunan yazıda netlik aranmaz")
        XCTAssertNil(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: decision(.glare), tilt: nil))
        XCTAssertNil(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: decision(.closer), tilt: nil), "Okunan yazı küçük sayılmaz")
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: decision(.moveLeft), tilt: nil), .cutLeft)
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: decision(.moveRight), tilt: nil), .cutRight)
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: decision(.farther), tilt: nil), .overflow)
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: decision(.ok), tilt: 18), .tiltRising)
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: nil, tilt: -22), .tiltFalling)
        XCTAssertNil(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: nil, tilt: 14.9), "Eşiğin altındaki eğim söylenmez")
        XCTAssertEqual(ShotIssue.judge(damaged: false, unreadable: false, still: true, advice: decision(.moveLeft), tilt: 20), .cutLeft,
                       "Kenar kesiği eğiklikten önce gelir")
    }

    func testFaultsAndHintsAreSeparateAndEveryIssueSaysWhatToDo() {
        let faults = ShotIssue.allCases.filter { $0.isFault }
        XCTAssertEqual(Set(faults), [.damaged, .motion, .focus, .tooClose, .glare, .noText, .small])
        for issue in ShotIssue.allCases {
            XCTAssertFalse(issue.what.isEmpty)
            XCTAssertFalse(issue.advice().isEmpty)
            XCTAssertTrue(issue.sentence().hasPrefix(issue.what))
        }
        XCTAssertEqual(ShotIssue.cutLeft.sentence(), "Yazı sol kenarda kesiliyor. Kamerayı biraz sola kaydırın.")
        XCTAssertEqual(ShotIssue.cutRight.sentence(), "Yazı sağ kenarda kesiliyor. Kamerayı biraz sağa kaydırın.")
        XCTAssertEqual(ShotIssue.overflow.sentence(), "Yazı kadraja sığmıyor, iki yandan taşıyor. Kamerayı sayfadan biraz uzaklaştırın.")
        XCTAssertEqual(ShotIssue.tiltRising.sentence(), "Sayfa eğik görünüyor: satırlar sağa doğru yükseliyor. Kamerayı saat yönünün tersine biraz çevirin.")
        XCTAssertEqual(ShotIssue.tiltFalling.sentence(), "Sayfa eğik görünüyor: satırlar sağa doğru alçalıyor. Kamerayı saat yönünde biraz çevirin.")
        XCTAssertEqual(ShotIssue.damaged.advice(fast: true), "Kamerayı daha yavaş kaydırın.", "Blok bozulmasının nedeni hızsa")
        XCTAssertEqual(ShotIssue.damaged.advice(fast: false), "Kamerayı her yerde bir iki saniye sabit tutun.")
        XCTAssertNotEqual(ShotIssue.damaged.what, ShotIssue.focus.what, "Blok bozulması ile netlik ayrı cümlelerdir")
        XCTAssertNotEqual(ShotIssue.motion.what, ShotIssue.focus.what)
    }

    // MARK: Sayfanın hükmü

    func testTheMainFaultIsTheMostFrequentOneAndACloseSecondIsAdded() {
        XCTAssertNil(ShotIssue.mainFaults([:]))
        XCTAssertNil(ShotIssue.mainFaults([.cutLeft: 9]), "Kadraj ipucu kusur değildir")
        let alone = ShotIssue.mainFaults([.damaged: 10, .focus: 3])
        XCTAssertEqual(alone?.first, .damaged)
        XCTAssertNil(alone?.second, "Uzaktan ikinci söylenmez: tek ve net bir neden duyulur")
        let pair = ShotIssue.mainFaults([.damaged: 6, .motion: 8, .glare: 1])
        XCTAssertEqual(pair?.first, .motion)
        XCTAssertEqual(pair?.second, .damaged)
        XCTAssertEqual(ShotIssue.mainFaults([.focus: 4, .damaged: 4])?.first, .damaged, "Eşitlikte sıra önceliktir")
    }

    func testAFramingHintNeedsHalfOfTheReadableFrames() {
        XCTAssertEqual(ShotIssue.mainHint([.cutLeft: 6], valid: 12), .cutLeft)
        XCTAssertNil(ShotIssue.mainHint([.cutLeft: 5], valid: 12), "Yarısından az")
        XCTAssertNil(ShotIssue.mainHint([.cutLeft: 3], valid: 3), "Az karede hüküm verilmez")
        XCTAssertEqual(ShotIssue.mainHint([.cutLeft: 6, .tiltRising: 9], valid: 12), .tiltRising, "En sık görülen")
        XCTAssertNil(ShotIssue.mainHint([.damaged: 12], valid: 12), "Kusur ipucu değildir")
    }

    func testTheBadPageWarningNamesTheCauseAndItsOwnRemedy() {
        var blocks = PageQuality(valid: 4, damaged: 12, blurry: 2)
        blocks.issues = [.damaged: 12, .focus: 2]
        XCTAssertEqual(SeriesRhythm.reviewText(page: 1, quality: blocks),
                       "Birinci sayfa okunamadı. Görüntüde blok bozulmaları var. Kamerayı her yerde bir iki saniye sabit tutun. Bu sayfayı yeniden tarayın.")
        XCTAssertEqual(SeriesRhythm.reviewText(page: 1, quality: blocks, fast: true),
                       "Birinci sayfa okunamadı. Görüntüde blok bozulmaları var. Kamerayı daha yavaş kaydırın. Bu sayfayı yeniden tarayın.")

        var focus = PageQuality(valid: 3, damaged: 0, blurry: 14)
        focus.issues = [.focus: 14]
        let focusText = SeriesRhythm.reviewText(page: 2, quality: focus)
        XCTAssertEqual(focusText, "İkinci sayfa okunamadı. Kamera dururken de yazı net değil. Kamera ile sayfa arasındaki mesafeyi biraz değiştirip sabit tutun. Bu sayfayı yeniden tarayın.")
        XCTAssertFalse(focusText.contains("blok"), "Netlik sorununda blok bozulması söylenmez")

        var motion = PageQuality(valid: 2, damaged: 5, blurry: 9)
        motion.issues = [.motion: 9, .damaged: 5]
        let motionText = SeriesRhythm.reviewText(page: 1, quality: motion)
        XCTAssertTrue(motionText.contains("Kamera hareket ederken görüntü bulanık çıkıyor."), motionText)
        XCTAssertFalse(motionText.contains("Ayrıca"), "Asıl nedenin yarısı kadar görülen ikinci neden söylenmez: \(motionText)")
        motion.issues = [.motion: 9, .damaged: 7]
        XCTAssertTrue(SeriesRhythm.reviewText(page: 1, quality: motion).contains("Ayrıca bazı karelerde blok bozulması var."))

        var away = PageQuality(valid: 0, damaged: 0, blurry: 20)
        away.issues = [.noText: 20]
        XCTAssertTrue(SeriesRhythm.reviewText(page: 1, quality: away).contains("Kadrajda yazı görünmüyor. Kamerayı sayfaya doğrultun."))

        var close = PageQuality(valid: 1, damaged: 0, blurry: 15)
        close.issues = [.tooClose: 15]
        XCTAssertTrue(SeriesRhythm.reviewText(page: 1, quality: close).contains("kamera sayfaya çok yakın. Kamerayı sayfadan biraz uzaklaştırın."))

        var starved = PageQuality(valid: 5, damaged: 1, blurry: 0)
        starved.issues = [.damaged: 1]
        XCTAssertTrue(SeriesRhythm.reviewText(page: 1, quality: starved).contains("yeterli görüntü gelmedi"), "Az kare geldiyse neden odur")
        XCTAssertTrue(SeriesRhythm.reviewText(page: 1, quality: PageQuality()).contains("yeterli görüntü gelmedi"))
    }

    func testAGoodPageCarriesTheFramingHintForTheNextPage() {
        XCTAssertEqual(SeriesRhythm.nextPageText(page: 1, good: true, hint: .cutLeft),
                       "Birinci sayfa tamam. Yazı sol kenarda kesiliyor. Kamerayı biraz sola kaydırın. Sonraki sayfaya geçin.")
        XCTAssertEqual(SeriesRhythm.nextPageText(page: 1, good: true), "Birinci sayfa tamam. Sonraki sayfaya geçin.")
        XCTAssertEqual(SeriesRhythm.nextPageText(page: 2, good: false, fault: .motion),
                       "İkinci sayfa yine zayıf (hareket bulanıklığı); eldeki görüntüler gönderilecek. Sonraki sayfaya geçin.")
    }

    // MARK: Çekim sonu teşhisi

    func testTheEndOfCaptureDiagnosisNamesTheIssue() {
        var blurry = CaptureDiagnosis(windows: 40, readableWindows: 0, medianSharpness: 10)
        XCTAssertEqual(blurry.spoken, CaptureSay.blurry, "Kareler tek tek değerlendirilmediyse eski genel cümle")
        blurry.issues = [.damaged: 30, .focus: 4]
        blurry.judgedFrames = 40
        XCTAssertEqual(blurry.spoken, "Görüntüde blok bozulmaları var. Kamerayı her yerde bir iki saniye sabit tutun.")

        var fine = CaptureDiagnosis(windows: 40, readableWindows: 30, medianSharpness: 500)
        fine.issues = [.damaged: 5, .cutRight: 20]
        fine.judgedFrames = 40
        fine.validFrames = 35
        XCTAssertEqual(fine.spoken, "Yazı sağ kenarda kesiliyor. Kamerayı biraz sağa kaydırın.", "Yazı okundu: yalnız kadraj ipucu söylenir")
        fine.issues = [.damaged: 5]
        XCTAssertEqual(fine.spoken, "", "Az sayıda kusurlu kare söylenmez")
        fine.issues = [.motion: 24]
        fine.validFrames = 16
        XCTAssertEqual(fine.spoken, "Kamera hareket ederken görüntü bulanık çıkıyor. Kamerayı daha yavaş kaydırın, her yerde kısa bir an durun.",
                       "Yazı okunsa da karelerin yarıdan çoğu kusurluysa söylenir")
        XCTAssertTrue(fine.report(seconds: 60, measured: 400, selected: 30, readable: 20).contains("Karelerin sorunları (40 karenin 16 tanesi geçerli): hareket bulanıklığı 24"))
    }

    // MARK: Eğim

    func testTheTiltIsTheMedianAngleOfTheWideLines() {
        XCTAssertEqual(TextTilt.angle(topLeft: CGPoint(x: 0.1, y: 0.5), topRight: CGPoint(x: 0.6, y: 0.5), aspect: 16.0 / 9.0), 0, accuracy: 0.001)
        // En / boy 1 iken yatayda 0,5, dikeyde 0,5 yükselen satır 45° eğiktir; 16:9 görüntüde aynı kutu daha yatıktır
        XCTAssertEqual(TextTilt.angle(topLeft: CGPoint(x: 0.1, y: 0.2), topRight: CGPoint(x: 0.6, y: 0.7), aspect: 1), 45, accuracy: 0.001)
        XCTAssertEqual(TextTilt.angle(topLeft: CGPoint(x: 0.1, y: 0.2), topRight: CGPoint(x: 0.6, y: 0.7), aspect: 16.0 / 9.0), 29.36, accuracy: 0.01)
        XCTAssertLessThan(TextTilt.angle(topLeft: CGPoint(x: 0.1, y: 0.7), topRight: CGPoint(x: 0.6, y: 0.6), aspect: 1), 0, "Sağa doğru alçalan satır: eksi")
        XCTAssertNil(TextTilt.median([(angle: 20, width: 0.5), (angle: 21, width: 0.5), (angle: 19, width: 0.5)]), "Üç satır yetmez")
        XCTAssertEqual(TextTilt.median([(angle: 20, width: 0.5), (angle: 22, width: 0.5), (angle: 18, width: 0.5), (angle: 60, width: 0.5)]) ?? 0, 21, accuracy: 0.001)
        XCTAssertNil(TextTilt.median([(angle: 20, width: 0.05), (angle: 22, width: 0.05), (angle: 18, width: 0.05), (angle: 60, width: 0.05)]),
                     "Kısa satırların (şık harfi, numara) açısı güvenilmez")
    }

    // MARK: Toplayıcı

    private func issues(chars: Int, blockiness: Double = 1.0, moving: Bool, advice: GuidanceAdvice?, tilt: Double? = nil) async -> PageQuality {
        let t0 = 70000.0
        var advisor: SeriesCollector.Advisor?
        if let wanted = advice {
            advisor = { (_: CVPixelBuffer) -> GuidanceDecision? in
                return GuidanceDecision(advice: wanted, fill: 0.5)
            }
        }
        let collector = SeriesCollector(start: t0, clock: RhythmClock(pages: 6),
                                        reader: { _ in
                                            var text = TextScore()
                                            text.chars = chars
                                            text.confidence = 0.9
                                            text.tilt = tilt
                                            return text
                                        },
                                        renderer: { _ in (data: Data([1]), width: 1920, height: 1080) },
                                        advisor: advisor)
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 16, 4, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        guard let buffer = pixelBuffer else {
            XCTFail("kare oluşturulamadı")
            return PageQuality()
        }
        for index in 0..<4 {
            let signature = [UInt8](repeating: moving ? UInt8(20 + 50 * index) : 100, count: 576)
            collector.offer(buffer: buffer, time: t0 + 0.1 + 0.5 * Double(index), sharpness: 100, signature: signature, blockiness: blockiness)
        }
        await collector.settle()
        let quality = collector.quality(from: 0, to: 10)
        _ = await collector.finish()
        return quality
    }

    func testTheCollectorCountsEachFramesIssueByName() async {
        let damaged = await issues(chars: 120, blockiness: FrameAnalysis.damagedBlockiness + 0.5, moving: false, advice: .ok)
        XCTAssertEqual(damaged.issues, [.damaged: 4])
        XCTAssertEqual(damaged.damaged, 4)

        let moving = await issues(chars: 0, moving: true, advice: nil)
        XCTAssertEqual(moving.issues, [.motion: 4], "Okunamayan hareketli kare: hareket bulanıklığı (eskiden yalnız 'bulanık')")
        XCTAssertEqual(moving.blurry, 4)

        let away = await issues(chars: 0, moving: true, advice: .noText)
        XCTAssertEqual(away.issues, [.noText: 4])

        let cut = await issues(chars: 120, moving: false, advice: .moveLeft)
        XCTAssertEqual(cut.valid, 4, "Kenarı kesik ama okunan kare geçerlidir")
        XCTAssertEqual(cut.issues, [.cutLeft: 4])

        let tilted = await issues(chars: 120, moving: false, advice: .ok, tilt: 25)
        XCTAssertEqual(tilted.issues, [.tiltRising: 4])

        let fine = await issues(chars: 120, moving: false, advice: .ok, tilt: 4)
        XCTAssertEqual(fine.issues, [:])
        XCTAssertEqual(fine.valid, 4)
    }

    // MARK: Beklenen soru görülmüyorsa

    private func lines(_ texts: [String]) -> [(text: String, box: CGRect)] {
        return texts.enumerated().map { index, text in
            (text: text, box: CGRect(x: 0.1, y: 0.9 - 0.06 * Double(index), width: 0.7, height: 0.04))
        }
    }

    func testAHalfVisibleQuestionSaysWhichWayToMove() {
        let headOnly = QuestionSpotter.sight(lines(["12. Aşağıdaki cümlelerin hangisinde anlatım bozukluğu vardır", "ve bu bozukluk nasıl giderilir sorusu"]))
        XCTAssertEqual(headOnly.cut, .optionsBelow, "Sorunun başı var, şıkları altta kalmış")
        XCTAssertTrue(QuestionCut.optionsBelow.sentence.contains("aşağı kaydırın"))

        let optionsOnly = QuestionSpotter.sight(lines(["A) Yalnız I", "B) Yalnız II", "C) I ve III", "D) II ve III", "E) I, II ve III"]))
        XCTAssertEqual(optionsOnly.cut, .headAbove, "Şıklar var, sorunun başı üstte kalmış")
        XCTAssertTrue(QuestionCut.headAbove.sentence.contains("yukarı kaydırın"))

        let between = QuestionSpotter.sight(lines(["C) I ve III", "D) II ve III", "E) I, II ve III",
                                                   "13. Aşağıdakilerden hangisi bu parçanın ana düşüncesidir sorusunun cevabı"]))
        XCTAssertEqual(between.cut, .between)

        let whole = QuestionSpotter.sight(lines(["12. Aşağıdaki cümlelerin hangisinde anlatım bozukluğu vardır", "A) Birinci cümle", "B) İkinci cümle"]))
        XCTAssertEqual(whole.numbers, [12])
        XCTAssertNil(whole.cut, "Tam görünen soru varken yarım soru söylenmez")
        XCTAssertNil(QuestionSpotter.sight([]).cut)
    }

    func testTheWaitingHintSpeaksOnlyWhenAPageIsInViewAndSomethingIsWrong() {
        var sight = QuestionSight(frames: 3, numbers: [], looksLikeQuestion: false, chars: 0)
        XCTAssertNil(sight.trouble)
        sight.issue = .noText
        XCTAssertNil(sight.trouble, "Kullanıcı henüz sayfayı göstermiyor: söylenmez")
        sight.issue = .motion
        XCTAssertNil(sight.trouble, "Kamera yerine götürülüyor: söylenmez")
        sight.issue = .damaged
        XCTAssertEqual(sight.trouble?.text, "Görüntüde blok bozulmaları var. Kamerayı her yerde bir iki saniye sabit tutun.")
        sight.issue = .focus
        XCTAssertEqual(sight.trouble?.key, "focus")
        sight.issue = .cutRight
        sight.cut = .headAbove
        XCTAssertEqual(sight.trouble?.text, QuestionCut.headAbove.sentence, "Yarım soru yan kenar kesiğinden önce söylenir")
        sight.cut = nil
        XCTAssertEqual(sight.trouble?.text, ShotIssue.cutRight.sentence())
        sight.frames = 0
        XCTAssertNil(sight.trouble, "Görüntü yoksa hüküm yok")

        XCTAssertFalse(AutoStart.shouldSayTrouble(sameLooks: 2, said: 0, sinceLast: nil), "Tek tük bakış yetmez")
        XCTAssertTrue(AutoStart.shouldSayTrouble(sameLooks: 3, said: 0, sinceLast: nil))
        XCTAssertFalse(AutoStart.shouldSayTrouble(sameLooks: 5, said: 1, sinceLast: 8), "Üst üste söylenmez")
        XCTAssertTrue(AutoStart.shouldSayTrouble(sameLooks: 5, said: 1, sinceLast: 21))
        XCTAssertFalse(AutoStart.shouldSayTrouble(sameLooks: 9, said: AutoStart.troubleLimit, sinceLast: 300), "Bir beklemede en çok üç kez")
    }
}
