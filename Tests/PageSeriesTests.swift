import XCTest
import UIKit
import AVFoundation
@testable import G526CameraDrive

/// Toplu çekim (kullanıcı kararı 2026-11-16): oturumun tek sınırı süredir (75 sn), sayfa sayısı yoktur; çekim boyunca ses ve titreşim yok,
/// görüntülerdeki bütün soruların cevabı sırayla, aralarında 2 sn boşlukla okunur. Açılışta program DİREKT kameraya geçer (hücresel kapalı, kulaklık ve
/// mikrofon açık), internet ve Gemini sınanmaz, "Başla" beklenir; "Başla" denince süre hemen başlar.
@MainActor
final class PageSeriesTests: XCTestCase {
    typealias T = SessionViewModel.Timing

    /// Bir oturumun sonucu: `photos` fotoğraflık TEK PDF (planlanan 75)
    private func series(photos: Int = 75, planned: Int = 75, failure: CameraFailure? = nil, readable: Bool = true) -> Result<PageSeries, CameraFailure> {
        return .success(PageSeries(shot: FakeCamera.page(1, photos: photos), planned: planned, failure: failure, readable: readable))
    }

    /// Kameraya geçince internet gider, "Hücresele Geç" kestirmesi interneti getirir
    private func harness(seriesResults: [Result<PageSeries, CameraFailure>],
                         pageReplies: [Result<[GeminiReply], Error>],
                         archive: Bool = false) -> SessionHarness {
        let h = SessionHarness(cameraFlow: true, archive: archive, pageSeries: true)
        h.camera.seriesResults = seriesResults
        h.answering.pageResults = pageReplies
        h.trackEvents { name in
            if name == "Kameraya_Gec" { h.health.internet = false }
            if name == "Hücresele_Gec" { h.health.internet = true }
            if name == "Hücresel_Ac" { h.health.internet = true }
        }
        return h
    }

    private func reply(_ h: SessionHarness, _ text: String) {
        h.listener.say(text)
        h.scheduler.advance(by: T.numberConfirm + 0.1)
    }

    private func questionOpen(_ h: SessionHarness) -> Bool {
        return h.vm.listenMode == .cameraChoice && h.vm.phase == .listening
    }

    private func index(of text: String, in spoken: [String]) -> Int? { return spoken.firstIndex(of: text) }

    /// Cevaplar arasındaki 2 sn'lik beklemeler: her biri için o ana kadar söylenen cümle sayısı (bir cevabın hemen ardından, sıradaki cevaptan önce)
    private func answerGaps(_ h: SessionHarness) -> [Int] {
        return h.sleepLog.entries
            .filter { $0.seconds == T.answerGap && $0.spokenCount >= 1 && $0.spokenCount < h.speaker.spoken.count }
            .filter { h.speaker.spoken[$0.spokenCount - 1].hasPrefix("Soru") && h.speaker.spoken[$0.spokenCount].hasPrefix("Soru") }
            .map { $0.spokenCount }
    }

    // MARK: Akış

    /// Gerçek olay 2026-12-03 21:22: 246 pencerenin 12'sinin yazısı okundu, hiç soru görülmedi
    private func badScan() -> Result<PageSeries, CameraFailure> {
        var diagnosis = CaptureDiagnosis()
        diagnosis.windows = 246
        diagnosis.readableWindows = 12
        diagnosis.medianSharpness = 20
        return .success(PageSeries(shot: FakeCamera.page(1, photos: 83), planned: 83, failure: nil, readable: false, diagnosis: diagnosis))
    }

    func testTheScanIsUnsendableOnlyWhenNoQuestionWasSeenAndAlmostNothingWasRead() {
        var d = CaptureDiagnosis()
        d.windows = 246
        d.readableWindows = 12
        XCTAssertTrue(d.unsendable)
        d.questionNumbers = [18]
        XCTAssertFalse(d.unsendable, "Bir soru numarası görüldüyse tarama gider")
        d.questionNumbers = []
        d.readableWindows = 30
        XCTAssertFalse(d.unsendable, "Karelerin onda birinden fazlası okunduysa tarama gider")
        d.windows = 12
        d.readableWindows = 0
        XCTAssertFalse(d.unsendable, "Az pencereli (yarıda kesilmiş) çekimde hüküm verilmez")
        XCTAssertFalse(CaptureDiagnosis().unsendable, "Yazı tanıma çalışmadıysa hüküm verilmez")
        XCTAssertTrue(Say.seriesUnsendable(blurry: true).contains("Görüntü bulanık"))
        XCTAssertTrue(Say.seriesUnsendable(blurry: false).contains("Sayfa kadrajda olmayabilir"))
        XCTAssertTrue(Say.seriesUnsendable(blurry: false).hasSuffix("Kamerayı sayfaya doğrultup yeniden tarayın."))
    }

    /// Kullanıcı kararı 2026-12-04: gönderilmeyecek kadar kötü tarama Gemini'ye gitmez, yeniden tarama istenir
    func testAScanTooBadToSendIsNotSentAndARescanIsAsked() async {
        let h = harness(seriesResults: [badScan(), series()], pageReplies: [.success([FakeAnswering.reply(1)])], archive: true)
        _ = await h.startListening()
        reply(h, "başla")
        let refused = Say.seriesUnsendable(blurry: true)
        let asked = await waitUntil(45) { h.speaker.spoken.contains(refused) && self.questionOpen(h) }
        XCTAssertTrue(asked, "\(h.speaker.spoken)")
        XCTAssertTrue(h.answering.pageCalls.isEmpty, "Kötü tarama Gemini'ye gitmez")
        XCTAssertTrue(h.vm.pendingShots.isEmpty, "Kötü tarama bekleyenlere girmez")
        XCTAssertEqual(h.fileStore?.summary().unsendable, 1, "Çekim silinmez: Gönderilemeyen klasöründe durur")
        XCTAssertEqual(h.fileStore?.summary().pending, 0)
        XCTAssertEqual(h.vm.rejectedScansInARow, 1)
        // Yeniden tarama: iyi tarama olağan yoldan gider
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(h.answering.pageCalls.count, 1)
        XCTAssertEqual(h.answering.pageCalls.first?.shot.pageCount, 75)
        XCTAssertEqual(h.vm.rejectedScansInARow, 0)
    }

    /// Kural yanılıyorsa kullanıcı kilitlenmesin: art arda iki kez geri çevrildikten sonra yine kötü görünen tarama gönderilir
    func testAfterTwoRefusalsInARowTheNextBadScanIsSentAnyway() async {
        let h = harness(seriesResults: [badScan(), badScan(), badScan()], pageReplies: [.success([FakeAnswering.reply(1)])])
        _ = await h.startListening()
        let refused = Say.seriesUnsendable(blurry: true)
        for round in 1...T.maxRejectedScans {
            reply(h, "başla")
            let asked = await waitUntil(45) { h.speaker.spoken.filter { $0 == refused }.count == round && self.questionOpen(h) }
            XCTAssertTrue(asked, "\(round). tarama geri çevrilmedi: \(h.speaker.spoken)")
        }
        XCTAssertTrue(h.answering.pageCalls.isEmpty)
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(h.answering.pageCalls.count, 1, "Üçüncü kötü tarama gönderilir")
        XCTAssertTrue(h.speaker.spoken.contains { $0.hasPrefix(Say.seriesSentAnyway) }, "\(h.speaker.spoken)")
    }

    // MARK: Denetçi: en iyi modelin geç gelen cevabı (kullanıcı kararı 2026-12-04)

