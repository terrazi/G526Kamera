import XCTest
@testable import G526CameraDrive

/// Ayrıntılı çözüm (kullanıcı isteği 2026-11-25): 30 soruluk ALES sayısal denemesinde tek istekte 13 yanlış çıkmıştı. Windows programında
/// denenip işe yarayan iki değişiklik buraya taşındı: sistem komutuna eklenen çözüm kuralları ve sayfa taramasında en yüksek düşünme düzeyi.
/// Seçenek kapalıyken istek önceki sürümdekiyle aynıdır; açıkken kurallar her isteğe, yüksek düşünme düzeyi yalnız sayfa isteğine girer.
@MainActor
final class DetailedSolvingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        FakeGeminiProtocol.reset()
    }

    // MARK: Yardımcılar

    private func json(_ object: [String: Any]) -> Data {
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private func ok(_ text: String) -> FakeGeminiProtocol.Reply {
        let candidate: [String: Any] = ["finishReason": "STOP", "content": ["parts": [["text": text]]]]
        return FakeGeminiProtocol.Reply(status: 200, body: json(["candidates": [candidate]]), error: nil)
    }

    private func refusal(_ status: Int, _ message: String) -> FakeGeminiProtocol.Reply {
        let error: [String: Any] = ["code": status, "message": message]
        return FakeGeminiProtocol.Reply(status: status, body: json(["error": error]), error: nil)
    }

    private func queue(_ replies: [FakeGeminiProtocol.Reply]) {
        FakeGeminiProtocol.lock.lock()
        FakeGeminiProtocol.replies = replies
        FakeGeminiProtocol.lock.unlock()
    }

    private func sentBodies() -> [Data] {
        FakeGeminiProtocol.lock.lock()
        defer { FakeGeminiProtocol.lock.unlock() }
        return FakeGeminiProtocol.bodies
    }

    private func sentURLs() -> [String] {
        FakeGeminiProtocol.lock.lock()
        defer { FakeGeminiProtocol.lock.unlock() }
        return FakeGeminiProtocol.urls.map { $0.absoluteString }
    }

    private func sent(_ index: Int) throws -> [String: Any] {
        let bodies = sentBodies()
        guard bodies.count > index else {
            XCTFail("Giden istek yok (\(index))")
            return [:]
        }
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: bodies[index]) as? [String: Any])
    }

    private func object(_ data: Data) throws -> [String: Any] {
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func systemTexts(_ body: [String: Any]) -> [String] {
        let parts = ((body["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
        return parts.compactMap { $0["text"] as? String }
    }

    private func thinkingLevel(_ body: [String: Any]) -> String? {
        let config = body["generationConfig"] as? [String: Any]
        return (config?["thinkingConfig"] as? [String: Any])?["thinkingLevel"] as? String
    }

    /// `on`: iki seçenek birden (çözüm kuralları ve yüksek düşünme düzeyi); ayrı ayrı denemek için `rules` / `deep`
    private func service(on: Bool) -> GeminiAnswerService {
        return service(rules: on, deep: on)
    }

    private func service(rules: Bool, deep: Bool) -> GeminiAnswerService {
        let answering = GeminiAnswerService(profiles: testProfiles(count: 1), makeClient: fakeProfileClient)
        answering.solveRulesEnabled = { rules }
        answering.deepThinkingEnabled = { deep }
        return answering
    }

    // MARK: Kurallar

    func testTheRulesCoverTheFourSubjectAreasAndKeepTheAnswerFormat() {
        let rules = GeminiAnswerService.solveRules
        for word in ["GENEL:", "SAYISAL", "TÜRKÇE VE SÖZEL", "İNGİLİZCE", "ALAN BİLGİSİ", "Türk Dili ve Edebiyatı"] {
            XCTAssertTrue(rules.contains(word), "Kurallarda eksik bölüm: \(word)")
        }
        XCTAssertTrue(rules.contains("cevap biçimi yukarıda anlatıldığı gibidir"), "Kurallar cevap biçimini değiştirmez")
        XCTAssertTrue(rules.contains("şıklarda yoksa"), "Bulunan değer şıklarda yoksa çözüm baştan denetlenir")
        XCTAssertTrue(rules.contains("sağlamasını yap"))
        XCTAssertTrue(rules.contains("yalnız metinde söylenene dayan"), "Paragraf sorusunda metnin dışına çıkılmaz")
        XCTAssertTrue(rules.contains("Eser-yazar"), "Alan derslerinde benzer adlar karıştırılmaz")
        XCTAssertFalse(rules.contains("\\"), "Metinde kaçış işareti kalmamalı")
        XCTAssertEqual(GeminiAnswerService.deepLimit, 240, "Yüksek düşünme düzeyinde model başına bekleme")
    }

    // MARK: Kapalıyken eskisi gibi

    func testWithDetailedSolvingOffTheRequestsAreTheOldOnes() async throws {
        let plain = try GeminiAnswerService.requestBody(question: "bir soru", expectedNumber: 1)
        XCTAssertEqual(GeminiAnswerService.body(plain, forModel: "gemini-4-argon"), plain, "Seçenek kapalıyken gövdeye dokunulmaz (bayt bayt aynı)")

        queue([ok("Soru 1, Adana, Bir\nSoru 2, Bursa, İki")])
        let replies = try await service(on: false).answerPage(capture: FakeCamera.page(1, photos: 3), expectedNumber: 1)
        XCTAssertEqual(replies.map { $0.number }, [1, 2])
        let body = try sent(0)
        XCTAssertEqual(systemTexts(body), [GeminiAnswerService.pageSystemPrompt], "Sistem komutu önceki sürümdekiyle aynıdır")
        XCTAssertNil(thinkingLevel(body), "Düşünme düzeyi istenmez: modelin kendi ayarı kullanılır")
    }

    // MARK: Açıkken

    func testThePageRequestCarriesTheRulesAndAsksForTheHighestThinkingLevel() async throws {
        queue([ok("Soru 4, Denizli, Dört\nSoru 5, Erzurum, Beş")])
        let replies = try await service(on: true).answerPage(capture: FakeCamera.page(1, photos: 3), expectedNumber: 4)
        XCTAssertEqual(replies.map { $0.option }, ["Denizli", "Erzurum"], "Cevap biçimi ve çözümü değişmez")
        let body = try sent(0)
        XCTAssertEqual(systemTexts(body), [GeminiAnswerService.pageSystemPrompt, GeminiAnswerService.solveRules],
                       "Okuma komutu aynı kalır; çözüm kuralları ardına eklenir")
        XCTAssertEqual(thinkingLevel(body), "high", "Sayfadaki sorular en yüksek düşünme düzeyiyle çözülür")
        XCTAssertEqual((body["generationConfig"] as? [String: Any])?["mediaResolution"] as? String, "MEDIA_RESOLUTION_HIGH",
                       "Görüntü çözünürlüğü ayarı korunur")
        XCTAssertNotNil(body["contents"], "Görüntü ve soru metni korunur")
    }

    func testASpokenQuestionGetsTheRulesButKeepsItsShortWait() async throws {
        queue([ok("Soru 2, Bursa, Cevap")])
        let reply = try await service(on: true).answer(question: "ikinci soru", english: "", expectedNumber: 2, audio: nil, passage: nil)
        XCTAssertEqual(reply.option, "Bursa")
        let body = try sent(0)
        XCTAssertEqual(systemTexts(body), [GeminiAnswerService.systemPrompt, GeminiAnswerService.solveRules])
        XCTAssertNil(thinkingLevel(body), "Sesli soruda bekleme kısadır: yüksek düşünme düzeyi istenmez")
    }

    func testASingleCapturedQuestionGetsTheRulesToo() async throws {
        queue([ok("Soru 7, Ceyhan, Cevap")])
        let reply = try await service(on: true).answer(capture: CapturedQuestion(photo: Data([1, 2, 3])), expectedNumber: 7)
        XCTAssertEqual(reply.number, 7)
        let body = try sent(0)
        XCTAssertEqual(systemTexts(body), [GeminiAnswerService.captureSystemPrompt, GeminiAnswerService.solveRules])
        XCTAssertNil(thinkingLevel(body))
    }

    func testWithSourcesTheRulesComeBeforeTheSourceInstruction() async throws {
        let answering = service(on: true)
        answering.sourceStore = { _ in "fileSearchStores/depo" }
        queue([ok("Soru 3, Ceyhan, Cevap")])
        _ = try await answering.answer(question: "üçüncü soru", english: "", expectedNumber: 3, audio: nil, passage: nil)
        let body = try sent(0)
        XCTAssertEqual(systemTexts(body), [GeminiAnswerService.systemPrompt, GeminiAnswerService.solveRules, GeminiAnswerService.sourceInstruction],
                       "Sıra: okuma komutu, çözüm kuralları, kaynak talimatı")
        XCTAssertNotNil(body["tools"], "Kaynaklara göre cevaplama ayrıntılı çözümle birlikte çalışır")
    }

    // MARK: Düşünme düzeyini tanımayan model

    func testAModelThatRefusesTheThinkingLevelIsAskedAgainWithoutIt() async throws {
        let answering = service(on: true)
        queue([refusal(400, "Invalid value at 'generation_config.thinking_config': thinking level is not supported by this model"),
               ok("Soru 1, Adana, Bir")])
        let replies = try await answering.answerPage(capture: FakeCamera.page(1, photos: 3), expectedNumber: 1)
        XCTAssertEqual(replies.first?.option, "Adana", "Ayar reddedilse de cevap aynı modelden alınır")
        XCTAssertEqual(sentBodies().count, 2)
        XCTAssertEqual(thinkingLevel(try sent(0)), "high")
        XCTAssertNil(thinkingLevel(try sent(1)), "Aynı istek ayarsız yeniden gönderilir")
        XCTAssertEqual(systemTexts(try sent(1)), [GeminiAnswerService.pageSystemPrompt, GeminiAnswerService.solveRules], "Çözüm kuralları yine gider")
        let urls = sentURLs()
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(urls.first, urls.last, "Yeniden deneme aynı modele gider; sıradaki modele geçilmez")

        queue([ok("Soru 2, Bursa, İki")])
        _ = try await answering.answerPage(capture: FakeCamera.page(2, photos: 3), expectedNumber: 2)
        XCTAssertEqual(sentBodies().count, 3)
        XCTAssertNil(thinkingLevel(try sent(2)), "Ayarı reddeden model aynı çalıştırmada her istekte yeniden denenmez")
    }

    func testOnlyAThinkingMessageCountsAsAThinkingRefusal() {
        XCTAssertTrue(GeminiAnswerService.thinkingRejection(GeminiError("Gemini isteği kabul etmedi (400): Unknown name \"thinkingLevel\"", .http, status: 400)))
        XCTAssertTrue(GeminiAnswerService.thinkingRejection(GeminiError("Gemini isteği kabul etmedi (400): Thinking level HIGH is not supported", .http, status: 400)))
        XCTAssertFalse(GeminiAnswerService.thinkingRejection(GeminiError("Gemini isteği kabul etmedi (400): File search is not supported", .http, status: 400)),
                       "Başka bir 400 düşünme ayarıyla ilgili sayılmaz")
        XCTAssertFalse(GeminiAnswerService.thinkingRejection(GeminiError("API anahtarı geçersiz (thinking)", .key, status: 400)), "Geçersiz anahtar ayarla ilgili değildir")
        XCTAssertFalse(GeminiAnswerService.thinkingRejection(GeminiError("thinking sunucu hatası", .http, status: 503)))
    }

    // MARK: Modele göre gövde

    func testTheBodyFollowsTheModelFamily() throws {
        let plain = try GeminiAnswerService.requestBody(question: "soru", expectedNumber: 1)

        let argon = try object(GeminiAnswerService.body(plain, forModel: "gemini-4-argon", solve: true, deep: true))
        XCTAssertEqual(thinkingLevel(argon), "high")
        XCTAssertEqual(systemTexts(argon), [GeminiAnswerService.systemPrompt, GeminiAnswerService.solveRules])

        let lite = try object(GeminiAnswerService.body(plain, forModel: "gemini-3.5-flash-lite", deep: true))
        XCTAssertEqual(thinkingLevel(lite), "high", "Varsayılanı en düşük düzey olan modelden de yüksek düzey istenir")
        XCTAssertEqual(systemTexts(lite), [GeminiAnswerService.systemPrompt], "Kurallar yalnız istenince eklenir")

        let old = try object(GeminiAnswerService.body(plain, forModel: "gemini-2.5-flash", solve: true, deep: true))
        XCTAssertNil(thinkingLevel(old), "Gemini 2.x düşünme düzeyi ayarını tanımaz: gönderilmez")
        XCTAssertEqual(systemTexts(old).count, 2, "Çözüm kuralları ona da gider")

        let rulesOnly = try object(GeminiAnswerService.body(plain, forModel: "gemini-4-argon", solve: true))
        XCTAssertNil(thinkingLevel(rulesOnly), "Yalnız kurallar istenirse düşünme düzeyine dokunulmaz")
        XCTAssertNil(rulesOnly["generationConfig"])

        let gemma = try object(GeminiAnswerService.body(plain, forModel: "gemma-4-31b-it"))
        XCTAssertEqual(thinkingLevel(gemma), "high", "Gemma eskisi gibi her zaman yüksek düzeyle sorulur")
    }

    // MARK: Ayar

    /// Kullanıcı bildirimi 2026-11-26: iki özellik tek seçenekken ve açık gelirken kamera taramalarında Gemini'den cevap gelmedi; kapatınca geldi.
    /// Artık ayrıdırlar: kurallar açık gelir (beklemeyi uzatmaz), yüksek düşünme düzeyi kapalı gelir
    func testTheRulesAreOnAndHighThinkingIsOffByDefault() {
        let defaults = UserDefaults(suiteName: "g526.testler.cozum.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.solveRules, "Çözüm kuralları varsayılan açıktır")
        XCTAssertFalse(settings.deepThinking, "Yüksek düşünme düzeyi varsayılan kapalıdır")
        settings.solveRules = false
        settings.deepThinking = true
        let again = AppSettings(defaults: defaults)
        XCTAssertFalse(again.solveRules, "Seçim hatırlanır")
        XCTAssertTrue(again.deepThinking)
    }

    func testWithOnlyTheRulesThePageIsAskedAtTheModelsOwnThinkingLevel() async throws {
        queue([ok("Soru 1, Adana, Bir")])
        let replies = try await service(rules: true, deep: false).answerPage(capture: FakeCamera.page(1, photos: 3), expectedNumber: 1)
        XCTAssertEqual(replies.first?.option, "Adana")
        let body = try sent(0)
        XCTAssertEqual(systemTexts(body), [GeminiAnswerService.pageSystemPrompt, GeminiAnswerService.solveRules], "Kurallar gider")
        XCTAssertNil(thinkingLevel(body), "Düşünme düzeyi istenmez: cevap eskisi kadar çabuk gelir")
    }

    /// Kullanıcı bildirimi 2026-11-26: yüksek düşünme düzeyiyle her model sırayla zaman aşımına düşüyor ve cevap hiç gelmiyordu. Artık ilk zaman
    /// aşımından sonra kalan modeller kendi düşünme düzeyleriyle ve olağan süreyle sorulur
    func testAfterOneTimeoutWithHighThinkingTheOtherModelsAreAskedTheUsualWay() async throws {
        let answering = GeminiAnswerService(profiles: testProfiles(count: 2), captureLimit: 0.2, makeClient: fakeProfileClient)
        answering.deepThinkingEnabled = { true }
        answering.deepWait = 0.4
        var stalled = FakeGeminiProtocol.Reply()
        stalled.stall = true
        queue([stalled, ok("Soru 1, Adana, Bir")])
        let replies = try await answering.answerPage(capture: FakeCamera.page(1, photos: 3), expectedNumber: 1)
        XCTAssertEqual(replies.first?.option, "Adana", "Cevap ikinci modelden gelir")
        XCTAssertEqual(sentBodies().count, 2)
        XCTAssertEqual(thinkingLevel(try sent(0)), "high", "İlk model yüksek düşünme düzeyiyle soruldu")
        XCTAssertNil(thinkingLevel(try sent(1)), "İlki süresinde cevap vermedi: sıradaki model kendi düşünme düzeyiyle sorulur")
        let urls = sentURLs()
        XCTAssertNotEqual(urls.first, urls.last, "Sıradaki modele geçildi")
    }

    /// Gerçek sınama 2026-12-03: üç ücretli model her taramada sırayla beklendi (240 + 150 + 150 sn), cevap 10 dakika sonra dördüncü modelden geldi;
    /// ikinci taramada aynı bekleme yinelendi. Süresinde cevap vermeyen model sonraki taramalarda sona alınır
    func testAModelThatDidNotAnswerInTimeGoesLastOnTheNextScan() async throws {
        let answering = GeminiAnswerService(profiles: testProfiles(count: 2), captureLimit: 0.2, makeClient: fakeProfileClient)
        var stalled = FakeGeminiProtocol.Reply()
        stalled.stall = true
        queue([stalled, ok("Soru 1, Adana, Bir")])
        _ = try await answering.answerPage(capture: FakeCamera.page(1, photos: 3), expectedNumber: 1)
        let first = sentURLs()
        XCTAssertEqual(first.count, 2, "İlk taramada önce birinci model beklendi, cevap ikinciden geldi")
        XCTAssertEqual(answering.fileOrder(testProfiles(count: 2)()).map { $0.slot }, [2, 1], "Cevap vermeyen model sona alındı")
        FakeGeminiProtocol.reset()
        queue([ok("Soru 2, Bursa, İki")])
        let replies = try await answering.answerPage(capture: FakeCamera.page(2, photos: 3), expectedNumber: 2)
        XCTAssertEqual(replies.first?.option, "Bursa")
        XCTAssertEqual(sentURLs(), [first[1]], "İkinci taramada istek doğrudan az önce cevap veren modele gitti; öteki beklenmedi")
    }

    func testAModelThatReturned429AlsoGoesLastAndComesBackWhenItAnswers() async throws {
        let answering = GeminiAnswerService(profiles: testProfiles(count: 2), captureLimit: 0.2, makeClient: fakeProfileClient)
        queue([refusal(429, "Resource has been exhausted (e.g. check quota)."), ok("Soru 1, Adana, Bir")])
        _ = try await answering.answerPage(capture: FakeCamera.page(1, photos: 3), expectedNumber: 1)
        XCTAssertEqual(answering.fileOrder(testProfiles(count: 2)()).map { $0.slot }, [2, 1], "Kota / hız sınırı döndüren model sona alındı")
        // İkinci model de cevap vermezse sıra birinciye gelir; o cevap verince yeniden kendi yerine döner
        FakeGeminiProtocol.reset()
        queue([refusal(429, "Resource has been exhausted (e.g. check quota)."), ok("Soru 2, Bursa, İki")])
        let replies = try await answering.answerPage(capture: FakeCamera.page(2, photos: 3), expectedNumber: 2)
        XCTAssertEqual(replies.first?.option, "Bursa")
        XCTAssertEqual(answering.fileOrder(testProfiles(count: 2)()).map { $0.slot }, [1, 2], "Cevap veren model sona alınmış olmaktan çıkar")
    }

    /// Kullanıcı isteği 2026-12-03: ücretli model kota sınırına takılınca kulaklıktan söylensin (hangi sınır, ne zaman açılır)
    func testAPaidModelsQuotaRefusalIsReportedOnce() async throws {
        let profiles: () -> [GeminiProfileInfo] = {
            [GeminiProfileInfo(slot: 1, name: "Ücretli Gemini 4 Argon", model: "gemini-4-argon", key: "AIza-TEST", free: false),
             GeminiProfileInfo(slot: 2, name: "Gemini 3.5 Flash-Lite", model: "gemini-3.5-flash-lite", key: "AIza-TEST", free: true)]
        }
        let answering = GeminiAnswerService(profiles: profiles, captureLimit: 0.2, makeClient: fakeProfileClient)
        var told: [String] = []
        answering.onQuotaHit = { profile, error in told.append("\(profile.name) \(error.status)") }
        queue([refusal(429, "Resource has been exhausted (e.g. check quota)."), ok("Soru 1, Adana, Bir")])
        _ = try await answering.answerPage(capture: FakeCamera.page(1, photos: 3), expectedNumber: 1)
        XCTAssertEqual(told, ["Ücretli Gemini 4 Argon 429"])
        // Ücretsiz modelin 429'u söylenmez (ücretsiz katmanda olağandır); ücretli model yeniden 429 verse de süresi dolmadan yinelenmez
        FakeGeminiProtocol.reset()
        queue([refusal(429, "Resource has been exhausted (e.g. check quota)."), refusal(429, "Resource has been exhausted (e.g. check quota)."),
               ok("Soru 2, Bursa, İki"), ok("Soru 2, Bursa, İki")])
        _ = try? await answering.answerPage(capture: FakeCamera.page(2, photos: 3), expectedNumber: 2)
        XCTAssertEqual(told, ["Ücretli Gemini 4 Argon 429"], "\(told)")
    }

    func testTheQuotaSentenceSaysWhichLimitAndWhenItOpens() {
        let daily = GeminiSupport.quotaMessage(message: "Quota exceeded", details: [["violations": [["quotaId": "GenerateRequestsPerDayPerProjectPerModel"]]]])
        XCTAssertEqual(GeminiSupport.quotaKind(daily), .daily)
        let minute = GeminiSupport.quotaMessage(message: "Quota exceeded", details: [["violations": [["quotaId": "GenerateContentInputTokensPerModelPerMinute"]]]])
        XCTAssertEqual(GeminiSupport.quotaKind(minute), .minute)
        let spend = GeminiSupport.quotaMessage(message: "You have exceeded your spend-based rate limit.", details: nil)
        XCTAssertEqual(GeminiSupport.quotaKind(spend), .spend)
        XCTAssertEqual(GeminiSupport.quotaKind(GeminiSupport.quotaMessage(message: "Resource has been exhausted (e.g. check quota).", details: nil)), .unknown)
        XCTAssertEqual(Say.quotaHit(model: "Ücretli Gemini 4 Argon", kind: .spend),
                       "Ücretli Gemini 4 Argon kota sınırına takıldı. Harcama hız sınırı; en geç on dakikada açılır. Bu model beş dakika sona alındı; önce öteki modeller denenecek.")
        XCTAssertTrue(Say.quotaHit(model: "X", kind: .daily).contains("sabah 10 ile 11 arasında açılır"))
        XCTAssertTrue(Say.quotaHit(model: "X", kind: .minute).contains("bir iki dakika içinde açılır"))
        XCTAssertTrue(Say.quotaHit(model: "X", kind: .unknown).contains("Ne zaman açılacağı belli değil"))
    }

    // MARK: Model düzeni: hızlı model önde, en iyi model arkada denetçi (kullanıcı kararı 2026-12-04)

    private final class Counter {
        var uploads = 0
        var audits: [(replies: [GeminiReply], slot: Int)] = []
    }

    /// Dosya yoluyla giden (büyük PDF'li) tarama ve üç profilli servis; yükleme sahtedir. `last`: en son cevap veren profilin sırası (0: yok)
    private func fileService(last: Int, audit: Bool, counter: Counter) -> (service: GeminiAnswerService, page: CapturedQuestion) {
        let profiles = testProfiles(count: 3)
        let service = GeminiAnswerService(profiles: profiles, makeClient: fakeProfileClient)
        service.largeFiles = { true }
        service.auditEnabled = { audit }
        service.uploader = { _, _ in
            counter.uploads += 1
            return "files/sinama"
        }
        if last > 0 { service.loadLastAnswered = { GeminiAnswerService.orderTag(profiles()[last - 1]) } }
        service.onPageAudit = { _, replies, profile in counter.audits.append((replies: replies, slot: profile.slot)) }
        var page = FakeCamera.page(1, photos: 30)
        page.pdf = Data(count: GeminiAnswerService.fileUploadThreshold + 1000)
        return (service, page)
    }

    /// Cevaplar adrese (modele) göre verilir: aynı anda giden iki istekte sıra belirsizdir
    private func route(_ table: [String: FakeGeminiProtocol.Reply]) {
        FakeGeminiProtocol.lock.lock()
        FakeGeminiProtocol.route = { url in
            for (model, reply) in table where url.absoluteString.contains(model + ":") { return reply }
            return nil
        }
        FakeGeminiProtocol.lock.unlock()
    }

    private func delayed(_ reply: FakeGeminiProtocol.Reply, _ seconds: TimeInterval) -> FakeGeminiProtocol.Reply {
        var copy = reply
        copy.delay = seconds
        return copy
    }

    func testTheModelThatAnsweredLastIsTriedFirst() {
        let counter = Counter()
        let made = fileService(last: 3, audit: false, counter: counter)
        XCTAssertEqual(made.service.fileOrder(testProfiles(count: 3)()).map { $0.slot }, [3, 1, 2], "En son cevap veren model başa alınır, kalanlar kendi sırasında")
        let fresh = fileService(last: 0, audit: false, counter: counter)
        XCTAssertEqual(fresh.service.fileOrder(testProfiles(count: 3)()).map { $0.slot }, [1, 2, 3], "Hiç cevap alınmadıysa kullanıcının sırası")
    }

    func testTheScanGoesOnlyToTheLastAnsweringModelWhenTheAuditorIsOff() async throws {
        let counter = Counter()
        let made = fileService(last: 3, audit: false, counter: counter)
        route(["gemini-3.7-flash": ok("Soru 1, Adana, Bir")])
        let replies = try await made.service.answerPage(capture: made.page, expectedNumber: 1)
        XCTAssertEqual(replies.first?.option, "Adana")
        XCTAssertEqual(sentURLs().count, 1, "Tek istek: öteki modeller beklenmez")
        XCTAssertTrue(sentURLs()[0].contains("gemini-3.7-flash"))
        XCTAssertEqual(counter.uploads, 1)
        XCTAssertTrue(counter.audits.isEmpty)
    }

    func testTheFastModelIsReadAtOnceAndTheBestModelReportsLater() async throws {
        let counter = Counter()
        let made = fileService(last: 3, audit: true, counter: counter)
        route(["gemini-3.7-flash": ok("Soru 1, Adana, Bir"), "gemini-4-argon": delayed(ok("Soru 1, Bursa, Bir"), 0.4)])
        let replies = try await made.service.answerPage(capture: made.page, expectedNumber: 1)
        XCTAssertEqual(replies.first?.option, "Adana", "Hızlı modelin cevabı beklemeden döner")
        XCTAssertTrue(counter.audits.isEmpty, "Denetçi henüz cevap vermedi")
        let reported = await waitUntil(20) { !counter.audits.isEmpty }
        XCTAssertTrue(reported, "Denetçinin cevabı sonradan bildirilir")
        XCTAssertEqual(counter.audits.first?.replies.first?.option, "Bursa")
        XCTAssertEqual(counter.audits.first?.slot, 1, "Denetçi listenin en üstündeki modeldir")
        XCTAssertEqual(counter.uploads, 1, "PDF iki model için bir kez yüklenir")
        XCTAssertEqual(sentURLs().count, 2)
        XCTAssertFalse(sentURLs().contains { $0.contains("gemini-3.8-flash") }, "Aradaki model denenmez")
        XCTAssertEqual(made.service.fileOrder(testProfiles(count: 3)()).first?.slot, 1, "Denetçi makul sürede cevap verdi: sıradaki taramada öne o geçer")
    }

    func testWhenTheBestModelAnswersFirstItsAnswerIsUsedAndItBecomesTheFrontModel() async throws {
        let counter = Counter()
        let made = fileService(last: 3, audit: true, counter: counter)
        route(["gemini-3.7-flash": delayed(ok("Soru 1, Adana, Bir"), 1.5), "gemini-4-argon": ok("Soru 1, Bursa, Bir")])
        let replies = try await made.service.answerPage(capture: made.page, expectedNumber: 1)
        XCTAssertEqual(replies.first?.option, "Bursa", "En iyi model önce cevap verdiyse onun cevabı okunur")
        XCTAssertTrue(counter.audits.isEmpty, "Ayrıca düzeltme bildirilmez")
        XCTAssertEqual(made.service.fileOrder(testProfiles(count: 3)()).first?.slot, 1, "Sıradaki taramada öne en iyi model geçer")
        // Öne en iyi model geçince denetçiye gerek kalmaz: tek istek
        FakeGeminiProtocol.reset()
        route(["gemini-4-argon": ok("Soru 2, Ceyhan, İki")])
        var next = FakeCamera.page(2, photos: 30)
        next.pdf = Data(count: GeminiAnswerService.fileUploadThreshold + 2000)
        let second = try await made.service.answerPage(capture: next, expectedNumber: 2)
        XCTAssertEqual(second.first?.option, "Ceyhan")
        XCTAssertEqual(sentURLs().count, 1)
    }

    func testWhenTheFrontModelsFailTheAuditorsAnswerIsUsed() async throws {
        let counter = Counter()
        let made = fileService(last: 3, audit: true, counter: counter)
        route(["gemini-3.7-flash": refusal(500, "Internal error"), "gemini-3.8-flash": refusal(500, "Internal error"),
               "gemini-4-argon": delayed(ok("Soru 1, Bursa, Bir"), 0.5)])
        let service = GeminiAnswerService(profiles: testProfiles(count: 3), maxRounds: 1, makeClient: fakeProfileClient)
        service.largeFiles = { true }
        service.auditEnabled = { true }
        service.uploader = { _, _ in "files/sinama" }
        service.loadLastAnswered = { GeminiAnswerService.orderTag(testProfiles(count: 3)()[2]) }
        let replies = try await service.answerPage(capture: made.page, expectedNumber: 1)
        XCTAssertEqual(replies.first?.option, "Bursa", "Öndeki modeller cevap vermeyince denetçi beklenir ve cevabı kullanılır")
    }

    func testTheWaitingBudgetCoversTheUploadAndEveryModel() {
        let counter = Counter()
        let made = fileService(last: 0, audit: true, counter: counter)
        let bytes = made.page.pdf?.count ?? 0
        let expected = GeminiAnswerService.uploadLimit(bytes: bytes) + GeminiAnswerService.fileModeLimit * 3 + GeminiAnswerService.auditLimit + 60
        XCTAssertEqual(made.service.pageBudget(capture: made.page), expected, accuracy: 0.001)
        XCTAssertGreaterThan(made.service.pageBudget(capture: made.page), 600, "Eski sabit 600 sn'lik sınır bütün modellere yetmiyordu")
        XCTAssertEqual(FakeAnswering().pageBudget(capture: made.page), 0, "Bilinmiyorsa 0: çağıran kendi sabit sınırını kullanır")
    }

    func testGooglesOwnErrorTextIsKeptForTheLog() {
        let violation: [String: Any] = ["quotaId": "GenerateContentInputTokensPerModelPerMinute", "quotaMetric": "input_token_count"]
        let detail: [String: Any] = ["reason": "RATE_LIMIT_EXCEEDED", "violations": [violation]]
        let error: [String: Any] = ["code": 429, "status": "RESOURCE_EXHAUSTED", "message": "Quota exceeded\nfor the project", "details": [detail]]
        XCTAssertEqual(GeminiSupport.rawError(["error": error]),
                       "RESOURCE_EXHAUSTED | Quota exceeded for the project | neden: RATE_LIMIT_EXCEEDED | kota: GenerateContentInputTokensPerModelPerMinute input_token_count")
        XCTAssertEqual(GeminiSupport.rawError([:]), "")
    }

    /// Günlük 26.11.2026: yüksek düşünme düzeyiyle model 120 saniye veri göndermedi; ağ katmanı isteği kendi 120 saniyelik sınırıyla kesti ("-1001"),
    /// hata "internete ulaşılamadı" sayıldı, sıradaki modele geçilmedi. Ağ katmanının sınırı isteğe verilen süreden kısa olamaz
    func testTheNetworkLayerNeverGivesUpBeforeTheTimeGivenToTheRequest() {
        XCTAssertNil(GeminiClient.idleAllowance(for: nil), "Süre verilmeyen istekte olağan sınır geçerlidir")
        XCTAssertEqual(GeminiClient.idleAllowance(for: 25), 120, "Kısa istekte olağan sınır yeter")
        XCTAssertEqual(GeminiClient.idleAllowance(for: 150), 165, "Dosya yolunun 150 saniyesi de olağan sınırı aşar")
        XCTAssertEqual(GeminiClient.idleAllowance(for: 240), 255)
        XCTAssertEqual(GeminiClient.idleAllowance(for: 480), 495, "Sonraki turlarda süre iki katına çıkar")

        var request = URLRequest(url: URL(string: "https://example.test/x")!)
        let usual = CellularHTTP.Options()
        XCTAssertEqual(CellularHTTP.patience(for: request, options: usual).idle, 120, "Olağan istek: seçenekler aynen")
        XCTAssertEqual(CellularHTTP.patience(for: request, options: usual).total, 600)
        request.timeoutInterval = 255
        XCTAssertEqual(CellularHTTP.patience(for: request, options: usual).idle, 255, "Hücresel yol da isteğe verilen süre kadar bekler")
        XCTAssertEqual(CellularHTTP.patience(for: request, options: usual).total, 600)
        request.timeoutInterval = 495
        XCTAssertEqual(CellularHTTP.patience(for: request, options: usual).idle, 495)
        XCTAssertEqual(CellularHTTP.patience(for: request, options: usual).total, 615, "Toplam süre de veri bekleme süresinden kısa kalmaz")
        var quick = CellularHTTP.Options()
        quick.idleTimeout = 0.5
        XCTAssertEqual(CellularHTTP.patience(for: URLRequest(url: URL(string: "https://example.test/x")!), options: quick).idle, 0.5,
                       "Olağan istekte kısa sınır kısaltılmış kalır")
    }

    func testWithOnlyHighThinkingTheSystemPromptIsTheOldOne() async throws {
        queue([ok("Soru 1, Adana, Bir")])
        _ = try await service(rules: false, deep: true).answerPage(capture: FakeCamera.page(1, photos: 3), expectedNumber: 1)
        let body = try sent(0)
        XCTAssertEqual(systemTexts(body), [GeminiAnswerService.pageSystemPrompt])
        XCTAssertEqual(thinkingLevel(body), "high")
    }
}
