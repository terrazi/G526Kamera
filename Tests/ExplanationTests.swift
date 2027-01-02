import XCTest
@testable import G526CameraDrive

/// Geniş açıklama bölümü (kullanıcı isteği 2027-01-01): soru kamerayla çekilir ya da (Ayarlar'da açıksa) Lightning girişine takılı kablosuz yaka
/// mikrofonuyla sorulur; Gemini'nin en geniş ve kapsamlı açıklaması kulaklıktan Ayarlar'da seçilen sayıda okunur ve kayıt klasörüne yazılır.
/// Çoktan seçmeli sınav akışı bundan etkilenmez.
@MainActor
final class ExplanationTests: XCTestCase {
    private struct Rig {
        let runner: ExplanationRunner
        let camera: FakeCamera
        let shortcuts: FakeShortcuts
        let health: FakeHealth
        let settings: AppSettings
        let cameraSettings: CameraSettings
        let explaining: FakeExplaining
        let speaker: FakeSpeaker
        let route: FakeRoute
        let listener: FakeListener
        let recorder: FakeRecorder
        let store: MemoryExplanationStore
        let scheduler: ManualScheduler
    }

    private static let date = Date(timeIntervalSince1970: 1_798_812_012)   // 1 Ocak 2027 14:00:12 UTC

    /// Bekleme çağrılarının toplamı (cümleler arası bekleme sınaması)
    private final class PauseLog {
        var total: TimeInterval = 0
    }