    func testTheAuditorsDifferentAnswerIsAnnouncedAndTheAnswerIsCorrected() async {
        let front = [FakeAnswering.reply(1, option: "Bursa", text: "Bir"), FakeAnswering.reply(2, option: "Adana", text: "İki")]
        let h = harness(seriesResults: [series()], pageReplies: [.success(front)])
        _ = await h.startListening()
        reply(h, "başla")
        let sent = await waitUntil(45) { h.vm.auditContext != nil }
        XCTAssertTrue(sent, "\(h.speaker.spoken)")
        guard let shot = h.vm.auditContext?.shot else { return }
        // Denetçi 1. soruda aynı, 2. soruda farklı cevap verdi (öndeki modelin cevapları okunurken geldi)
        h.vm.noteAudit(shot: shot, replies: [FakeAnswering.reply(1, option: "Bursa", text: "Bir"), FakeAnswering.reply(2, option: "Ceyhan", text: "İki")],
                       model: "Argon")
        let notice = Say.auditDiffers(model: "Argon", notes: [Say.auditChange(number: 2, old: "Adana", new: "Ceyhan")])
        let corrected = await waitUntil(45) {
            h.speaker.spoken.contains(notice) && h.vm.answers.first(where: { $0.number == 2 })?.option == "Ceyhan" && self.questionOpen(h)
        }
        XCTAssertTrue(corrected, "\(h.speaker.spoken)")
        XCTAssertEqual(h.vm.answers.count, 2, "Düzeltme yeni soru eklemez")
        XCTAssertEqual(h.vm.answers.first(where: { $0.number == 1 })?.option, "Bursa", "Aynı çıkan cevaba dokunulmaz")
        XCTAssertEqual(h.vm.nextNumber, 3, "Düzeltilen eski soru sıradaki numarayı değiştirmez")
        XCTAssertEqual(h.answering.pageCalls.count, 1, "Düzeltme için tarama yeniden gönderilmez")
        XCTAssertTrue(h.speaker.spoken.contains { $0.contains("Soru 2, Ceyhan") }, "Düzeltilen cevap okunur: \(h.speaker.spoken)")
        XCTAssertNil(h.vm.pendingAudit)
        XCTAssertFalse(h.vm.auditReading)
    }

    func testWhenTheAuditorAgreesOnlyAConfirmationIsSaid() async {
        let front = [FakeAnswering.reply(1, option: "Bursa", text: "Bir"), FakeAnswering.reply(2, option: "Adana", text: "İki")]
        let h = harness(seriesResults: [series()], pageReplies: [.success(front)])
        _ = await h.startListening()
        reply(h, "başla")
        let sent = await waitUntil(45) { h.vm.auditContext != nil }
        XCTAssertTrue(sent)
        guard let shot = h.vm.auditContext?.shot else { return }
        h.vm.noteAudit(shot: shot, replies: front, model: "Argon")
        let done = await waitUntil(45) { h.vm.pendingAudit == nil && h.vm.answers.count == 2 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(h.vm.auditDifferences(front).changed.count, 0)
        XCTAssertEqual(h.vm.auditDifferences(front).same, 2)
        XCTAssertFalse(h.speaker.spoken.contains { $0.contains("farklı cevap verdi") })
        XCTAssertEqual(h.vm.answers.first(where: { $0.number == 2 })?.option, "Adana")
    }

    func testAnAuditorsAnswerForAnotherScanIsNotUsed() async {
        let h = harness(seriesResults: [series()], pageReplies: [.success([FakeAnswering.reply(1, option: "Bursa", text: "Bir")])])
        _ = await h.startListening()
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done)
        h.vm.noteAudit(shot: UUID(), replies: [FakeAnswering.reply(1, option: "Ceyhan", text: "Bir")], model: "Argon")
        XCTAssertNil(h.vm.pendingAudit, "Başka taramanın denetçi cevabı beklemeye alınmaz")
        XCTAssertEqual(h.vm.answers.first?.option, "Bursa")
    }

    func testYesStartsASessionAndAllTheAnswersOfTheSinglePdfAreReadInOrder() async {
        let h = harness(seriesResults: [series()],
                        pageReplies: [.success([FakeAnswering.reply(1), FakeAnswering.reply(2), FakeAnswering.reply(3)])])
        _ = await h.startListening()
        let ask = Say.askCameraSeries(seconds: 60)
        XCTAssertEqual(h.speaker.spoken, [Say.readySeries(seconds: 60)], "Açılışta tek anons: hazırım + talimat; internet ve Gemini sınanmaz")
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 3 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(h.events, ["kestirme:Kameraya_Gec", "bağlantı açıldı",
                                  "oturum", "kestirme:Hücresele_Gec", "sayfa gönderimi",
                                  "kestirme:Kameraya_Gec", "bağlantı açıldı"],
                       "Açılışta direkt kameraya geçilir, Bluetooth yeniden açılır ve bağlanılır; \"Başla\" denince kestirme çalışmadan çekilir, sonra internete dönülür, TEK PDF tek istekle gönderilir, sıradaki oturum için kamera yeniden hazırlanır")
        XCTAssertEqual(h.camera.seriesHeldAtStart, [true], "Çekim hazır bekleyen bağlantıyla başladı: yeniden bağlanma yok")
        XCTAssertEqual(h.camera.seriesCalls.first?.seconds, 60, "Oturumun tek sınırı süredir: sayfa sayısı verilmez")
        XCTAssertEqual(h.camera.captures, 0, "Tek soruluk çekim kullanılmaz")
        XCTAssertEqual(h.answering.pageCalls.count, 1, "75 sayfalık PDF tek seferde gider")
        XCTAssertEqual(h.answering.pageCalls.first?.shot.pageCount, 75)
        XCTAssertEqual(h.answering.pageCalls.first?.expectedNumber, 1)
        let spoken = h.speaker.spoken
        let first = index(of: "Soru 1, Denizli, Örgütsel Davranış", in: spoken)
        let second = index(of: "Soru 2, Denizli, Örgütsel Davranış", in: spoken)
        let third = index(of: "Soru 3, Denizli, Örgütsel Davranış", in: spoken)
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        XCTAssertNotNil(third)
        if let first = first, let second = second, let third = third {
            XCTAssertEqual(second, first + 1, "Cevaplar arasında başka cümle girmez")
            XCTAssertEqual(third, second + 1)
        }
        XCTAssertEqual(h.speaker.spoken.last, ask, "Bitince sıradaki oturum için talimat sorulur (kamera hazır)")
        XCTAssertTrue(h.vm.pendingShots.isEmpty)
        XCTAssertEqual(h.vm.questions.map { $0.number }, [1, 2, 3])
    }

    func testTheProgramStartsDirectlyOnTheCameraAndWaitsForTheStartCommandWithoutInternet() async {
        let h = harness(seriesResults: [series()], pageReplies: [.success([FakeAnswering.reply(1)])])
        _ = await h.startListening()
        XCTAssertEqual(h.events, ["kestirme:Kameraya_Gec", "bağlantı açıldı"],
                       "Önce kameraya geçilir, kulaklık yerinde olduğu için Bluetooth kestirmesi çalışmaz, sonra bağlanılır; internet kestirmesi çalışmaz")
        XCTAssertEqual(h.shortcuts.runs.filter { $0 == "Hücresele_Gec" }.count, 0, "Açılışta internete dönülmez")
        XCTAssertTrue(h.camera.holding, "Kamera açık bekler")
        XCTAssertFalse(h.health.internet, "Hücresel kapalı: internet yok")
        XCTAssertEqual(h.vm.listenMode, .cameraChoice, "Program \"Başla\" komutunu bekler")
        XCTAssertEqual(h.vm.phase, .listening)
        XCTAssertEqual(h.speaker.spoken.count, 1)
        let said = h.speaker.spoken.first ?? ""
        XCTAssertTrue(said.contains("geri sayımla başlayacak; süreniz 60 saniye"), "Süre söylenir: \(said)")
        XCTAssertEqual(h.camera.seriesCalls.count, 0, "Komut gelmeden süre başlamaz")
        XCTAssertEqual(h.answering.pageCalls.count, 0)
    }

    func testTheSessionDurationFromTheSettingsIsAnnouncedAndUsed() async {
        let h = harness(seriesResults: [series()], pageReplies: [.success([FakeAnswering.reply(1)])])
        h.vm.cameraSettings.seriesSeconds = 90
        _ = await h.startListening()
        XCTAssertEqual(h.speaker.spoken, [Say.readySeries(seconds: 90)])
        XCTAssertTrue((h.speaker.spoken.first ?? "").contains("süreniz 90 saniye"))
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(h.camera.seriesCalls.first?.seconds, 90, "Ayardaki süre çekilir")
        XCTAssertEqual(h.speaker.spoken.last, Say.askCameraSeries(seconds: 90), "Sıradaki talimat da ayardaki süreyi söyler")
    }

    func testTheBluetoothShortcutRunsAfterTheCameraShortcutOnlyWhenTheHeadsetDropped() async {
        // "Kameraya Geç" kulaklığı düşürdü (ör. kestirme uçak modunu kullanıyor): hemen ardından Bluetooth kestirmesi kulaklığı geri getirir
        let h = harness(seriesResults: [], pageReplies: [])
        h.trackEvents { name in
            if name == "Kameraya_Gec" { h.health.internet = false; h.route.current = FakeRoute.noHeadphones }
            if name == "Bluetooth_Yenile" { h.route.current = FakeRoute.good }
        }
        _ = await h.startListening()
        XCTAssertEqual(Array(h.shortcuts.runs.prefix(2)), ["Kameraya_Gec", "Bluetooth_Yenile"], "Kulaklık düştü: hemen ardından Bluetooth kestirmesi")
        XCTAssertEqual(h.shortcuts.runs.filter { $0 == "Bluetooth_Yenile" }.count, 1)
    }

    func testTheBluetoothShortcutDoesNotRunWhileTheHeadsetStaysConnected() async {
        // Kullanıcı kararı 2026-11-19: kulaklık hep açık kalır. Kameraya geçiş kulaklığı düşürmediyse Bluetooth kapatılıp açılmaz (boşuna koparılmaz)
        let h = harness(seriesResults: [], pageReplies: [])
        _ = await h.startListening()
        XCTAssertEqual(h.shortcuts.runs.first, "Kameraya_Gec")
        XCTAssertEqual(h.shortcuts.runs.filter { $0 == "Bluetooth_Yenile" }.count, 0, "Kulaklık yerinde: Bluetooth kestirmesi çalışmaz")
        XCTAssertTrue(h.sleepLog.entries.contains { $0.seconds == 0.5 }, "Kulaklığın düşüp düşmediği kısa süre izlenir")
        XCTAssertTrue(h.camera.holding, "Kamera hazırlanır")
    }

    func testWithoutABluetoothShortcutNothingExtraRuns() async {
        let h = harness(seriesResults: [], pageReplies: [])
        h.settings.bluetoothShortcut = ""
        _ = await h.startListening()
        XCTAssertEqual(h.shortcuts.runs.filter { $0 == "Bluetooth_Yenile" }.count, 0)
        XCTAssertTrue(h.camera.holding, "Kestirme yazılı olmasa da kamera hazırlanır")
    }

    func testAConnectionThatDiedWhileWaitingNeverStartsTheTimerSilentlyAndTheCameraIsPreparedAgain() async {
        // İlk "Başla": bekleyen bağlantı kopmuş ve yeni bağlantı da kurulamıyor; süre başlamaz. Kamera baştan hazırlanır, ikinci "Başla" çalışır
        let h = harness(seriesResults: [.failure(.notConnected), series()], pageReplies: [.success([FakeAnswering.reply(1)])])
        _ = await h.startListening()
        h.camera.linkLost = true   // kamera bekleme sırasında görüntü göndermeyi kesti
        reply(h, "başla")
        let again = await waitUntil(45) { h.speaker.spoken.last == Say.askCameraSeries(seconds: 60) && self.questionOpen(h) && h.camera.holdingLive }
        XCTAssertTrue(again, "\(h.speaker.spoken)")
        XCTAssertEqual(h.camera.seriesCalls.count, 1, "Süre başlamadı: tek (başarısız) bağlanma denemesi")
        XCTAssertEqual(h.camera.seriesHeldAtStart, [false], "Bağlantı canlı değildi")
        XCTAssertTrue(h.speaker.spoken.contains(Say.seriesLinkLost), "Süre başlamadı diye söylenir")
        XCTAssertEqual(Array(h.events.prefix(7)),
                       ["kestirme:Kameraya_Gec", "bağlantı açıldı",
                        "oturum",
                        "kestirme:Kameraya_Gec", "bağlantı açıldı"],
                       "Bağlanılamayınca kamera baştan hazırlanır (kestirme, Bluetooth, bağlanma)")
        // Yeniden hazırlandıktan sonra "Başla" süreyi hemen başlatır
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(h.camera.seriesCalls.count, 2)
        XCTAssertEqual(h.camera.seriesHeldAtStart, [false, true])
    }

    func testTwoSessionsInARowKeepTheNumberingAndPrepareTheCameraEachTime() async {
        let h = harness(seriesResults: [series(), series()],
                        pageReplies: [.success([FakeAnswering.reply(1), FakeAnswering.reply(2)]), .success([FakeAnswering.reply(3)])])
        _ = await h.startListening()
        reply(h, "başla")
        let first = await waitUntil(45) { h.vm.answers.count == 2 && self.questionOpen(h) }
        XCTAssertTrue(first, "\(h.speaker.spoken)")
        reply(h, "başla")
        let second = await waitUntil(45) { h.vm.answers.count == 3 && self.questionOpen(h) }
        XCTAssertTrue(second, "\(h.speaker.spoken)")
        XCTAssertEqual(h.answering.pageCalls.map { $0.expectedNumber }, [1, 3], "İkinci oturum numaraya kaldığı yerden devam eder")
        XCTAssertEqual(h.camera.seriesHeldAtStart, [true, true], "Her oturum hazır bekleyen bağlantıyla hemen başlar")
        XCTAssertEqual(h.events.filter { $0 == "oturum" }.count, 2)
        XCTAssertEqual(h.events.filter { $0 == "bağlantı açıldı" }.count, 3, "Açılışta ve her oturumdan sonra kamera hazırlanır")
        XCTAssertEqual(h.events.filter { $0 == "kestirme:Hücresele_Gec" }.count, 2, "Her çekimden sonra internete dönülür")
        XCTAssertEqual(h.vm.questions.map { $0.number }, [1, 2, 3])
        XCTAssertEqual(h.speaker.spoken.filter { $0 == Say.seriesGo }.count, 2)
    }

    func testWithoutCameraShortcutsTheSeriesModeStaysOutAndQuestionsAreReadAloud() async {
        let h = harness(seriesResults: [series()], pageReplies: [])
        h.vm.cameraSettings.cameraShortcutName = ""
        _ = await h.startListening()
        XCTAssertEqual(h.camera.holdOpens, 0, "Kamera kullanılamıyorsa bağlanılmaz")
        XCTAssertEqual(h.vm.listenMode, .question, "Sorular sesle okunur")
        XCTAssertEqual(h.speaker.spoken, [Say.readyCameraMissing])
        XCTAssertTrue(h.events.isEmpty, "\(h.events)")
    }

    func testAPhoneThatDidNotJoinTheCameraWiFiGetsTheWiFiRepairAtOnceInsteadOfWaitingForTheConnectionToTimeOut() async {
        let h = harness(seriesResults: [], pageReplies: [])
        h.camera.wifiMissingChecks = 1000   // iPhone kamera ağına kendiliğinden girmedi
        h.trackEvents { name in
            if name == "Kameraya_Gec" { h.health.internet = false }
            if name == "Hücresele_Gec" { h.health.internet = true }
            if name == "Hücresel_Ac" { h.health.internet = true }
            if name == "Kamera_Onar" { h.camera.wifiMissingChecks = 0 }   // Wi-Fi kapat-aç: kamera ağına girildi
        }
        _ = await h.startListening()
        XCTAssertEqual(h.events, ["kestirme:Kameraya_Gec", "kestirme:Kamera_Onar", "bağlantı açıldı"],
                       "Wi-Fi onarımı kameraya bağlanma DENENMEDEN önce çalışır (15 sn'lik bağlanma ve tarama beklenmez)")
        XCTAssertEqual(h.camera.holdOpens, 1, "Bağlanma tek denemede oldu: boşa deneme yok")
        XCTAssertTrue(h.camera.holding)
        XCTAssertEqual(h.vm.listenMode, .cameraChoice)
    }