    private func rig(busy: Bool = false, key: Bool = true, stayOnWifi: Bool = false, pauses: PauseLog = PauseLog(),
                     screen: ScreenKeeping? = nil) -> Rig {
        let defaults = UserDefaults(suiteName: "g526.testler.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        let cameraSettings = CameraSettings(defaults: defaults)
        cameraSettings.cameraShortcutName = "Kameraya_Gec"
        cameraSettings.stayOnWifi = stayOnWifi
        settings.internetShortcut = "Hücresele_Gec"
        settings.gapNarration = false
        settings.explanationWaitNotice = 0
        let camera = FakeCamera()
        let shortcuts = FakeShortcuts()
        let health = FakeHealth()
        let explaining = FakeExplaining()
        let speaker = FakeSpeaker()
        let route = FakeRoute()
        let listener = FakeListener()
        let recorder = FakeRecorder()
        let store = MemoryExplanationStore()
        let scheduler = ManualScheduler()
        let runner = ExplanationRunner(camera: camera, shortcuts: shortcuts, health: health, settings: settings, cameraSettings: cameraSettings,
                                       explaining: explaining, speaker: speaker, route: route, listener: listener, recorder: recorder,
                                       store: store, scheduler: scheduler, busyElsewhere: { busy }, screen: screen, keyReady: { key },
                                       sleep: { seconds in pauses.total += seconds }, now: { ExplanationTests.date })
        return Rig(runner: runner, camera: camera, shortcuts: shortcuts, health: health, settings: settings, cameraSettings: cameraSettings,
                   explaining: explaining, speaker: speaker, route: route, listener: listener, recorder: recorder, store: store,
                   scheduler: scheduler)
    }

    /// Koşul sağlanana kadar ana aktörü bırakır (arka plandaki iş ilerlesin)
    private func waitUntil(_ condition: () -> Bool, tries: Int = 5000) async {
        var n = 0
        while !condition() && n < tries {
            await Task.yield()
            n += 1
        }
    }

    private func shotWithPDF() -> CapturedQuestion {
        var shot = FakeCamera.shot()
        shot.pdf = Data([9, 9, 9])
        shot.pageCount = 3
        return shot
    }

    // MARK: Metin

    func testCleaningRemovesMarkdownButKeepsEveryWord() {
        let raw = "## Fotosentez\n\n**Fotosentez**, bitkilerin *ışıkla* besin üretmesidir.\n- Klorofil gerekir.\n* Su gerekir.\n\n\n\n`CO2` alınır. 3 * 4 = 12\n"
        XCTAssertEqual(ExplanationText.clean(raw),
                       "Fotosentez\n\nFotosentez, bitkilerin ışıkla besin üretmesidir.\nKlorofil gerekir.\nSu gerekir.\n\nCO2 alınır. 3 * 4 = 12")
    }

    func testLongParagraphsAreSplitAtSentenceEndsAndNothingIsLost() {
        let text = "Kısa giriş.\n\nBir iki üç. Dört beş altı. Yedi sekiz."
        let parts = ExplanationText.chunks(text, limit: 15)
        XCTAssertEqual(parts, ["Kısa giriş.", "Bir iki üç.", "Dört beş altı.", "Yedi sekiz."])
        let words = ExplanationText.chunks("a b c d e f g h", limit: 5)
        XCTAssertTrue(words.allSatisfy { $0.count <= 5 }, "\(words)")
        XCTAssertEqual(words.joined(separator: " "), "a b c d e f g h")
        let long = String(repeating: "Bu cümle uzun bir açıklamanın parçasıdır. ", count: 60)
        let pieces = ExplanationText.chunks(long)
        XCTAssertTrue(pieces.count > 1)
        XCTAssertTrue(pieces.allSatisfy { $0.count <= ExplanationText.chunkLimit })
        XCTAssertEqual(pieces.joined(separator: " "), long.trimmed)
    }

    func testSentenceByPauseReadingSplitsEverySentence() {
        XCTAssertEqual(ExplanationText.sentenceParts("Birinci cümle. İkinci cümle?\n\nÜçüncü!"), ["Birinci cümle.", "İkinci cümle?", "Üçüncü!"])
        XCTAssertEqual(ExplanationText.pauseLabel(0), "yok")
        XCTAssertEqual(ExplanationText.pauseLabel(1), "1 sn")
        XCTAssertEqual(ExplanationText.pauseLabel(1.5), "1,5 sn")
    }

    func testTheSentencePauseSettingIsSavedInHalfSeconds() {
        let defaults = UserDefaults(suiteName: "g526.testler.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.sentencePause, 0, "Varsayılan: bekleme yok (eski okuma)")
        settings.sentencePause = 12
        XCTAssertEqual(settings.sentencePause, 10)
        settings.sentencePause = 1.3
        XCTAssertEqual(settings.sentencePause, 1.5)
        XCTAssertEqual(AppSettings(defaults: defaults).sentencePause, 1.5)
    }

    func testWithASentencePauseTheExplanationIsReadSentenceBySentenceWithWaits() async {
        let pauses = PauseLog()
        let r = rig(pauses: pauses)
        r.settings.sentencePause = 2
        r.camera.results = [.success(shotWithPDF())]
        r.explaining.results = [.success(FakeExplaining.reply("Bir. İki.\n\nÜç."))]
        await r.runner.runCamera()
        XCTAssertEqual(r.speaker.spoken, [ExplanationSay.cameraStart, ExplanationSay.captured, "Bir.", "İki.", "Üç.", ExplanationSay.done])
        XCTAssertEqual(pauses.total, 4, accuracy: 0.001, "İlk iki cümleden sonra ikişer saniye; son cümleden sonra beklenmez")
    }

    func testWithoutASentencePauseParagraphsAreReadWithoutWaiting() async {
        let pauses = PauseLog()
        let r = rig(pauses: pauses)
        r.camera.results = [.success(shotWithPDF())]
        r.explaining.results = [.success(FakeExplaining.reply("Bir. İki.\n\nÜç."))]
        await r.runner.runCamera()
        XCTAssertEqual(r.speaker.spoken, [ExplanationSay.cameraStart, ExplanationSay.captured, "Bir. İki.", "Üç.", ExplanationSay.done])
        XCTAssertEqual(pauses.total, 0)
    }

    func testUnreadableAnswerIsRecognized() {
        XCTAssertTrue(ExplanationText.isUnreadable("SORU OKUNAMADI"))
        XCTAssertTrue(ExplanationText.isUnreadable(" Soru okunamadı. "))
        XCTAssertFalse(ExplanationText.isUnreadable("Soru okunamadı gibi görünse de açıklayalım: fotosentez…"))
    }

    func testTheTriggerWordIsNotPartOfTheSpokenQuestion() {
        XCTAssertEqual(ExplanationRunner.questionText("Osmanlı Devleti nasıl kuruldu açıkla"), "Osmanlı Devleti nasıl kuruldu")
        XCTAssertEqual(ExplanationRunner.questionText("Fotosentez nedir Cevapla."), "Fotosentez nedir")
        XCTAssertEqual(ExplanationRunner.questionText("Tanzimat Fermanı gönder"), "Tanzimat Fermanı")
        XCTAssertEqual(ExplanationRunner.questionText("Açıklama nedir"), "Açıklama nedir", "Yalnız son sözcük tetikleyicidir")
    }

    func testSendAndFinishPhrasesAreRecognizedAtTheEnd() {
        func check(_ text: String, _ command: ExplanationCommand?, _ question: String = "", line: UInt = #line) {
            let match = ExplanationPhrases.match(text)
            XCTAssertEqual(match?.command, command, text, line: line)
            if command != nil { XCTAssertEqual(match?.question, question, text, line: line) }
        }
        check("Osmanlı Devleti nasıl kuruldu tamam", .send, "Osmanlı Devleti nasıl kuruldu")
        check("Fotosentez nedir. Tamamlandı.", .send, "Fotosentez nedir.")
        check("Tanzimat Fermanı bu kadar", .send, "Tanzimat Fermanı")
        check("Tanzimat Fermanı bu kadar dı", .send, "Tanzimat Fermanı")
        check("Mitoz bölünme bitti", .send, "Mitoz bölünme")
        check("Enflasyon nedir cevap ver", .send, "Enflasyon nedir")
        check("Enflasyon nedir tamam açıkla", .send, "Enflasyon nedir")
        check("Tamamdır", .send, "")
        check("hepsi bitti", .finish, "")
        check("HEPSİ TAMAMLANDI", .finish, "")
        check("hepsi bu kadardı", .finish, "")
        check("hepsi bu kadar dı", .finish, "")
        check("Sorular bitti.", .finish, "")
        check("Kuvvetler ayrılığı nedir tamam hepsi bitti", .finish, "Kuvvetler ayrılığı nedir")
        check("Savaş bitti ve barış yapıldı", nil)
        check("Açıklama nedir", nil)
        check("", nil)
    }

    func testTheFileNamesTheSourceModelAndSpokenQuestion() {
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(ExplanationText.fileBaseName(for: ExplanationTests.date, timeZone: utc), "2027-01-01-140012")
        let text = ExplanationText.fileText(explanation: "Metin.", source: .voice, model: "gemini-test", dictation: "Fotosentez nedir",
                                            date: ExplanationTests.date, timeZone: utc)
        XCTAssertTrue(text.hasPrefix("Geniş açıklama: yaka mikrofonuyla sorulan soru\n"), text)
        XCTAssertTrue(text.contains("Model: gemini-test"))
        XCTAssertTrue(text.contains("Sorulan soru (telefonun anladığı metin):\nFotosentez nedir"))
        XCTAssertTrue(text.hasSuffix("AÇIKLAMA\n\nMetin.\n"))
        let camera = ExplanationText.fileText(explanation: "Metin.", source: .camera, model: "", dictation: "", date: ExplanationTests.date)
        XCTAssertFalse(camera.contains("Sorulan soru"))
        XCTAssertFalse(camera.contains("Model:"))
    }

    func testTheFileStoreWritesIntoTheExplanationsFolderWithTheQuestion() throws {
        let root = makeTempFolder("g526-aciklama")
        let store = FileExplanationStore(root: { (url: root, warning: nil) })
        var record = ExplanationRecord(date: ExplanationTests.date, source: .camera, text: "Açıklama.", model: "m")
        record.visual = Data([1, 2])
        record.visualExtension = "pdf"
        let first = store.save(record)
        let second = store.save(record)
        let dir = root.appendingPathComponent(ExplanationText.folderName)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertEqual(names.count, 4, "\(names)")
        XCTAssertNotNil(first.url)
        XCTAssertNotEqual(first.url, second.url, "Aynı saniyedeki ikinci açıklama öncekini ezmez")
        XCTAssertTrue(names.contains { $0.hasSuffix("_soru.pdf") })
        let saved = try String(contentsOf: try XCTUnwrap(first.url), encoding: .utf8)
        XCTAssertTrue(saved.contains("AÇIKLAMA\n\nAçıklama."))
        // Sınav oturumu klasörleri tarih adlıdır: açıklama klasörü onların arasına karışmaz
        XCTAssertNil(AnswerLibrary.parseFolderName(ExplanationText.folderName))
    }

    // MARK: Gemini isteği

    private func json(_ object: [String: Any]) -> Data {
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private func ok(_ text: String) -> FakeGeminiProtocol.Reply {
        let candidate: [String: Any] = ["finishReason": "STOP", "content": ["parts": [["text": text]]]]
        return FakeGeminiProtocol.Reply(status: 200, body: json(["candidates": [candidate]]), error: nil)
    }

    private func queue(_ replies: [FakeGeminiProtocol.Reply]) {
        FakeGeminiProtocol.lock.lock()
        FakeGeminiProtocol.replies = replies
        FakeGeminiProtocol.lock.unlock()
    }

    private func sentBody(_ index: Int) throws -> [String: Any] {
        FakeGeminiProtocol.lock.lock()
        let bodies = FakeGeminiProtocol.bodies
        FakeGeminiProtocol.lock.unlock()
        XCTAssertTrue(bodies.count > index, "Giden istek yok")
        guard bodies.count > index else { return [:] }
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: bodies[index]) as? [String: Any])
    }

    private func systemTexts(_ body: [String: Any]) -> [String] {
        let parts = ((body["systemInstruction"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
        return parts.compactMap { $0["text"] as? String }
    }

    private func userParts(_ body: [String: Any]) -> [[String: Any]] {
        let contents = (body["contents"] as? [[String: Any]]) ?? []
        return (contents.first?["parts"] as? [[String: Any]]) ?? []
    }

    func testTheCameraRequestAsksForTheWidestExplanationWithoutTheSolvingRules() async throws {
        FakeGeminiProtocol.reset()
        let service = GeminiAnswerService(profiles: testProfiles(count: 1), makeClient: fakeProfileClient)
        service.solveRulesEnabled = { true }
        queue([ok("Birinci paragraf.\n\n**İkinci** paragraf.")])
        var shot = CapturedQuestion(photo: Data([1, 2, 3]))
        shot.pdf = Data([4, 5])
        shot.pageCount = 2
        let reply = try await service.explain(capture: shot)
        XCTAssertEqual(reply.text, "Birinci paragraf.\n\nİkinci paragraf.", "Cevap tek satıra çözülmez: metnin tamamı açıklamadır")
        let body = try sentBody(0)
        let system = systemTexts(body)
        XCTAssertEqual(system.count, 1, "Çözüm kuralları (tek satırlık cevap biçimi için) açıklama isteğine eklenmez")
        XCTAssertTrue(system[0].contains("EN GENİŞ VE EN KAPSAMLI"))
        XCTAssertTrue(system[0].contains("SESLİ OKUNACAK"))
        XCTAssertFalse(system[0].contains("Soru [numara], [şık sözcüğü]"), "Sınavın cevap biçimi istenmez")
        let parts = userParts(body)
        let mime = (parts.first?["inlineData"] as? [String: Any])?["mimeType"] as? String
        XCTAssertEqual(mime, "application/pdf")
        XCTAssertTrue((parts.last?["text"] as? String ?? "").contains("en geniş ve kapsamlı biçimde açıkla"))
    }

    func testTheVoiceRequestSendsTheRecordingAndTheDictation() async throws {
        FakeGeminiProtocol.reset()
        let service = GeminiAnswerService(profiles: testProfiles(count: 1), makeClient: fakeProfileClient)
        queue([ok("Açıklama.")])
        let reply = try await service.explain(audio: Data([7, 7]), dictation: "Fotosentez nedir")
        XCTAssertEqual(reply.text, "Açıklama.")
        let body = try sentBody(0)
        XCTAssertTrue(systemTexts(body)[0].contains("SES KAYDI"))
        let parts = userParts(body)
        XCTAssertTrue((parts.first?["text"] as? String ?? "").contains("Fotosentez nedir"))
        let mime = (parts.last?["inlineData"] as? [String: Any])?["mimeType"] as? String
        XCTAssertEqual(mime, "audio/wav")
    }

    func testWithoutAKeyNothingIsSent() async {
        FakeGeminiProtocol.reset()
        let service = GeminiAnswerService(profiles: testProfiles("", count: 1), makeClient: fakeProfileClient)
        do {
            _ = try await service.explain(audio: nil, dictation: "Soru")
            XCTFail("Anahtarsız istek gitmemeli")
        } catch {}
        FakeGeminiProtocol.lock.lock()
        let count = FakeGeminiProtocol.bodies.count
        FakeGeminiProtocol.lock.unlock()
        XCTAssertEqual(count, 0)
    }

    // MARK: Kamerayla

    func testCameraQuestionIsExplainedReadTheChosenNumberOfTimesAndSaved() async throws {
        let r = rig()
        r.settings.explanationRepeats = 2
        r.camera.results = [.success(shotWithPDF())]
        r.explaining.results = [.success(FakeExplaining.reply("## Fotosentez\n\nFotosentez ışıkla besin üretmektir.\n\nKlorofil gerekir.", model: "gemini-x"))]
        await r.runner.runCamera()
        XCTAssertEqual(r.shortcuts.runs, ["Kameraya_Gec", "Hücresele_Gec"], "Sınavdaki gibi kameraya geçilir, çekimden sonra internete dönülür")
        XCTAssertEqual(r.camera.subjects, [.question])
        XCTAssertEqual(r.explaining.captureCalls.count, 1)
        XCTAssertEqual(r.speaker.spoken, [ExplanationSay.cameraStart, ExplanationSay.captured,
                                          "Fotosentez", "Fotosentez ışıkla besin üretmektir.", "Klorofil gerekir.",
                                          ExplanationSay.again,
                                          "Fotosentez", "Fotosentez ışıkla besin üretmektir.", "Klorofil gerekir.",
                                          ExplanationSay.done])
        XCTAssertTrue(r.speaker.calls.allSatisfy { $0.saveAs == nil }, "Açıklama telefonun sesiyle, dosyaya kaydedilmeden okunur")
        let record = try XCTUnwrap(r.store.records.first)
        XCTAssertEqual(record.source, .camera)
        XCTAssertEqual(record.text, "Fotosentez\n\nFotosentez ışıkla besin üretmektir.\n\nKlorofil gerekir.")
        XCTAssertEqual(record.model, "gemini-x")
        XCTAssertEqual(record.visual, Data([9, 9, 9]))
        XCTAssertEqual(record.visualExtension, "pdf")
        XCTAssertEqual(record.date, ExplanationTests.date)
        XCTAssertEqual(r.runner.lastText, record.text)
        XCTAssertEqual(r.runner.lastFile, "Aciklamalar/" + ExplanationText.fileBaseName(for: ExplanationTests.date) + ".txt")
        XCTAssertTrue(r.runner.lines.contains("✓ Açıklama 2 kez okundu."), "\(r.runner.lines)")
        XCTAssertFalse(r.runner.running)
        XCTAssertEqual(r.runner.stage, .idle)
        XCTAssertEqual(r.route.externalModes, [], "Kamerayla sormada Lightning mikrofona dokunulmaz")
    }

    func testTheLastExplanationCanBeReadAgainOnce() async {
        let r = rig()
        r.settings.explanationRepeats = 3
        r.camera.results = [.success(shotWithPDF())]
        r.explaining.results = [.success(FakeExplaining.reply("Tek paragraf."))]
        await r.runner.runCamera()
        let before = r.speaker.spoken.count
        await r.runner.replay()
        XCTAssertEqual(Array(r.speaker.spoken.dropFirst(before)), ["Tek paragraf.", ExplanationSay.done])
        XCTAssertEqual(r.explaining.captureCalls.count, 1, "Yeniden okuma Gemini'ye gitmez")
    }

    func testWithConnectionsAlwaysOnNoShortcutRuns() async {
        let r = rig(stayOnWifi: true)
        r.camera.results = [.success(shotWithPDF())]
        r.explaining.results = [.success(FakeExplaining.reply("Açıklama."))]
        await r.runner.runCamera()
        XCTAssertEqual(r.shortcuts.runs, [])
        XCTAssertEqual(r.explaining.captureCalls.count, 1)
    }

    func testAFailedShotIsNotSentAndTheInternetComesBack() async {
        let r = rig()
        r.camera.results = [.failure(.notConnected)]
        await r.runner.runCamera()
        XCTAssertEqual(r.shortcuts.runs, ["Kameraya_Gec", "Hücresele_Gec"], "Çekim olmasa da telefon kameranın ağında bırakılmaz")
        XCTAssertEqual(r.explaining.captureCalls.count, 0)
        XCTAssertTrue(r.speaker.spoken.contains(ExplanationSay.captureFailed))
        XCTAssertTrue(r.runner.lines.contains { $0.hasPrefix("✗ Çekim olmadı") }, "\(r.runner.lines)")
        XCTAssertTrue(r.store.records.isEmpty)
    }

    func testAnUnreadableQuestionIsNotSavedOrRead() async {
        let r = rig()
        r.camera.results = [.success(shotWithPDF())]
        r.explaining.results = [.success(FakeExplaining.reply("SORU OKUNAMADI"))]
        await r.runner.runCamera()
        XCTAssertTrue(r.store.records.isEmpty)
        XCTAssertEqual(r.speaker.spoken.last, ExplanationSay.unreadable)
        XCTAssertEqual(r.runner.lastText, "")
    }

    func testAGeminiErrorIsToldAndNothingIsSaved() async {
        let r = rig()
        r.camera.results = [.success(shotWithPDF())]
        r.explaining.results = [.failure(GeminiError("Kota doldu.", .quota))]
        await r.runner.runCamera()
        XCTAssertTrue(r.runner.lines.contains("✗ Açıklama alınamadı: Kota doldu."), "\(r.runner.lines)")
        XCTAssertEqual(r.speaker.spoken.last, ExplanationSay.failed)
        XCTAssertTrue(r.store.records.isEmpty)
    }

    func testNothingStartsDuringAnExamOrWithoutAKey() async {
        let busy = rig(busy: true)
        await busy.runner.runCamera()
        XCTAssertEqual(busy.camera.captures, 0)
        XCTAssertEqual(busy.shortcuts.runs, [])
        XCTAssertFalse(busy.runner.lines.isEmpty)

        let noKey = rig(key: false)
        await noKey.runner.runCamera()
        XCTAssertEqual(noKey.camera.captures, 0)
        XCTAssertTrue(noKey.runner.lines.contains("✗ " + Say.noKeyShort), "\(noKey.runner.lines)")
    }

    func testWithoutHeadphonesTheExplanationStaysOnScreenAndInTheFile() async {
        let r = rig()
        r.camera.results = [.success(shotWithPDF())]
        r.explaining.results = [.success(FakeExplaining.reply("Birinci.\n\nİkinci."))]
        // İlk iki duyuru okunur; açıklamanın ilk paragrafında kulaklık yoktur
        r.speaker.script = [nil, nil, SpeakError.routeUnsafe]
        await r.runner.runCamera()
        XCTAssertEqual(r.store.records.count, 1, "Açıklama okunmadan önce kaydedilir")
        XCTAssertEqual(r.runner.lastText, "Birinci.\n\nİkinci.")
        XCTAssertFalse(r.speaker.spoken.contains("İkinci."), "Kulaklık yoksa okumaya devam edilmez")
        XCTAssertTrue(r.runner.lines.contains { $0.hasPrefix("✗ Bluetooth kulaklık bağlı değil") }, "\(r.runner.lines)")
    }

    func testStopSilencesTheReadingAtOnce() async {
        let r = rig()
        r.settings.explanationRepeats = 2
        r.camera.results = [.success(shotWithPDF())]
        r.explaining.results = [.success(FakeExplaining.reply("Birinci.\n\nİkinci."))]
        r.speaker.holdWhen = { $0 == "Birinci." }
        let task = Task { await r.runner.runCamera() }
        await waitUntil { r.speaker.spoken.contains("Birinci.") }
        XCTAssertEqual(r.runner.stage, .reading)
        r.runner.stop()
        await task.value
        XCTAssertGreaterThanOrEqual(r.speaker.stopCalls, 1)
        XCTAssertFalse(r.speaker.spoken.contains("İkinci."))
        XCTAssertFalse(r.speaker.spoken.contains(ExplanationSay.done))
        XCTAssertFalse(r.runner.running)
    }

    func testStopWhileGeminiIsWritingCancelsTheRequest() async {
        let r = rig()
        r.camera.results = [.success(shotWithPDF())]
        r.explaining.hold = true
        r.explaining.results = [.success(FakeExplaining.reply("Açıklama."))]
        let task = Task { await r.runner.runCamera() }
        await waitUntil { r.runner.stage == .waiting && !r.explaining.captureCalls.isEmpty }
        await r.runner.stopAndWait()
        await task.value
        XCTAssertTrue(r.store.records.isEmpty)
        XCTAssertFalse(r.speaker.spoken.contains("Açıklama."))
        XCTAssertFalse(r.runner.running)
    }

    // MARK: Yaka mikrofonuyla (sürekli oturum)

    /// Sesli oturumda söz söylenir ve komuttan sonra susulur (komut 1,5 sn susunca geçerli olur)
    private func speakAndPause(_ r: Rig, _ text: String) {
        r.listener.say(text)
        r.scheduler.advance(by: ExplanationRunner.commandSettleSeconds + 0.1)
    }

    /// n. dinlemenin başlamasını bekler
    private func waitForListening(_ r: Rig, start: Int) async {
        await waitUntil { r.runner.stage == .listening && r.listener.isRunning && r.listener.startCalls == start }
    }

    func testVoiceAskingIsOffByDefault() async {
        let r = rig()
        XCTAssertFalse(r.settings.explainByVoice)
        await r.runner.runVoice()
        XCTAssertEqual(r.route.externalModes, [])
        XCTAssertEqual(r.listener.startCalls, 0)
        XCTAssertTrue(r.runner.lines.first?.hasPrefix("Sesle sorma kapalı") ?? false, "\(r.runner.lines)")
    }

    func testEachQuestionIsExplainedThenANewOneIsAwaitedUntilHepsiBitti() async throws {
        let r = rig()
        r.settings.explainByVoice = true
        r.explaining.results = [.success(FakeExplaining.reply("Osmanlı Devleti 1299'da kuruldu.", model: "gemini-x")),
                                .success(FakeExplaining.reply("Fotosentez ışıkla besin üretimidir."))]
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        speakAndPause(r, "Osmanlı Devleti nasıl kuruldu tamam")
        await waitForListening(r, start: 2)
        XCTAssertEqual(r.runner.liveText, "", "Her soru temiz başlar")
        speakAndPause(r, "Fotosentez nedir bu kadar")
        await waitForListening(r, start: 3)
        speakAndPause(r, "hepsi bitti")
        await task.value

        XCTAssertEqual(r.explaining.voiceCalls.map { $0.dictation }, ["Osmanlı Devleti nasıl kuruldu", "Fotosentez nedir"])
        XCTAssertEqual(r.explaining.voiceCalls.first?.audio, Data([1, 2, 3, 4]))
        let countdown = [ExplanationSay.nextQuestion] + ExplanationSay.countdown
        XCTAssertEqual(r.speaker.spoken,
                       [ExplanationSay.voiceStart, ExplanationSay.voiceTaken, "Osmanlı Devleti 1299'da kuruldu.", ExplanationSay.done] + countdown
                       + [ExplanationSay.voiceTaken, "Fotosentez ışıkla besin üretimidir.", ExplanationSay.done] + countdown
                       + [ExplanationSay.sessionEnd])
        XCTAssertEqual(r.route.externalModes, [true, false], "Lightning mikrofon oturum boyunca kullanılır; sonra sınavdaki düzene dönülür")
        XCTAssertEqual(r.listener.startedHints, [.explanation, .explanation, .explanation])
        XCTAssertEqual(r.recorder.resetCalls, 3, "Her soru için kayıt baştan başlar")
        XCTAssertFalse(r.listener.isRunning)
        XCTAssertEqual(r.shortcuts.runs, [], "Sesle sormada kameraya geçilmez")
        XCTAssertEqual(r.store.records.count, 2)
        XCTAssertEqual(r.store.records.first?.source, .voice)
        XCTAssertEqual(r.store.records.first?.dictation, "Osmanlı Devleti nasıl kuruldu")
        XCTAssertNil(r.store.records.first?.visual)
        XCTAssertTrue(r.runner.lines.contains("✓ Oturum bitti: 2 soru açıklandı."), "\(r.runner.lines)")
        XCTAssertFalse(r.runner.running)
    }

    func testTheCommandOnlyCountsWhenTheSpeakerPausesAfterIt() async {
        let r = rig()
        r.settings.explainByVoice = true
        r.explaining.results = [.success(FakeExplaining.reply("Açıklama."))]
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        r.listener.say("Birinci Dünya Savaşı bitti")
        r.scheduler.advance(by: 0.5)
        r.listener.say("Birinci Dünya Savaşı bitti ve hangi antlaşmalar imzalandı")
        r.scheduler.advance(by: 5)
        XCTAssertTrue(r.explaining.voiceCalls.isEmpty, "Soru sürerken ortadaki “bitti” göndermez")
        XCTAssertEqual(r.runner.stage, .listening)
        speakAndPause(r, "Birinci Dünya Savaşı bitti ve hangi antlaşmalar imzalandı tamam")
        await waitForListening(r, start: 2)
        XCTAssertEqual(r.explaining.voiceCalls.first?.dictation, "Birinci Dünya Savaşı bitti ve hangi antlaşmalar imzalandı")
        r.runner.stop()
        await task.value
    }

    func testAQuestionBeforeHepsiBittiIsExplainedAndTheSessionEnds() async {
        let r = rig()
        r.settings.explainByVoice = true
        r.explaining.results = [.success(FakeExplaining.reply("Evreler: ışığa bağımlı ve bağımsız."))]
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        speakAndPause(r, "Fotosentezin evreleri nelerdir hepsi bitti")
        await task.value
        XCTAssertEqual(r.explaining.voiceCalls.first?.dictation, "Fotosentezin evreleri nelerdir")
        XCTAssertEqual(r.speaker.spoken.last, ExplanationSay.sessionEnd)
        XCTAssertFalse(r.speaker.spoken.contains(ExplanationSay.nextQuestion), "Bitirme sözünden sonra yeni soru beklenmez")
        XCTAssertEqual(r.listener.startCalls, 1)
    }

    func testACommandWithoutAQuestionAsksForTheQuestionAgain() async {
        let r = rig()
        r.settings.explainByVoice = true
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        speakAndPause(r, "Tamam")
        await waitForListening(r, start: 2)
        XCTAssertTrue(r.explaining.voiceCalls.isEmpty)
        XCTAssertEqual(r.speaker.spoken.last, ExplanationSay.noQuestion)
        r.runner.stop()
        await task.value
    }

    func testTheFinishButtonSendsWhatWasRead() async throws {
        let r = rig()
        r.settings.explainByVoice = true
        r.explaining.results = [.success(FakeExplaining.reply("Açıklama."))]
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        r.listener.say("Fotosentez nedir")
        XCTAssertEqual(r.runner.liveText, "Fotosentez nedir")
        r.runner.finishVoice()
        await waitForListening(r, start: 2)
        XCTAssertEqual(r.explaining.voiceCalls.first?.dictation, "Fotosentez nedir")
        r.runner.stop()
        await task.value
    }

    func testTheScheduledSessionStartsWithoutTheVoiceButtonSetting() async {
        let r = rig()
        XCTAssertFalse(r.settings.explainByVoice)
        let task = Task { await r.runner.runVoice(auto: true) }
        await waitForListening(r, start: 1)
        XCTAssertEqual(r.speaker.spoken.first, ExplanationSay.scheduledStart)
        XCTAssertEqual(r.route.externalModes, [true])
        r.runner.stop()
        await task.value
        XCTAssertEqual(r.route.externalModes, [true, false])
    }

    func testTheScreenStaysOnDuringTheSession() async {
        let screen = FakeScreen()
        let r = rig(screen: screen)
        r.settings.explainByVoice = true
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        XCTAssertEqual(screen.states, [true])
        r.runner.stop()
        await task.value
        XCTAssertEqual(screen.states, [true, false])
    }

    func testWithoutTheLightningMicNothingIsRecorded() async {
        let r = rig()
        r.settings.explainByVoice = true
        r.route.externalMic = false
        await r.runner.runVoice()
        XCTAssertEqual(r.listener.startCalls, 0)
        XCTAssertEqual(r.route.externalModes, [true, false], "Denenen kip geri alınır")
        XCTAssertTrue(r.runner.lines.contains { $0.hasPrefix("✗ Lightning girişine takılı mikrofon bulunamadı") }, "\(r.runner.lines)")
        XCTAssertTrue(r.explaining.voiceCalls.isEmpty)
    }

    func testWhenTheSoundGoesToTheMicReceiverNothingIsRecorded() async {
        let r = rig()
        r.settings.explainByVoice = true
        r.route.current = RouteSnapshot(outputs: [.usbAudio], inputs: [.usbAudio])
        await r.runner.runVoice()
        XCTAssertEqual(r.listener.startCalls, 0)
        XCTAssertTrue(r.runner.lines.contains { $0.hasPrefix("✗ Ses çıkışı Bluetooth kulaklık değil") }, "\(r.runner.lines)")
        XCTAssertEqual(r.route.externalModes, [true, false])
    }

    func testSilenceRenewsTheConnectionsAfterTenTenThenEveryFiveMinutes() async {
        let r = rig()
        r.settings.explainByVoice = true
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        r.scheduler.advance(by: ExplanationRunner.quietFirstSeconds - 1)
        XCTAssertEqual(r.listener.startCalls, 1, "10 dakika dolmadan yenilenmez")
        r.scheduler.advance(by: 2)
        await waitForListening(r, start: 2)
        XCTAssertEqual(r.route.externalModes, [true, false, true], "Ses oturumu baştan kurulur")
        XCTAssertEqual(r.speaker.spoken.last, ExplanationSay.reconnected)
        XCTAssertTrue(r.runner.lines.contains { $0.hasPrefix("10 dakikadır ses gelmedi") }, "\(r.runner.lines)")

        r.scheduler.advance(by: ExplanationRunner.quietFirstSeconds - 1)
        XCTAssertEqual(r.listener.startCalls, 2, "İkinci yenileme de 10 dakika sonra")
        r.scheduler.advance(by: 2)
        await waitForListening(r, start: 3)

        r.scheduler.advance(by: ExplanationRunner.quietLaterSeconds - 1)
        XCTAssertEqual(r.listener.startCalls, 3)
        r.scheduler.advance(by: 2)
        await waitForListening(r, start: 4)
        r.scheduler.advance(by: ExplanationRunner.quietLaterSeconds + 1)
        await waitForListening(r, start: 5)
        XCTAssertEqual(r.speaker.spoken.filter { $0 == ExplanationSay.reconnected }.count, 4)
        XCTAssertTrue(r.explaining.voiceCalls.isEmpty)
        XCTAssertTrue(r.runner.running, "Sessizlik oturumu bitirmez")

        // Söz gelince sayaç sıfırlanır: sonraki sessizlikte yine 10 dakika beklenir
        r.explaining.results = [.success(FakeExplaining.reply("Açıklama."))]
        speakAndPause(r, "Enflasyon nedir tamam")
        await waitForListening(r, start: 6)
        r.scheduler.advance(by: ExplanationRunner.quietLaterSeconds + 1)
        XCTAssertEqual(r.listener.startCalls, 6, "Sorudan sonra yine 10 dakika")
        r.runner.stop()
        await task.value
        XCTAssertEqual(r.route.externalModes.last, false)
    }

    func testReconnectionWaitsUntilTheMicComesBack() async {
        let r = rig()
        r.settings.explainByVoice = true
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        r.route.externalMic = false
        r.scheduler.advance(by: ExplanationRunner.quietFirstSeconds + 1)
        await waitUntil { r.runner.lines.contains { $0.hasPrefix("✗ Ses bağlantısı yok") } }
        XCTAssertEqual(r.runner.stage, .reconnecting)
        XCTAssertEqual(r.listener.startCalls, 1)
        r.route.externalMic = true
        await waitForListening(r, start: 2)
        XCTAssertEqual(r.speaker.spoken.last, ExplanationSay.reconnected)
        r.runner.stop()
        await task.value
    }

    func testAtTheTimeLimitWhatWasReadIsSent() async {
        let r = rig()
        r.settings.explainByVoice = true
        r.explaining.results = [.success(FakeExplaining.reply("Açıklama."))]
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        r.listener.say("Çok uzun bir soru metni")
        r.scheduler.advance(by: ExplanationRunner.voiceMaxSeconds + 1)
        await waitForListening(r, start: 2)
        XCTAssertEqual(r.explaining.voiceCalls.first?.dictation, "Çok uzun bir soru metni")
        XCTAssertTrue(r.runner.lines.contains { $0.hasPrefix("Süre doldu") }, "\(r.runner.lines)")
        r.runner.stop()
        await task.value
    }

    func testAtTheTimeLimitASingleNoiseWordIsNotSent() async {
        let r = rig()
        r.settings.explainByVoice = true
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        r.listener.say("ııı")
        r.scheduler.advance(by: ExplanationRunner.voiceMaxSeconds + 1)
        await waitForListening(r, start: 2)
        XCTAssertTrue(r.explaining.voiceCalls.isEmpty)
        XCTAssertTrue(r.runner.lines.contains("Yalnız gürültü duyuldu; gönderilmedi."), "\(r.runner.lines)")
        r.runner.stop()
        await task.value
    }

    func testTheWaitNoticeIsSaidAtTheChosenInterval() async {
        let r = rig()
        r.settings.explainByVoice = true
        r.settings.explanationWaitNotice = 10
        r.explaining.hold = true
        r.explaining.results = [.success(FakeExplaining.reply("Açıklama."))]
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        speakAndPause(r, "Enflasyon nedir tamam")
        await waitUntil { r.runner.stage == .waiting && r.explaining.voiceCalls.count == 1 }
        r.scheduler.advance(by: 9)
        XCTAssertFalse(r.speaker.spoken.contains(ExplanationSay.preparing))
        r.scheduler.advance(by: 2)
        await waitUntil { r.speaker.spoken.filter { $0 == ExplanationSay.preparing }.count == 1 }
        r.scheduler.advance(by: 10)
        await waitUntil { r.speaker.spoken.filter { $0 == ExplanationSay.preparing }.count == 2 }
        XCTAssertEqual(r.speaker.spoken.filter { $0 == ExplanationSay.preparing }.count, 2)
        r.explaining.release()
        await waitForListening(r, start: 2)
        r.runner.stop()
        await task.value
    }

    func testWithTheWaitNoticeOffNothingIsSaidWhileWaiting() async {
        let r = rig()
        r.settings.explainByVoice = true
        r.explaining.hold = true
        r.explaining.results = [.success(FakeExplaining.reply("Açıklama."))]
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        speakAndPause(r, "Enflasyon nedir tamam")
        await waitUntil { r.runner.stage == .waiting && r.explaining.voiceCalls.count == 1 }
        r.scheduler.advance(by: 120)
        XCTAssertFalse(r.speaker.spoken.contains(ExplanationSay.preparing))
        r.runner.stop()
        await task.value
    }

    func testStopWhileListeningSendsNothing() async {
        let r = rig()
        r.settings.explainByVoice = true
        let task = Task { await r.runner.runVoice() }
        await waitForListening(r, start: 1)
        r.listener.say("Yarım kalan soru")
        r.runner.stop()
        await task.value
        XCTAssertTrue(r.explaining.voiceCalls.isEmpty)
        XCTAssertFalse(r.listener.isRunning)
        XCTAssertEqual(r.route.externalModes, [true, false])
        XCTAssertFalse(r.runner.running)
        XCTAssertFalse(r.speaker.spoken.contains(ExplanationSay.sessionEnd))
    }

    func testTheScheduleSettingsArePersisted() {
        let defaults = UserDefaults(suiteName: "g526.testler.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.scheduledSection, .exam, "Önceki sürümlerdeki gibi saat gelince sınav başlar")
        XCTAssertEqual(settings.explanationWaitNotice, 10)
        settings.scheduledSection = .explanation
        settings.explanationWaitNotice = 99
        XCTAssertEqual(settings.explanationWaitNotice, 60)
        settings.explanationWaitNotice = 7
        XCTAssertEqual(settings.explanationWaitNotice, 5)
        settings.explanationWaitNotice = 0
        let again = AppSettings(defaults: defaults)
        XCTAssertEqual(again.scheduledSection, .explanation)
        XCTAssertEqual(again.explanationWaitNotice, 0)
        XCTAssertEqual(ScheduledSection.explanation.title, "Yaka mikrofonuyla açıklama")
    }

    func testTheSettingsArePersistedAndClamped() {
        let defaults = UserDefaults(suiteName: "g526.testler.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.explanationRepeats, 1)
        XCTAssertFalse(settings.explainByVoice)
        settings.explanationRepeats = 9
        XCTAssertEqual(settings.explanationRepeats, 5)
        settings.explanationRepeats = 3
        settings.explainByVoice = true
        let again = AppSettings(defaults: defaults)
        XCTAssertEqual(again.explanationRepeats, 3)
        XCTAssertTrue(again.explainByVoice)
    }
}