    func testAPhoneThatJoinedByItselfGetsNoWiFiRepair() async {
        let h = harness(seriesResults: [], pageReplies: [])
        _ = await h.startListening()
        XCTAssertFalse(h.shortcuts.runs.contains("Kamera_Onar"), "Telefon kamera ağındaysa Wi-Fi'ye dokunulmaz")
    }

    func testWithoutAWiFiRepairShortcutTheCameraIsStillTried() async {
        let h = harness(seriesResults: [], pageReplies: [])
        h.settings.wifiShortcut = ""
        h.camera.wifiMissingChecks = 1000
        _ = await h.startListening()
        XCTAssertFalse(h.shortcuts.runs.contains("Kamera_Onar"))
        XCTAssertEqual(h.camera.holdOpens, 1, "Onarım kestirmesi yoksa yine de kameraya bağlanılır")
        XCTAssertTrue(h.camera.holding)
    }

    func testSilenceNeverStartsTheSessionByItself() async {
        let h = harness(seriesResults: [series()], pageReplies: [])
        _ = await h.startListening()
        for _ in 0..<(T.cameraAsks + 2) {
            await h.vm.choiceSilence()
        }
        XCTAssertEqual(h.camera.seriesCalls.count, 0, "Komut gelmedikçe 60 sn kendiliğinden başlamaz")
        XCTAssertEqual(h.vm.listenMode, .cameraChoice, "Komut beklenmeye devam edilir")
        XCTAssertTrue(h.camera.holding)
        XCTAssertFalse(h.speaker.spoken.contains(Say.cameraAutoStart))
    }

    func testNoWhileWaitingKeepsTheCameraReadyAndNeverReadsByVoice() async {
        let h = harness(seriesResults: [series()], pageReplies: [])
        _ = await h.startListening()
        reply(h, "hayır")
        let waiting = await waitUntil(45) { h.speaker.spoken.last == Say.seriesWaiting && self.questionOpen(h) }
        XCTAssertTrue(waiting, "\(h.speaker.spoken)")
        XCTAssertEqual(h.camera.seriesCalls.count, 0)
        XCTAssertTrue(h.camera.holding)
        XCTAssertFalse(h.speaker.spoken.contains(Say.cameraDeclined), "İnternet kapalıyken sesle okuma kipine geçilmez")
    }

    func testTheStartWordMeansYesAndTheNegativeMeansNo() {
        XCTAssertEqual(SpokenReply.cameraChoice("başla"), .yes)
        XCTAssertEqual(SpokenReply.cameraChoice("Başlayalım"), .yes)
        XCTAssertEqual(SpokenReply.cameraChoice("evet başla"), .yes)
        XCTAssertEqual(SpokenReply.cameraChoice("başlama"), .no)
        XCTAssertEqual(SpokenReply.cameraChoice("hayır"), .no)
        XCTAssertNil(SpokenReply.cameraChoice("bitir"))
    }

    func testNoInternetAlarmRepairsWhileTheCameraWaitsWithoutInternet() async {
        let h = harness(seriesResults: [series()], pageReplies: [])
        _ = await h.startListening()
        let shortcutsBefore = h.shortcuts.runs.count
        await h.vm.runRecovery(.network)
        XCTAssertEqual(h.shortcuts.runs.count, shortcutsBefore, "Kamera hazır beklerken internet BİLEREK kapalıdır: onarım kestirmesi çalışmaz")
        XCTAssertEqual(h.vm.phase, .listening)
        XCTAssertTrue(h.camera.holding)
    }

    func testEndingTheTestClosesTheWaitingCameraAndBringsTheInternetBack() async {
        let h = harness(seriesResults: [], pageReplies: [])
        _ = await h.startListening()
        XCTAssertTrue(h.camera.holding)
        h.vm.endTest()
        XCTAssertFalse(h.camera.holding, "Hazır bekleyen kamera bağlantısı kapanır")
        let back = await waitUntil(5) { h.shortcuts.runs.contains("Hücresele_Gec") }
        XCTAssertTrue(back, "Telefon kameranın Wi-Fi'sinde kalmasın: internet kestirmesi çalışır")
    }

    func testACameraThatCannotBeReachedAtStartFallsBackToTheOldStartWithInternet() async {
        let h = harness(seriesResults: [], pageReplies: [])
        h.camera.holdResults = Array(repeating: .failure(.notConnected), count: T.cameraStartRepairs + 1)
        _ = await h.startListening()
        XCTAssertFalse(h.camera.holding)
        XCTAssertTrue(h.shortcuts.runs.contains("Hücresele_Gec"), "Kameraya ulaşılamadıysa internete dönülür")
        XCTAssertEqual(h.vm.listenMode, .question, "Sorular sesle okunur")
        XCTAssertTrue(h.speaker.spoken.contains(Say.readyCameraDown(minutes: AppSettings.clampCameraCheckMinutes(h.settings.cameraCheckMinutes))))
    }

    func testTheStartIsAnnouncedOnceAndNothingIsSaidWhileTheCameraRuns() async {
        let h = harness(seriesResults: [series()], pageReplies: [.success([FakeAnswering.reply(1)])])
        var spokenBefore = -1
        var handlersSet = true
        h.camera.onSeries = {
            spokenBefore = h.speaker.spoken.count
            handlersSet = h.camera.onSay != nil || h.camera.onSayWait != nil
        }
        _ = await h.startListening()
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        guard spokenBefore > 0 else { return XCTFail("Oturum başlamadı: \(h.speaker.spoken)") }
        XCTAssertEqual(h.speaker.spoken.filter { $0 == Say.seriesGo }.count, 1, "\"Başladı.\" oturum başında bir kez")
        XCTAssertEqual(h.speaker.spoken[spokenBefore - 1], Say.seriesGo, "Çekimden hemen önce söylenen son cümle \"Başladı.\"dır: süre ondan sonra başlar")
        XCTAssertFalse(h.speaker.spoken.contains(Say.seriesStarting(seconds: 60)), "Kamera hazırken uzun duyuru yoktur")
        XCTAssertFalse(handlersSet, "Kameranın konuşma bağlantıları oturumda verilmez: çekim sessizdir")
        let seriesDone = Say.seriesDone(taken: 75, planned: 75)
        XCTAssertEqual(h.speaker.spoken[spokenBefore], seriesDone, "Çekim sırasında ve hemen ardından duyuruya kadar hiçbir şey söylenmez")
    }





    // MARK: Kamera "Başla"dan sonra açılır ve telefonun mikrofonu otomatik seçilir (17.11.2026)

    /// "Başla"dan sonra açılan yeni düzen (sınama düzeneğinde varsayılan kapalıdır: eski hazır bekleme testleri onunla yazıldı)
    private func afterGoHarness(seriesResults: [Result<PageSeries, CameraFailure>], replies: [Result<[GeminiReply], Error>]) -> SessionHarness {
        let h = harness(seriesResults: seriesResults, pageReplies: replies)
        h.cameraSettings.cameraAfterGo = true
        return h
    }

    func testTheCameraStaysClosedUntilStartThenOpensAndTheStartWordComesWhenItIsUp() async {
        let h = afterGoHarness(seriesResults: [series()], replies: [.success([FakeAnswering.reply(1), FakeAnswering.reply(2)])])
        _ = await h.startListening()
        XCTAssertEqual(h.events, [], "\"Başla\"dan önce kameraya geçilmez ve bağlanılmaz")
        XCTAssertFalse(h.camera.holding, "Kamera kapalı")
        XCTAssertTrue(h.health.internet, "Kamera kapalı: internet açık")
        XCTAssertEqual(h.vm.listenMode, .cameraChoice, "Talimat beklenir")
        XCTAssertEqual(h.speaker.spoken.last, Say.askCameraSeries(seconds: 60))
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 2 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(Array(h.events.prefix(3)), ["kestirme:Kameraya_Gec", "bağlantı açıldı", "oturum"],
                       "\"Başla\" denince kameraya geçilir, kulaklık için Bluetooth açılır, bağlanılır ve çekilir")
        XCTAssertEqual(h.shortcuts.runs.filter { $0 == "Kameraya_Gec" }.count, 1, "Sıradaki talimat için kamera önceden açılmaz")
        XCTAssertFalse(h.camera.holding, "Oturum bitince kamera kapalı")
        XCTAssertEqual(h.camera.seriesHeldAtStart, [true], "Çekim açılan bağlantıyla başladı")
        let spoken = h.speaker.spoken
        guard let opening = spoken.firstIndex(of: Say.seriesConnecting), let go = spoken.firstIndex(of: Say.seriesGo) else {
            return XCTFail("\(spoken)")
        }
        XCTAssertLessThan(opening, go, "Önce \"Kamera açılıyor.\", görüntü gelince \"Başladı.\"")
        let countdown = [Say.seriesGetReady] + (1...5).reversed().map { Say.seriesCountdownNumber($0) }
        XCTAssertEqual(Array(spoken[(opening + 1)..<go]), countdown, "Kamera açılınca \"Hazır olun\" ve 5'ten 1'e geri sayım, ardından \"Başladı.\"")
        XCTAssertGreaterThanOrEqual(h.sleepLog.entries.filter { $0.seconds == 1.0 }.count, 5, "Sayılar saniyede bir söylenir")
        XCTAssertEqual(spoken.last, Say.askCameraSeries(seconds: 60), "Bitince sıradaki talimat sorulur")
    }



    func testTheCountdownWordsAreSpokenAsNumbersFromFiveToOne() {
        XCTAssertEqual((1...5).reversed().map { Say.seriesCountdownNumber($0) }, ["Beş", "Dört", "Üç", "İki", "Bir"])
        XCTAssertEqual(T.seriesCountdown, 5)
        XCTAssertTrue(Say.askCameraSeries(seconds: 60).contains("geri sayımla başlayacak"), "Talimat geri sayımla başlanacağını söyler")
    }


    func testACameraThatCannotBeOpenedAfterStartFallsBackWithoutStartingTheTime() async {
        let h = afterGoHarness(seriesResults: [], replies: [])
        h.camera.holdResults = Array(repeating: .failure(.notConnected), count: T.cameraRepairs + 1)
        _ = await h.startListening()
        reply(h, "başla")
        let fallen = await waitUntil(60) { h.vm.listenMode == .question && h.vm.phase == .listening }
        XCTAssertTrue(fallen, "\(h.speaker.spoken)")
        XCTAssertEqual(h.camera.seriesCalls.count, 0, "Süre hiç başlamadı")
        XCTAssertTrue(h.speaker.spoken.contains(Say.cameraFailed(.notConnected, down: true, minutes: h.settings.cameraCheckMinutes)))
        XCTAssertTrue(h.health.internet, "Telefon kameranın Wi-Fi'sinde kalmaz")
    }

    /// 17.11.2026 günlüğü: kamera "Başla"yı beklerken her 5 sn'de internet yoklaması gidiyordu; hücresel yol denenince iOS "hücresel veri kapalı" uyarısı çıkıyordu
    func testNoInternetProbeIsSentWhileTheCameraWaitsForStart() async {
        let h = harness(seriesResults: [], pageReplies: [])
        h.settings.instantDetection = true
        _ = await h.startListening()
        XCTAssertTrue(h.camera.holding)
        XCTAssertEqual(h.vm.phase, .listening)
        let before = h.health.quickCalls
        h.scheduler.advance(by: Double(T.netBeatEvery) * T.sentinelTick * 4 + 0.1)
        await Task.yield()
        await Task.yield()
        XCTAssertEqual(h.health.quickCalls, before, "Kamera hazır beklerken internet BİLEREK kapalı: nabız yoklaması gönderilmez")
        XCTAssertEqual(h.vm.netPulse, .down)
        XCTAssertTrue(h.camera.holding)
        XCTAssertEqual(h.vm.phase, .listening, "Yoklama olmaması hiçbir onarımı başlatmaz")
    }

    func testTheOldAnnouncementIsUsedWhenTheCameraIsNotWaiting() async {
        // Hazır bekleyen bağlantı koptuysa (kamera bağlı değil) eski düzen: duyuru, kestirme, bağlanma
        let h = harness(seriesResults: [series()], pageReplies: [.success([FakeAnswering.reply(1)])])
        _ = await h.startListening()
        h.camera.closeHeld()   // bağlantı koptu
        XCTAssertFalse(h.camera.holding)
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertTrue(h.speaker.spoken.contains(Say.seriesStarting(seconds: 60, rhythm: h.vm.cameraSettings.seriesGuidance)))
        XCTAssertEqual(h.camera.seriesHeldAtStart, [false])
        XCTAssertEqual(h.events.filter { $0 == "kestirme:Kameraya_Gec" }.count, 3, "Açılış, oturum öncesi ve sıradaki oturum için: üç geçiş")
    }

    func testTheHeadsetDroppingWhileTheCameraIsPreparedDoesNotPauseTheFlow() async {
        let h = harness(seriesResults: [series()], pageReplies: [.success([FakeAnswering.reply(1)])])
        var paused = false
        var cameraShortcuts = 0
        func notePause() { if case .paused = h.vm.phase { paused = true } }
        h.trackEvents { name in
            if name == "Kameraya_Gec" {
                h.health.internet = false
                cameraShortcuts += 1
                if cameraShortcuts == 2 {   // ilki açılışta (kulaklık yerinde), ikincisi oturumdan sonra sıradaki oturum için
                    h.route.change(to: FakeRoute.noHeadphones)   // kestirme kulaklığı kapattı
                    notePause()
                    Task { @MainActor in
                        await Task.yield()
                        await Task.yield()
                        h.route.change(to: FakeRoute.good)       // kulaklık birkaç sn sonra döndü
                    }
                }
            }
            if name == "Hücresele_Gec" { h.health.internet = true }
        }
        h.camera.onSeries = { notePause() }
        _ = await h.startListening()
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(cameraShortcuts, 2)
        XCTAssertFalse(paused, "Kamera hazırlanırken kulaklığın düşmesi duraklatma sayılmaz")
        XCTAssertTrue(h.speaker.spoken.contains(Say.seriesDone(taken: 75, planned: 75)))
        XCTAssertFalse(h.isHardwarePause)
    }

    func testASessionCutShortStillSendsThePhotosItGot() async {
        let h = harness(seriesResults: [series(photos: 40, planned: 75, failure: .noFrames)], pageReplies: [.success([FakeAnswering.reply(1)])])
        _ = await h.startListening()
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertTrue(h.speaker.spoken.contains(Say.seriesDone(taken: 40, planned: 75)), "Yarıda kesilince söylenir; sayı seçilen net görüntü sayısıdır")
        XCTAssertEqual(h.answering.pageCalls.first?.shot.pageCount, 40)
        XCTAssertTrue(h.vm.pendingShots.isEmpty)
    }

    func testASessionThatCannotConnectFallsBackToReadingTheQuestionAloud() async {
        // "Başla": bekleyen bağlantıyla çekilemez; kamera baştan hazırlanmak istenir ama hiç bağlanılamaz (ilk deneme + onarımlar): sesle okumaya dönülür
        let h = harness(seriesResults: [.failure(.notConnected)], pageReplies: [])
        h.camera.holdResults = [.success(())] + Array(repeating: .failure(.notConnected), count: T.cameraRepairs + 1)
        _ = await h.startListening()
        reply(h, "başla")
        let fallen = await waitUntil(60) { h.vm.listenMode == .question && h.vm.phase == .listening }
        XCTAssertTrue(fallen, "\(h.speaker.spoken)")
        XCTAssertEqual(h.camera.seriesCalls.count, 1, "Süre hiç başlamadı")
        XCTAssertTrue(h.speaker.spoken.contains(Say.cameraFailed(.notConnected, down: true, minutes: h.settings.cameraCheckMinutes)))
        XCTAssertTrue(h.vm.pendingShots.isEmpty)
        XCTAssertTrue(h.answering.pageCalls.isEmpty)
    }

    func testAPdfWithNoQuestionSaysSoAndTakesNoNumber() async {
        let empty = GeminiReply(number: nil, option: "", text: "", spoken: "", model: "fake")
        let h = harness(seriesResults: [series(), series()], pageReplies: [.success([empty]), .success([FakeAnswering.reply(1)])])
        _ = await h.startListening()
        reply(h, "başla")
        let said = await waitUntil(45) { h.speaker.spoken.contains(Say.pageNoQuestion) && self.questionOpen(h) }
        XCTAssertTrue(said, "\(h.speaker.spoken)")
        XCTAssertTrue(h.vm.answers.isEmpty, "Soru bulunmayan PDF cevap üretmez")
        XCTAssertEqual(h.vm.nextNumber, 1, "Numara tüketilmez")
        XCTAssertTrue(h.vm.questions.isEmpty, "Satır bırakmaz")
        XCTAssertTrue(h.vm.pendingShots.isEmpty, "Soru bulunmayan PDF de gönderilmiş sayılır")
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(h.answering.pageCalls.map { $0.expectedNumber }, [1, 1])
    }

    func testTheSessionQuestionIsAskedAgainInTheSessionWording() async {
        let h = harness(seriesResults: [], pageReplies: [])
        _ = await h.startListening()
        h.listener.say("şey acaba nasıl")
        h.scheduler.advance(by: T.numberUnclear + 0.1)
        let again = await waitUntil(45) { h.speaker.spoken.last == Say.askCameraSeriesAgain(seconds: 60) && self.questionOpen(h) }
        XCTAssertTrue(again, "\(h.speaker.spoken)")
        XCTAssertEqual(h.camera.seriesCalls.count, 0)
    }

    func testThePdfIsPersistedAsAPageAndMovesToSentWhenAllAnswersAreHeard() async {
        let h = harness(seriesResults: [series()], pageReplies: [.success([FakeAnswering.reply(1), FakeAnswering.reply(2), FakeAnswering.reply(3)])],
                        archive: true)
        _ = await h.startListening()
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 3 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        let summary = h.fileStore!.summary()
        XCTAssertEqual(summary.pending, 0)
        XCTAssertEqual(summary.sent, 1, "PDF, bütün cevapları duyulunca Gönderilen klasörüne taşınır")
    }

    func testACaptureStoreRestoresAPageAsAPage() {
        let root = makeTempFolder("g526-sayfa")
        let store = FileCaptureStore(root: root)
        store.prepare()
        _ = store.keep(FakeCamera.page(7), kind: .page)
        _ = store.keep(FakeCamera.shot(video: false), kind: .question)
        let restored = store.restorePending()
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(restored.filter { $0.isPage }.count, 1, "Sayfa yeniden açılınca da sayfa olarak geri yüklenir")
        XCTAssertEqual(restored.filter { !$0.isPage }.count, 1)
    }

    // MARK: Ayarlar

    func testSeriesSettingsDefaultsAndRanges() {
        let defaults = UserDefaults(suiteName: "g526.testler.\(UUID().uuidString)")!
        let settings = CameraSettings(defaults: defaults)
        XCTAssertTrue(settings.pageSeries, "Toplu çekim varsayılan AÇIK")
        XCTAssertEqual(settings.seriesSeconds, 60, "Oturum süresi varsayılan 60 sn (hedef 2 sayfa, saniyede 2 kare)")
        defaults.set(1, forKey: "seriesScanSeconds")
        XCTAssertEqual(CameraSettings(defaults: defaults).seriesSeconds, 30, "En az 30 sn")
        defaults.set(999, forKey: "seriesScanSeconds")
        let clamped = CameraSettings(defaults: defaults)
        XCTAssertEqual(clamped.seriesSeconds, 180, "En çok 180 sn")
        defaults.set(74, forKey: "seriesScanSeconds")
        XCTAssertEqual(CameraSettings(defaults: defaults).seriesSeconds, 70, "Süre 10 sn'lik dilimlere tamamlanır: söylenen süre çekilen süreyle aynı")
        let old = UserDefaults(suiteName: "g526.testler.\(UUID().uuidString)")!
        old.set(15, forKey: "seriesSeconds")   // eski sürümün "sayfa başına sn" anahtarı yeni süreyi etkilemez
        old.set(5, forKey: "seriesPages")
        old.set(75, forKey: "seriesTotalSeconds")
        old.set(125, forKey: "seriesSessionSeconds")   // 125 sn'lik (5 sayfa) eski anahtar da bırakıldı: yeni varsayılan 60 sn geçerli
        XCTAssertEqual(CameraSettings(defaults: old).seriesSeconds, 60)
        clamped.pageSeries = false
        XCTAssertFalse(CameraSettings(defaults: defaults).pageSeries, "Ayar kalıcıdır")
    }

    /// Telefon hiçbir karede yazı okuyamasa da çekim çöpe atılmaz (kullanıcı kararı 2026-11-17): en net kareler klasöre yazılır, Gemini'ye gider ve
    /// cevaplar okunur; kullanıcıya yazının net okunamadığı söylenir. Gemini daha iyi okur; "okunabilir soru yok" diye işlem aksamaz
    func testASessionWhoseTextCouldNotBeReadStillIsKeptInTheFolderSentToGeminiAndAnswered() async {
        let h = harness(seriesResults: [series(photos: 16, planned: 16, readable: false)], pageReplies: [.success([FakeAnswering.reply(1)])], archive: true)
        _ = await h.startListening()
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertTrue(h.speaker.spoken.contains(Say.seriesDone(taken: 16, planned: 16, readable: false)), "\(h.speaker.spoken)")
        XCTAssertEqual(h.answering.pageCalls.count, 1, "Okunamayan çekim de Gemini'ye gider")
        XCTAssertEqual(h.answering.pageCalls.first?.shot.pageCount, 16)
        XCTAssertFalse(h.speaker.spoken.contains(where: { $0.contains("Gemini'ye gönderilmedi") }))
        XCTAssertNil(h.vm.cameraDownSince)
        let summary = h.fileStore!.summary()
        XCTAssertEqual(summary.pending, 0)
        XCTAssertEqual(summary.sent, 1, "Çekim klasöre yazıldı ve cevapları duyulunca Gönderilen'e taşındı")
    }

    /// Gemini görüntülerde soru bulamazsa söylenir, sıradaki çekim için kamera yeniden hazırlanır
    func testWhenGeminiFindsNoQuestionInAWeakSessionTheCameraIsOfferedAgain() async {
        let empty = GeminiReply(number: nil, option: "", text: "", spoken: "", model: "fake")
        let h = harness(seriesResults: [series(photos: 16, planned: 16, readable: false), series()],
                        pageReplies: [.success([empty]), .success([FakeAnswering.reply(1)])])
        _ = await h.startListening()
        reply(h, "başla")
        let again = await waitUntil(45) { h.speaker.spoken.contains(Say.pageNoQuestion) && self.questionOpen(h) }
        XCTAssertTrue(again, "\(h.speaker.spoken)")
        reply(h, "başla")
        let second = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(second, "\(h.speaker.spoken)")
        XCTAssertEqual(h.answering.pageCalls.count, 2)
        XCTAssertEqual(h.camera.seriesCalls.count, 2)
    }

    /// Toplu çekimde kare 1080p olmalı (640×360'ta yazı okunmaz): düşük kalite ayarı yalnız toplu çekim kapalıyken geçerlidir
    func testTheSeriesAlwaysAsksForTheFullHdStream() {
        XCTAssertEqual(CameraCaptureController.streamChoice(quality: 1, series: true).stream, 1)
        XCTAssertEqual(CameraCaptureController.streamChoice(quality: 2, series: true).stream, 1, "Düşük kalite ayarı toplu çekimde yok sayılır")
        XCTAssertEqual(CameraCaptureController.streamChoice(quality: 2, series: true).state, 1)
        XCTAssertEqual(CameraCaptureController.streamChoice(quality: 2, series: false).stream, 2, "Eski tek soru çekiminde ayar geçerli")
        XCTAssertEqual(CameraCaptureController.streamChoice(quality: 1, series: false).stream, 1)
    }

    // MARK: Tek PDF ve boyut bütçesi

    /// Gürültülü (sıkışması zor) bir JPEG: gerçek bir sayfa fotoğrafının boyutuna yakın (1 piksel = 1 nokta: telefonun ekran ölçeğine bağlı değil)
    private func noisyJPEG(size: CGSize = CGSize(width: 960, height: 540), quality: CGFloat = 0.92) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.jpegData(withCompressionQuality: quality) { ctx in
            for _ in 0..<2500 {
                let r = CGFloat.random(in: 0...1)
                let g = CGFloat.random(in: 0...1)
                let b = CGFloat.random(in: 0...1)
                UIColor(red: r, green: g, blue: b, alpha: 1).setFill()
                ctx.fill(CGRect(x: CGFloat.random(in: 0..<size.width), y: CGFloat.random(in: 0..<size.height), width: 40, height: 20))
            }
        }
    }

    func testPhotosThatFitTheBudgetAreLeftUntouched() {
        let jpegs = (0..<4).map { _ in noisyJPEG() }
        let fitted = PageDocument.fit(jpegs, budget: jpegs.reduce(0) { $0 + $1.count } + 1000)
        XCTAssertEqual(fitted, jpegs, "Bütçeye sığan fotoğraflar yeniden sıkıştırılmaz")
    }

    func testPhotosOverTheBudgetAreRecompressedToFitWithoutLosingAny() {
        let jpegs = (0..<12).map { _ in noisyJPEG() }
        let raw = jpegs.reduce(0) { $0 + $1.count }
        let budget = raw / 2
        let fitted = PageDocument.fit(jpegs, budget: budget)
        XCTAssertEqual(fitted.count, jpegs.count, "Hiçbir fotoğraf atılmaz")
        XCTAssertLessThanOrEqual(fitted.reduce(0) { $0 + $1.count }, budget, "Toplam bütçeye sığar")
        XCTAssertTrue(fitted.allSatisfy { UIImage(data: $0) != nil }, "Yeniden sıkıştırılan fotoğraflar okunur")
        let pdf = PageDocument.make(jpegs: fitted)
        XCTAssertEqual(pdf.map { PageDocument.pageCount(of: $0) }, 12, "PDF her fotoğraf için bir sayfa taşır")
    }

    func testRecompressionCanAlsoShrinkTheImage() {
        let jpeg = noisyJPEG()
        let small = PageDocument.recompress(jpeg, quality: 0.6, scale: 0.5)
        XCTAssertNotNil(small)
        if let small = small, let image = UIImage(data: small) {
            XCTAssertEqual(Int(image.size.width * image.scale), 480, accuracy: 2)
        }
    }

    // MARK: Gemini isteği ve cevap satırları

    func testSeveralAnswerLinesAreParsedInOrderAndDuplicatesAreDropped() {
        let lines = AnswerParser.parseLines("Soru 4, Denizli, Örgütsel Davranış\n\nSoru 5, Adana, Yönetim\nSoru 4, Bursa, Başka")
        XCTAssertEqual(lines.map { $0.number }, [4, 5])
        XCTAssertEqual(lines.first?.option, "Denizli")
        XCTAssertEqual(lines.last?.spoken, "Soru 5, Adana, Yönetim")
    }

    func testTheNoQuestionMarkerGivesOneEmptyReplyAndNoMarkerAnswersGiveNone() {
        XCTAssertTrue(AnswerParser.parseLines("SORU YOK").isEmpty)
        XCTAssertTrue(AnswerParser.isNoQuestion("soru yok."))
        let parsed = GeminiAnswerService.parsePage("SORU YOK")
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed.first?.spoken, "")
        XCTAssertNil(parsed.first?.number)
        XCTAssertTrue(GeminiAnswerService.parsePage("").isEmpty, "Boş cevap hâlâ hata sayılır")
        XCTAssertEqual(GeminiAnswerService.parsePage("Soru 2, Ceyhan, Pazarlama").count, 1)
    }

    func testThePageRequestAsksForEveryQuestionOnThePageAndSendsThePdf() throws {
        var page = FakeCamera.page(1)
        page.extraInstruction = "Şıklar küçük yazılmış"
        let body = try GeminiAnswerService.captureBody(page, expectedNumber: 4, page: true)
        let object = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        let system = (((object["systemInstruction"] as! [String: Any])["parts"] as! [[String: Any]])[0]["text"] as! String)
        XCTAssertTrue(system.contains("HER SORU İÇİN AYRI BİR SATIR"))
        XCTAssertTrue(system.contains("eşit sürede gösterilmez"), "Sayfaların eşit sürede gösterilmediği, sayfa sayısının belli olmadığı söylenir")
        XCTAssertTrue(system.contains("ortak paragraf"), "Paragrafa bağlı soruların hepsi cevaplanır")
        XCTAssertTrue(system.contains("SORU YOK"))
        let contents = object["contents"] as! [[String: Any]]
        let parts = contents[0]["parts"] as! [[String: Any]]
        let inline = parts.compactMap { $0["inline_data"] as? [String: Any] ?? $0["inlineData"] as? [String: Any] }
        XCTAssertEqual(inline.count, 1, "Toplu çekimde yalnız PDF gider (video yok)")
        let mime = (inline.first?["mime_type"] as? String) ?? (inline.first?["mimeType"] as? String)
        XCTAssertEqual(mime, "application/pdf")
        let text = parts.last?["text"] as? String ?? ""
        XCTAssertTrue(text.contains("Soru 4"))
        XCTAssertTrue(text.contains("bütün soruları"))
        XCTAssertTrue(text.contains("Şıklar küçük yazılmış"))
    }

    /// Kamera soruyu tek karede göstermeyebilir: kök bir karede, şıklar sonrakinde. Gemini'ye parçaları örtüşen satırlardan birleştirmesi söylenir
    func testThePagePromptTellsGeminiToStitchQuestionsSplitAcrossFrames() throws {
        let body = try GeminiAnswerService.captureBody(FakeCamera.page(1), expectedNumber: 1, page: true)
        let object = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        let system = (((object["systemInstruction"] as! [String: Any])["parts"] as! [[String: Any]])[0]["text"] as! String)
        XCTAssertTrue(system.contains("BÖLÜNMÜŞ SORULAR"))
        XCTAssertTrue(system.contains("KISMEN ÖRTER"), "Ardışık karelerin birbirini örttüğü söylenir")
        XCTAssertTrue(system.contains("çıpa"), "Ortak satır ve şık harfleri birleştirme çıpasıdır")
        XCTAssertTrue(system.contains("YALNIZ aynı soruya ait parçaları"), "Komşu sorular birbirine karıştırılmaz")
        XCTAssertTrue(system.contains("tahmin yürütme"), "Birleştirmeye rağmen eksik kalan soru için satır yazılmaz")
        XCTAssertFalse(system.contains("saniyede bir çekilmiş"), "Kareler artık her saniyeden değil, seçilmiş net karelerdir")
        let contents = object["contents"] as! [[String: Any]]
        let parts = contents[0]["parts"] as! [[String: Any]]
        let text = parts.last?["text"] as? String ?? ""
        XCTAssertTrue(text.contains("birkaç kareye bölünmüş olabilir"))
        XCTAssertTrue(text.contains("zaman sırasıyla"))
    }

    // MARK: Süre tek sınır, cevaplar arası 2 sn

    func testTheSessionAnnouncementTalksOnlyAboutTheDuration() {
        let ask = Say.askCameraSeries(seconds: 60)
        XCTAssertTrue(ask.contains("geri sayımla başlayacak; süreniz 60 saniye"), "Talimat: komut ve süre")
        XCTAssertFalse(ask.contains("Evet"), "Evet / hayır sorulmaz: talimat beklenir")
        XCTAssertEqual(Say.seriesGo, "Başladı.")
        let starting = Say.seriesStarting(seconds: 60)
        XCTAssertTrue(starting.contains("60 saniye"))
        XCTAssertFalse(starting.lowercased().contains("her sayfa"), "Sayfa sayısı ya da sayfa başına süre söylenmez")
        XCTAssertFalse(Say.askCameraSeries(seconds: 60).lowercased().contains("sayfa çekilecek"))
        XCTAssertFalse(Say.seriesDone(taken: 75, planned: 75).contains("sayfalık"), "PDF'in fotoğraf sayısı sayfa gibi söylenmez")
    }

    func testEveryAnswerOfThePdfIsFollowedByATwoSecondGapExceptTheLast() async {
        let h = harness(seriesResults: [series()],
                        pageReplies: [.success([FakeAnswering.reply(1), FakeAnswering.reply(2), FakeAnswering.reply(3)])])
        _ = await h.startListening()
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 3 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(T.answerGap, 2, "Cevaplar arası boşluk 2 sn")
        let gaps = answerGaps(h)
        XCTAssertEqual(gaps.count, 2, "Üç cevap arasında iki boşluk: sonuncudan sonra yoktur")
        for gap in gaps {
            XCTAssertTrue(h.speaker.spoken[gap - 1].hasPrefix("Soru"), "Boşluktan önce bir cevap okunmuştur")
            XCTAssertTrue(h.speaker.spoken[gap].hasPrefix("Soru"), "Boşluktan sonra sıradaki cevap okunur")
        }
        let answers = h.speaker.spoken.filter { $0.hasPrefix("Soru") }
        XCTAssertEqual(answers, ["Soru 1, Denizli, Örgütsel Davranış", "Soru 2, Denizli, Örgütsel Davranış", "Soru 3, Denizli, Örgütsel Davranış"],
                       "Her cevap soru numarası, şık sözcüğü ve doğru şıkkın metniyle, sırayla okunur")
    }

    func testReadingManyAnswersInARowIsNeverMistakenForAStuckSession() async {
        let h = harness(seriesResults: [series()],
                        pageReplies: [.success([FakeAnswering.reply(1), FakeAnswering.reply(2), FakeAnswering.reply(3)])])
        h.speaker.holdWhen = { $0.hasPrefix("Soru 1,") || $0.hasPrefix("Soru 2,") }
        _ = await h.startListening()
        reply(h, "başla")
        let first = await waitUntil(45) { h.speaker.spoken.contains { $0.hasPrefix("Soru 1,") } }
        XCTAssertTrue(first, "\(h.speaker.spoken)")
        h.vm.watchedTicks = 100_000   // gözcü sınırını çoktan aşmış gibi: uzun okuma sürüyor
        h.speaker.release()
        let second = await waitUntil(45) { h.speaker.spoken.contains { $0.hasPrefix("Soru 2,") } }
        XCTAssertTrue(second, "\(h.speaker.spoken)")
        XCTAssertEqual(h.vm.watchedTicks, 0, "Her cevap kendi süresini alır: art arda okunan cevaplar toplamda takılma sayılmaz")
        XCTAssertEqual(h.vm.stuckTrips, 0)
        h.speaker.holdWhen = nil
        h.speaker.release()
        let done = await waitUntil(45) { h.vm.answers.count == 3 }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
    }

    func testASingleAnswerHasNoGap() async {
        let h = harness(seriesResults: [series()], pageReplies: [.success([FakeAnswering.reply(1)])])
        _ = await h.startListening()
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 1 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertTrue(answerGaps(h).isEmpty, "Tek cevaplık PDF'te cevap arası boşluk yoktur")
    }

    func testAPdfOfAnyNumberOfPagesIsOneRequest() async {
        // 75 sn'de 3 sayfa da gösterilebilir, 10 sayfa da: soru sayısı sabit değildir, hepsi tek istekte gider ve hepsi okunur
        let replies = (1...9).map { FakeAnswering.reply($0) }
        let h = harness(seriesResults: [series()], pageReplies: [.success(replies)])
        _ = await h.startListening()
        reply(h, "başla")
        let done = await waitUntil(45) { h.vm.answers.count == 9 && self.questionOpen(h) }
        XCTAssertTrue(done, "\(h.speaker.spoken)")
        XCTAssertEqual(h.answering.pageCalls.count, 1)
        XCTAssertEqual(answerGaps(h).count, 8, "9 cevap arasında 8 boşluk")
    }

    // MARK: Kamera: görüntü gelmeyen bağlantıda erken vazgeçme

    func testAConnectionThatGivesNoVideoIsDroppedTwentySecondsAfterTheHandshake() {
        typealias C = CameraCaptureController
        XCTAssertEqual(C.videoWaitSeconds, 20)
        // el sıkışma yok: tam süre beklenir
        XCTAssertFalse(C.shouldGiveUp(elapsed: 39, limit: 40, handshakeAge: nil, grace: true))
        XCTAssertTrue(C.shouldGiveUp(elapsed: 40, limit: 40, handshakeAge: nil, grace: true))
        // el sıkışıldı ama görüntü gelmiyor: 20 sn sonra bırakılır (40 sn beklenmez)
        XCTAssertFalse(C.shouldGiveUp(elapsed: 25, limit: 40, handshakeAge: 19.9, grace: true))
        XCTAssertTrue(C.shouldGiveUp(elapsed: 25, limit: 40, handshakeAge: 20, grace: true))
        // kesin sınır (oturum başı, 15 sn): el sıkışılsa da sınırdan sonra beklenmez
        XCTAssertTrue(C.shouldGiveUp(elapsed: 15, limit: 15, handshakeAge: 5, grace: false))
        XCTAssertFalse(C.shouldGiveUp(elapsed: 14, limit: 15, handshakeAge: 5, grace: false))
        // sınırın hemen sonunda el sıkışılırsa ek süre tanınır, ama en çok `connectGraceSeconds` kadar
        XCTAssertFalse(C.shouldGiveUp(elapsed: 41, limit: 40, handshakeAge: 3, grace: true))
        XCTAssertTrue(C.shouldGiveUp(elapsed: 55, limit: 40, handshakeAge: 15, grace: true))
    }

    func testTheLinkQualityIsGradedFromTheRepeatAndLossRatios() {
        // Günlükteki iyi oturumlar: tekrar %0,9–6,7, kayıp %0–0,2 → iyi / orta; görüntü gelmeyenler: tekrar %12–57 → zayıf
        XCTAssertEqual(LinkQuality.level(packets: 7940, lost: 0, repeated: 85), .good)
        XCTAssertEqual(LinkQuality.level(packets: 5984, lost: 0, repeated: 53), .good)
        XCTAssertEqual(LinkQuality.level(packets: 7509, lost: 16, repeated: 501), .fair)
        XCTAssertEqual(LinkQuality.level(packets: 842, lost: 34, repeated: 186), .weak)
        XCTAssertEqual(LinkQuality.level(packets: 463, lost: 51, repeated: 178), .weak)
        XCTAssertEqual(LinkQuality.level(packets: 0, lost: 0, repeated: 0), .weak, "Hiç paket gelmediyse bağlantı kullanılamaz")
        XCTAssertEqual(LinkQuality.text(packets: 842, lost: 34, repeated: 186), "kayıp %3.9, tekrar %22.1, bağlantı zayıf")
    }
}
