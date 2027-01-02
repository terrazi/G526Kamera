import Foundation

/// Açıklamanın kayıt klasörüne yazılması (bkz. `FileExplanationStore`)
struct ExplanationRecord {
    var date: Date
    var source: ExplanationSource
    var text: String
    var model: String
    /// Sesle sorulduysa telefonun anladığı soru metni
    var dictation: String = ""
    /// Kamerayla çekildiyse sorunun görüntüsü (PDF ya da fotoğraf) ve uzantısı ("pdf" / "jpg")
    var visual: Data?
    var visualExtension = "pdf"
    /// Sesle sorulduysa sorunun ses kaydı (WAV)
    var audio: Data?
}

@MainActor
protocol ExplanationStoring: AnyObject {
    /// Açıklamayı yazar; metin dosyasının yeri (yazılamadıysa nil) ve kayıt klasörüyle ilgili uyarı (klasör seçilmediyse)
    func save(_ record: ExplanationRecord) -> (url: URL?, warning: String?)
}

/// Kayıt klasörünün (Ayarlar > Kayıt klasörü; seçilmediyse uygulamanın kendi klasörü) `Aciklamalar` alt klasörüne yazar:
/// `2027-01-01-154012.txt` (açıklama), kamerayla sorulduysa `2027-01-01-154012_soru.pdf` (ya da `.jpg`), sesle sorulduysa `…_soru.wav`.
/// Sınav oturumu klasörleri tarih adlıdır; bu klasöre sınav temizliği ve cevap tekrarı dokunmaz.
@MainActor
final class FileExplanationStore: ExplanationStoring {
    private let root: () -> AnswerLibrary.Resolution
    private let fileManager: FileManager

    init(root: @escaping () -> AnswerLibrary.Resolution, fileManager: FileManager = .default) {
        self.root = root
        self.fileManager = fileManager
    }

    func save(_ record: ExplanationRecord) -> (url: URL?, warning: String?) {
        let resolved = root()
        let dir = resolved.url.appendingPathComponent(ExplanationText.folderName, isDirectory: true)
        do {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            var base = ExplanationText.fileBaseName(for: record.date)
            var part = 2
            while fileManager.fileExists(atPath: dir.appendingPathComponent(base + ".txt").path) {
                base = ExplanationText.fileBaseName(for: record.date) + "_\(part)"
                part += 1
            }
            let url = dir.appendingPathComponent(base + ".txt")
            let text = ExplanationText.fileText(explanation: record.text, source: record.source, model: record.model,
                                                dictation: record.dictation, date: record.date)
            try Data(text.utf8).write(to: url, options: .atomic)
            if let visual = record.visual {
                try? visual.write(to: dir.appendingPathComponent(base + "_soru." + record.visualExtension), options: .atomic)
            }
            if let audio = record.audio {
                try? audio.write(to: dir.appendingPathComponent(base + "_soru.wav"), options: .atomic)
            }
            tlog("[açıklama] kaydedildi: \(ExplanationText.folderName)/\(url.lastPathComponent)")
            return (url, resolved.warning)
        } catch {
            tlog("[açıklama] kaydedilemedi: \(error.localizedDescription)")
            return (nil, resolved.warning)
        }
    }
}

/// Geniş açıklama bölümü (kullanıcı isteği 2027-01-01). Sınav dururken ana ekrandaki düğmelerle çalışır; çoktan seçmeli sınav akışına dokunmaz.
///
/// Kamerayla: sınavdaki gibi kameraya geçilir ("Bağlantılar hep açık"ta kestirme çalışmaz), soru sesle konumlandırılarak çekilir, internete
/// dönülür ve çekim Gemini'ye "en geniş ve kapsamlı biçimde açıkla" isteğiyle gider.
/// Sesle (Ayarlar > Geniş açıklama > "Soruyu yaka mikrofonuyla da sorabileyim" açıkken ya da zamanlamada "Yaka mikrofonuyla açıklama" seçiliyken):
/// ses oturumu Bluetooth'un yalnız çıkış profiline (A2DP) alınır ve giriş Lightning girişine takılı kablosuz mikrofona sabitlenir (kulaklığın
/// görüşme profili Lightning mikrofonla birlikte kullanılamıyordu: ses iPhone'a düşüyordu). Sürekli oturumdur (kullanıcı isteği 2027-01-02):
/// soru okunur, sonunda "tamam", "bu kadar", "bitti", "açıkla" gibi bir söz söylenir (ya da "Bitti, açıkla"ya basılır) ve ses kaydıyla dikte
/// metni gider; beklerken Ayarlar'daki aralıkla "Cevap bekleniyor" denir; açıklama okunur; "Yeni soru bekleniyor. Dört, üç, iki, bir" denip yeni
/// soru dinlenir. "Hepsi bitti", "hepsi bu kadardı" gibi bir söz ya da "Durdur" oturumu bitirir. 10 dakika hiç ses gelmezse bağlantılar yenilenir
/// ("Yeniden bağlanıldı…"); yine 10 dakika ses gelmezse bir daha, sonra 5 dakikada bir. İş bitince ses oturumu sınavdaki düzene döner.
/// Açıklama kulaklıktan Ayarlar'da seçilen sayıda okunur (paragraf paragraf; "Durdur" hemen susturur) ve kayıt klasörüne yazılır.
@MainActor
final class ExplanationRunner: ObservableObject {
    enum Stage: Equatable {
        case idle
        /// Kameraya geçiliyor, bağlanılıyor, soru çekiliyor
        case capturing
        /// Çekimden sonra internete dönülüyor
        case returning
        /// Yaka mikrofonu dinleniyor (soru okunuyor)
        case listening
        /// Gemini açıklamayı yazıyor
        case waiting
        /// Açıklama kulaklıktan okunuyor
        case reading
        /// "Yeni soru bekleniyor. Dört, üç, iki, bir"
        case countdown
        /// Uzun sessizlikten ya da dinleme kopmasından sonra bağlantılar yenileniyor
        case reconnecting
    }

    /// Sesle sorulan bir soruyu bitiren olay
    enum VoiceEnd: Equatable {
        /// Gönderme sözü ("tamam", "açıkla"…)
        case trigger
        /// "Bitti, açıkla" düğmesi
        case button
        /// Oturumu bitirme sözü ("hepsi bitti"…)
        case finish
        /// Konuşma başladıktan sonra süre doldu
        case timeout
        /// Uzun süre hiç söz duyulmadı: bağlantılar yenilenir
        case quiet
        case stopped
        /// Dinleme koptu (bağlantılar yenilenip sürer)
        case failure(String)
        /// Türkçe çevrimdışı tanıma bu telefonda hiç çalışmıyor: oturum biter
        case broken(String)
    }

    @Published private(set) var running = false
    @Published private(set) var stage: Stage = .idle
    /// Adım adım durum satırları (ana ekranda)
    @Published private(set) var lines: [String] = []
    /// Sesle soru okunurken telefonun anladığı metin
    @Published private(set) var liveText = ""
    /// Son açıklama (ekranda gösterilir, "Açıklamayı yeniden oku" bunu okur)
    @Published private(set) var lastText = ""
    @Published private(set) var lastModel = ""
    /// Son açıklamanın kaydedildiği dosyanın kısa yeri ("Aciklamalar/2027-01-01-154012.txt")
    @Published private(set) var lastFile = ""
    /// Okuma ilerlemesi ("1. okuma: 3/12")
    @Published private(set) var progress = ""

    /// Sesle sorulan soru, ilk söz duyulduktan sonra en çok bu kadar sürer (ses kaydı da bu kadarını tutar: `PCMRecorder.maxSeconds`)
    static let voiceMaxSeconds: TimeInterval = PCMRecorder.maxSeconds
    /// Hiç söz duyulmazsa bağlantılar önce bu aralıkla (iki kez) yenilenir (kullanıcı isteği 2027-01-02: 10 dakika)
    static let quietFirstSeconds: TimeInterval = 600
    /// İki yenilemeden sonra ses yine gelmezse bu aralıkla yenilenir (5 dakika)
    static let quietLaterSeconds: TimeInterval = 300
    static let quietLongResets = 2
    /// Komut sözünden sonra bu kadar susulursa gönderilir (soru "… savaş bitti ve" diye sürerse gönderilmez)
    static let commandSettleSeconds: TimeInterval = 1.5
    /// Ses bağlantısı (Lightning mikrofon, Bluetooth kulaklık) gelmezse bu aralıkla yeniden denenir
    static let reconnectRetrySeconds: TimeInterval = 10
    /// Dinleme kopunca yeniden kurmadan önce beklenir; üst üste kopmada daha uzun
    static let failureRetrySeconds: TimeInterval = 5
    static let failureRetryLongSeconds: TimeInterval = 60
    /// Süre dolduğunda bundan az sözcük anlaşıldıysa gürültü sayılır, gönderilmez
    static let noiseWords = 2
    /// Oturumu bitirme sözünden önce en az bu kadar sözcük varsa o soru da açıklanır
    static let finishQuestionWords = 3
    /// Geri sayımda sayılar arası ek bekleme
    static let countdownGap: TimeInterval = 0.35
    /// Ekranda tutulan en çok durum satırı (uzun oturum)
    static let maxLines = 40
    /// İnternetin gelmesi için en çok bu kadar yoklanır (2 sn arayla)
    static let internetPolls = 15
    static let stayInternetPolls = 3
    static let pollInterval: TimeInterval = 2
    /// Dinleme motoru durursa (ses yolu değişti) en çok bu kadar kez yeniden kurulur
    static let listenerRestarts = 3

    private let camera: CameraCapturing
    private let shortcuts: ShortcutRunning
    private let health: HealthChecking
    private let settings: AppSettings
    private let cameraSettings: CameraSettings
    private let explaining: Explaining
    private let speaker: AnswerSpeaking
    private let route: AudioRouteProviding
    private let listener: SpeechListening
    private let recorder: QuestionRecording
    private let store: ExplanationStoring
    private let scheduler: Scheduling
    /// Sınav sürüyor ya da kamera denemesi yapılıyor: bu sırada açıklama başlatılmaz
    private let busyElsewhere: () -> Bool
    /// Sesli oturum sürerken ekran kararmasın (kilitliyken kestirme çalışmaz)
    private let screen: ScreenKeeping?
    /// Kullanılabilir Gemini anahtarı var mı (nil: Ayarlar'daki profillere bakılır; sınamalar verir)
    private let keyReady: (() -> Bool)?
    private let sleep: (TimeInterval) async -> Void
    private let now: () -> Date

    private var stopped = false
    private var geminiJob: Task<GeminiReply, Error>?
    private var voiceWaiter: CheckedContinuation<VoiceEnd, Never>?
    private var pendingVoiceEnd: VoiceEnd?
    private var transcript = TranscriptAccumulator()
    private var voiceTimers: [ScheduledTask] = []
    private var commandTimer: ScheduledTask?
    /// Bu soruda söz duyuldu mu (sessizlik sayacı durur, soru süresi başlar)
    private var heardSpeech = false
    private var narrationTimer: ScheduledTask?
    private var guidanceSpeaking = false
    private var listenerRestartCount = 0
    private var finished: [CheckedContinuation<Void, Never>] = []

    init(camera: CameraCapturing, shortcuts: ShortcutRunning, health: HealthChecking, settings: AppSettings, cameraSettings: CameraSettings,
         explaining: Explaining, speaker: AnswerSpeaking, route: AudioRouteProviding, listener: SpeechListening, recorder: QuestionRecording,
         store: ExplanationStoring, scheduler: Scheduling, busyElsewhere: @escaping () -> Bool, screen: ScreenKeeping? = nil,
         keyReady: (() -> Bool)? = nil,
         sleep: @escaping (TimeInterval) async -> Void = { seconds in
             try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
         },
         now: @escaping () -> Date = { Date() }) {
        self.camera = camera
        self.shortcuts = shortcuts
        self.health = health
        self.settings = settings
        self.cameraSettings = cameraSettings
        self.explaining = explaining
        self.speaker = speaker
        self.route = route
        self.listener = listener
        self.recorder = recorder
        self.store = store
        self.scheduler = scheduler
        self.busyElsewhere = busyElsewhere
        self.screen = screen
        self.keyReady = keyReady
        self.sleep = sleep
        self.now = now
    }

    // MARK: Düğmeler

    /// "Kamerayla çek ve açıkla"
    func runCamera() async {
        guard begin() else { return }
        defer { end() }
        var missing: [String] = []
        if CameraUID(cameraSettings.uid) == nil { missing.append("kamera adı (UID)") }
        if !cameraSettings.stayOnWifi {
            if cameraSettings.cameraShortcutName.trimmed.isEmpty { missing.append("“Kameraya geç” kestirmesinin adı") }
            if settings.internetShortcut.trimmed.isEmpty { missing.append("“Hücresele geç” kestirmesinin adı") }
        }
        guard missing.isEmpty else {
            lines.append("Önce şunları yazın (Ayarlar > Kamera ve Kestirmeler): " + missing.joined(separator: ", ") + ".")
            return
        }
        guard hasGeminiKey() else { return }
        prepareAudio()
        await say(ExplanationSay.cameraStart)

        stage = .capturing
        var switched = false
        if !stopped {
            await switchToCamera()
            switched = true
        }
        var result: Result<CapturedQuestion, CameraFailure> = .failure(.cancelled)
        if !stopped {
            lines.append("Kameraya bağlanılıyor; soruyu kadraja alın (iOS yerel ağ izni sorarsa “İzin ver”e basın)…")
            camera.subject = .question
            camera.onSay = { [weak self] text in self?.sayGuidance(text) }
            camera.onSayWait = { [weak self] text in await self?.sayAndWait(text) }
            camera.onStatus = { [weak self] text in self?.progress = text }
            result = await camera.capture()
            camera.onSay = nil
            camera.onSayWait = nil
            camera.onStatus = nil
            progress = ""
        }
        if switched {
            stage = .returning
            await backToInternet()
        }

        guard case .success(let shot) = result else {
            if case .failure(let failure) = result, !stopped {
                lines.append("✗ Çekim olmadı: " + failure.message + CameraTester.hint(for: failure))
                await say(ExplanationSay.captureFailed)
            }
            return
        }
        defer { shot.discard() }
        guard !stopped else { return }
        lines.append("✓ Soru çekildi" + (shot.pdf == nil ? "." : " (\(max(shot.pageCount, 1)) fotoğraf)."))
        await say(ExplanationSay.captured)
        let explaining = self.explaining
        await explainAndRead(source: .camera, dictation: "", visual: shot.pdf ?? shot.photo, visualExtension: shot.pdf == nil ? "jpg" : "pdf",
                             audio: nil) {
            try await explaining.explain(capture: shot)
        }
    }

    /// "Yaka mikrofonuyla sor ve açıkla" (Ayarlar'da açıksa görünür) ya da zamanlama (`auto`: Ayarlar > Başlama saati > açılacak bölüm
    /// "Yaka mikrofonuyla açıklama"; düğmenin ayarı gerekmez). Sürekli oturum: bkz. sınıf açıklaması.
    func runVoice(auto: Bool = false) async {
        guard begin() else { return }
        defer { end() }
        guard auto || settings.explainByVoice else {
            lines.append("Sesle sorma kapalı: Ayarlar > Geniş açıklama'dan açın.")
            return
        }
        guard hasGeminiKey() else { return }
        route.setExternalMicMode(true)
        defer { route.setExternalMicMode(false) }
        guard route.hasExternalMic() else {
            lines.append("✗ Lightning girişine takılı mikrofon bulunamadı. Kablosuz mikrofonun alıcısını iPhone'a takın, vericiyi açın ve yeniden deneyin.")
            return
        }
        await sleep(0.5)   // ses yolu yeni girişle otursun
        let verdict = AudioRouting.verdict(route.snapshot())
        guard verdict.headphonesOK else {
            lines.append("✗ Ses çıkışı Bluetooth kulaklık değil: " + verdict.hint)
            return
        }
        screen?.keepAwake(true)
        defer { screen?.keepAwake(false) }
        tlog("[açıklama] sesli oturum başladı (\(auto ? "zamanlama" : "düğme"))")
        lines.append("Sesli açıklama oturumu: soruyu okuyun, bitince “tamam” ya da “açıkla” deyin; sorular bitince “hepsi bitti” deyin ya da “Durdur”a basın.")
        await say(auto ? ExplanationSay.scheduledStart : ExplanationSay.voiceStart)

        var asked = 0
        var quietResets = 0
        var failures = 0
        session: while !stopped {
            await Task.yield()   // art arda hemen biten turlarda (dinleme açılamadı) başka işler de yürüsün
            let quietLimit = quietResets < ExplanationRunner.quietLongResets ? ExplanationRunner.quietFirstSeconds : ExplanationRunner.quietLaterSeconds
            progress = asked == 0 ? "Soru bekleniyor" : "\(asked) soru açıklandı · yeni soru bekleniyor"
            let reason = await listenOnce(quietLimit: quietLimit)
            let heard = ExplanationPhrases.questionText(transcript.text)
            let words = heard.split(whereSeparator: { $0.isWhitespace }).count
            tlog("[açıklama] sesli soru bitti (\(reason)): \(heard.count) harf dikte")
            switch reason {
            case .stopped:
                return
            case .broken(let message):
                lines.append("✗ Konuşma tanıma bu telefonda çalışmıyor: \(message)")
                lines.append(Say.noOnDevice)
                await say(ExplanationSay.recognizerBroken)
                return
            case .quiet:
                quietResets += 1
                lines.append("\(Int(quietLimit / 60)) dakikadır ses gelmedi: bağlantılar yenileniyor (\(quietResets). kez)…")
                guard await reconnect() else { return }
                await say(ExplanationSay.reconnected)
                continue session
            case .failure(let message):
                failures += 1
                guard words > 0 else {
                    lines.append("Dinleme koptu (\(message)): bağlantılar yenileniyor…")
                    await wait(failures >= 3 ? ExplanationRunner.failureRetryLongSeconds : ExplanationRunner.failureRetrySeconds)
                    guard !stopped, await reconnect() else { return }
                    await say(ExplanationSay.reconnected)
                    continue session
                }
                lines.append("Dinleme koptu (\(message)); alınan kadarı gönderiliyor.")
            case .timeout:
                guard words >= ExplanationRunner.noiseWords else {
                    lines.append("Yalnız gürültü duyuldu; gönderilmedi.")
                    continue session
                }
                lines.append("Süre doldu (\(Int(ExplanationRunner.voiceMaxSeconds / 60)) dakika); okunan kadarı gönderiliyor.")
            case .trigger, .button, .finish:
                break
            }
            quietResets = 0
            if case .failure(_) = reason {} else { failures = 0 }
            let finishing = reason == .finish
            let audio = recorder.wavData()
            let hasQuestion: Bool
            switch reason {
            case .finish: hasQuestion = words >= ExplanationRunner.finishQuestionWords
            case .trigger: hasQuestion = words > 0
            default: hasQuestion = words > 0 || audio != nil
            }
            if hasQuestion {
                asked += 1
                if recorder.truncated { lines.append("Kayıt çok uzundu; başı kısaltıldı.") }
                let shown = heard.count > 160 ? String(heard.prefix(160)) + "…" : heard
                lines.append(heard.isEmpty ? "✓ \(asked). soru alındı." : "✓ \(asked). soru alındı: “" + shown + "”")
                await say(ExplanationSay.voiceTaken)
                let explaining = self.explaining
                await explainAndRead(source: .voice, dictation: heard, visual: nil, visualExtension: "", audio: audio) {
                    try await explaining.explain(audio: audio, dictation: heard)
                }
                trimLines()
            } else if !finishing {
                lines.append("Soru duyulmadı; soruyu okuyup sonra “tamam” deyin.")
                await say(ExplanationSay.noQuestion)
                continue session
            }
            if finishing || stopped { break session }
            await countdown()
        }
        guard !stopped else { return }
        lines.append("✓ Oturum bitti: \(asked) soru açıklandı.")
        await say(ExplanationSay.sessionEnd)
    }

    /// Bir soru dinlenir: gönderme ya da bitirme sözü, düğme, süre, uzun sessizlik, kopma ya da "Durdur"a kadar
    private func listenOnce(quietLimit: TimeInterval) async -> VoiceEnd {
        guard !stopped else { return .stopped }
        stage = .listening
        liveText = ""
        transcript.clear()
        recorder.reset()
        pendingVoiceEnd = nil
        listenerRestartCount = 0
        heardSpeech = false
        listener.hints = .explanation
        listener.onEvent = { [weak self] event in self?.handleSpeech(event) }
        do {
            try listener.start()
        } catch {
            listener.onEvent = nil
            return .failure(error.localizedDescription)
        }
        voiceTimers = [
            scheduler.after(quietLimit) { [weak self] in
                guard let self = self, !self.heardSpeech else { return }
                self.endVoice(.quiet)
            }
        ]
        let reason = await waitVoiceEnd()
        voiceTimers.forEach { $0.cancel() }
        voiceTimers = []
        commandTimer?.cancel()
        commandTimer = nil
        listener.pause()
        listener.onEvent = nil
        return reason
    }

    /// Her açıklamadan sonra: "Yeni soru bekleniyor. Dört, üç, iki, bir", sonra dinleme
    private func countdown() async {
        guard !stopped else { return }
        stage = .countdown
        await say(ExplanationSay.nextQuestion)
        for number in ExplanationSay.countdown {
            guard !stopped else { return }
            progress = "Yeni soru: " + number.lowercased(with: Locale(identifier: "tr_TR"))
            await say(number)
            await wait(ExplanationRunner.countdownGap)
        }
    }

    /// Bağlantılar yenilenir: dinleme kapatılır, ses oturumu baştan kurulur (Lightning mikrofon + Bluetooth kulaklık) ve ikisi de gelene kadar
    /// beklenir; internet yoksa internete geçilir. "Durdur"la false.
    private func reconnect() async -> Bool {
        stage = .reconnecting
        progress = "Bağlantılar yenileniyor…"
        listener.pause()
        listener.onEvent = nil
        route.setExternalMicMode(false)
        await sleep(0.5)
        var warned = false
        while !stopped {
            route.setExternalMicMode(true)
            await sleep(0.5)
            let mic = route.hasExternalMic()
            let verdict = AudioRouting.verdict(route.snapshot())
            if mic && verdict.headphonesOK { break }
            if !warned {
                warned = true
                let why = mic ? "ses çıkışı Bluetooth kulaklık değil: " + verdict.hint : "Lightning girişinde mikrofon yok"
                lines.append("✗ Ses bağlantısı yok (\(why)); gelince oturum sürecek.")
                tlog("[açıklama] yeniden bağlanma: \(why)")
            }
            await wait(ExplanationRunner.reconnectRetrySeconds)
            await Task.yield()
        }
        guard !stopped else { return false }
        if !(await health.internetReachable()) {
            lines.append("İnternet yok: internete geçiliyor…")
            await backToInternet()
        }
        guard !stopped else { return false }
        tlog("[açıklama] bağlantılar yenilendi")
        lines.append("✓ Yeniden bağlanıldı.")
        trimLines()
        return true
    }

    private func trimLines() {
        if lines.count > ExplanationRunner.maxLines { lines.removeFirst(lines.count - ExplanationRunner.maxLines) }
    }

    /// "Bitti, açıkla": sesle okunan soru gönderilir
    func finishVoice() {
        endVoice(.button)
    }

    /// "Durdur": çekim, dinleme, Gemini beklemesi ya da okuma hemen durur (kameradan sonra internete yine dönülür)
    func stop() {
        guard running, !stopped else { return }
        stopped = true
        lines.append("Durduruluyor…")
        if stage == .capturing { camera.cancel() }
        geminiJob?.cancel()
        speaker.stop()
        endVoice(.stopped)
    }

    /// Süren açıklama varsa durdurur ve bitmesini bekler (zamanlanmış sınav başlarken)
    func stopAndWait() async {
        guard running else { return }
        stop()
        await withCheckedContinuation { finished.append($0) }
    }

    /// "Açıklamayı yeniden oku": son açıklama bir kez okunur
    func replay() async {
        let text = lastText
        guard !text.isEmpty, begin() else { return }
        defer { end() }
        prepareAudio()
        await read(text, times: 1)
    }

    // MARK: Ortak akış

    /// İşe başlanabilir mi (başka iş yok, sınav durmuş); başlarsa true
    private func begin() -> Bool {
        guard !running else { return false }
        guard !busyElsewhere() else {
            lines = ["Sınav sürerken ya da kamera denenirken açıklama yapılmaz."]
            return false
        }
        running = true
        stopped = false
        lines = []
        progress = ""
        return true
    }

    private func end() {
        narrationTimer?.cancel()
        narrationTimer = nil
        commandTimer?.cancel()
        commandTimer = nil
        geminiJob = nil
        stage = .idle
        progress = ""
        running = false
        let waiting = finished
        finished = []
        waiting.forEach { $0.resume() }
    }

    private func hasGeminiKey() -> Bool {
        guard keyReady?() ?? !GeminiProfiles.usable(settings.geminiProfileInfos()).isEmpty else {
            lines.append("✗ " + Say.noKeyShort)
            return false
        }
        return true
    }

    /// Kamerayla sormada ses oturumu sınavdaki düzenle açılır (kulaklık); sesle sormada `runVoice` kendisi açar
    private func prepareAudio() {
        do {
            try route.configure()
        } catch {
            tlog("[açıklama] ses oturumu açılamadı: \(error.localizedDescription)")
        }
        route.preferHeadsetInput()
    }

    private func explainAndRead(source: ExplanationSource, dictation: String, visual: Data?, visualExtension: String, audio: Data?,
                                ask: @escaping () async throws -> GeminiReply) async {
        stage = .waiting
        lines.append("Gemini açıklamayı hazırlıyor (uzun açıklama bir iki dakika sürebilir)…")
        armNarration()
        let job = Task { try await ask() }
        geminiJob = job
        let reply: GeminiReply
        do {
            reply = try await job.value
        } catch {
            narrationTimer?.cancel()
            narrationTimer = nil
            guard !stopped else { return }
            let message = (error as? GeminiError)?.message ?? error.localizedDescription
            lines.append("✗ Açıklama alınamadı: " + message)
            await say(ExplanationSay.failed)
            return
        }
        narrationTimer?.cancel()
        narrationTimer = nil
        guard !stopped else { return }
        let text = ExplanationText.clean(reply.text)
        if ExplanationText.isUnreadable(text) {
            lines.append("✗ Gemini soruyu okuyamadı. Soruyu yeniden \(source == .camera ? "çekin" : "okuyun").")
            await say(ExplanationSay.unreadable)
            return
        }
        lastText = text
        lastModel = reply.model
        let saved = store.save(ExplanationRecord(date: now(), source: source, text: text, model: reply.model, dictation: dictation,
                                                 visual: visual, visualExtension: visualExtension, audio: audio))
        if let url = saved.url {
            lastFile = ExplanationText.folderName + "/" + url.lastPathComponent
            lines.append("✓ Açıklama geldi (\(reply.model)); kayıt klasöründe \(lastFile) dosyasına yazıldı.")
        } else {
            lastFile = ""
            lines.append("✓ Açıklama geldi (\(reply.model)). ✗ Dosyaya yazılamadı (yer kalmamış olabilir).")
        }
        if let warning = saved.warning { lines.append(warning) }
        await read(text, times: settings.explanationRepeats)
    }

    /// Açıklama `times` kez, paragraf paragraf okunur; Ayarlar'da cümleler arası bekleme seçildiyse cümle cümle okunur ve her cümleden sonra
    /// o kadar beklenir. Kulaklık yoksa okunmaz (telefondan ses verilmez): metin ekranda ve dosyadadır.
    private func read(_ text: String, times: Int) async {
        let pause = settings.sentencePause
        let parts = pause > 0 ? ExplanationText.sentenceParts(text) : ExplanationText.chunks(text)
        guard !parts.isEmpty else { return }
        stage = .reading
        let rounds = max(1, times)
        for round in 1...rounds {
            if round > 1 {
                guard await speak(ExplanationSay.again) else { return }
            }
            for (index, part) in parts.enumerated() {
                guard !stopped else { return }
                progress = rounds > 1 ? "\(round). okuma: \(index + 1)/\(parts.count)" : "Okunuyor: \(index + 1)/\(parts.count)"
                guard await speak(part, answer: true) else { return }
                if pause > 0, index < parts.count - 1 { await wait(pause) }
            }
        }
        progress = ""
        _ = await speak(ExplanationSay.done)
        if !stopped { lines.append("✓ Açıklama \(rounds > 1 ? "\(rounds) kez " : "")okundu.") }
    }

    /// Cümleler arası bekleme: "Durdur" beklemeyi de hemen keser
    private func wait(_ seconds: TimeInterval) async {
        var left = seconds
        while left > 0, !stopped {
            let step = min(0.25, left)
            await sleep(step)
            left -= step
        }
    }

    /// Okuma cümlesi; okunamazsa (kulaklık yok, durduruldu) false. `answer`: açıklamanın parçası, cevap okuma hızıyla okunur (Ayarlar)
    private func speak(_ text: String, answer: Bool = false) async -> Bool {
        guard !stopped else { return false }
        do {
            if answer {
                try await speaker.speakAnswer(text)
            } else {
                try await speaker.speak(text, saveAs: nil)
            }
            return !stopped
        } catch SpeakError.routeUnsafe {
            lines.append("✗ Bluetooth kulaklık bağlı değil: açıklama okunmadı (telefondan ses verilmez). Metin aşağıda ve dosyada.")
            return false
        } catch {
            if !stopped { lines.append("✗ Açıklama okunamadı: \(error.localizedDescription)") }
            return false
        }
    }

    /// Kısa duyuru: bitince döner; okunamazsa iş sürer (ekranda yazılıdır)
    private func say(_ text: String) async {
        guard !stopped else { return }
        _ = try? await speaker.speak(text, saveAs: nil)
    }

    /// Kameranın konumlandırma cümlesi: önceki cümle bitmediyse bu atlanır (çekim hiç beklemez)
    private func sayGuidance(_ text: String) {
        guard stage == .capturing, !guidanceSpeaking, !stopped else { return }
        guidanceSpeaking = true
        Task { [weak self] in
            guard let self = self else { return }
            _ = try? await self.speaker.speak(text, saveAs: nil)
            self.guidanceSpeaking = false
        }
    }

    /// Çekim öncesi duyuru: önceki yönlendirme cümlesi bitince söylenir ve bu cümle bitince döner
    private func sayAndWait(_ text: String) async {
        var waited = 0
        while guidanceSpeaking, waited < 25, !stopped {
            await sleep(0.2)
            waited += 1
        }
        guard !stopped else { return }
        guidanceSpeaking = true
        _ = try? await speaker.speak(text, saveAs: nil)
        guidanceSpeaking = false
    }

    /// Gemini beklenirken Ayarlar'daki aralıkla "Cevap bekleniyor" (Ayarlar > Geniş açıklama; 0: söylenmez)
    private func armNarration() {
        narrationTimer?.cancel()
        narrationTimer = nil
        let gap = settings.explanationWaitNotice
        guard gap > 0 else { return }
        narrationTimer = scheduler.after(TimeInterval(gap)) { [weak self] in
            guard let self = self, self.stage == .waiting, !self.stopped else { return }
            self.sayGuidanceAnyStage(ExplanationSay.preparing)
            self.armNarration()
        }
    }

    private func sayGuidanceAnyStage(_ text: String) {
        guard !guidanceSpeaking else { return }
        guidanceSpeaking = true
        Task { [weak self] in
            guard let self = self else { return }
            _ = try? await self.speaker.speak(text, saveAs: nil)
            self.guidanceSpeaking = false
        }
    }

    // MARK: Sesle sorma

    private func handleSpeech(_ event: SpeechEvent) {
        guard stage == .listening else { return }
        switch event {
        case .partial(let text):
            transcript.update(partial: text)
            liveText = transcript.text
            if !heardSpeech, !transcript.isEmpty {
                // İlk söz: sessizlik sayacı durur, soru süresi başlar
                heardSpeech = true
                voiceTimers.forEach { $0.cancel() }
                voiceTimers = [scheduler.after(ExplanationRunner.voiceMaxSeconds) { [weak self] in self?.endVoice(.timeout) }]
            }
            watchCommand()
        case .taskEnded:
            transcript.commitCurrent()
        case .failure(let message):
            endVoice(.failure(message))
        case .recognizerDown(let message, let permanent):
            endVoice(permanent ? .broken(message) : .failure(message))
        case .engineStopped:
            // Ses yolu değişti (alıcı çıktı / takıldı): dinleme yeniden kurulur; ses kaydı kaldığı yerden sürer
            guard listenerRestartCount < ExplanationRunner.listenerRestarts else {
                endVoice(.failure("mikrofon bağlantısı koptu"))
                return
            }
            listenerRestartCount += 1
            transcript.commitCurrent()
            listener.pause()
            do {
                try listener.start()
            } catch {
                endVoice(.failure(error.localizedDescription))
            }
        case .alternatives(_), .englishPartial(_), .englishTaskEnded:
            break
        }
    }

    /// Kaydın sonunda komut sözü varsa kısa bir süre susulması beklenir; söz sürerse (ya da değişirse) beklenmez
    private func watchCommand() {
        commandTimer?.cancel()
        commandTimer = nil
        guard ExplanationPhrases.match(transcript.text) != nil else { return }
        commandTimer = scheduler.after(ExplanationRunner.commandSettleSeconds) { [weak self] in
            guard let self = self, self.stage == .listening, let match = ExplanationPhrases.match(self.transcript.text) else { return }
            self.endVoice(match.command == .finish ? .finish : .trigger)
        }
    }

    private func endVoice(_ reason: VoiceEnd) {
        if let waiter = voiceWaiter {
            voiceWaiter = nil
            waiter.resume(returning: reason)
        } else if stage == .listening, pendingVoiceEnd == nil {
            pendingVoiceEnd = reason
        }
    }

    private func waitVoiceEnd() async -> VoiceEnd {
        if stopped { return .stopped }
        if let reason = pendingVoiceEnd {
            pendingVoiceEnd = nil
            return reason
        }
        return await withCheckedContinuation { voiceWaiter = $0 }
    }

    /// Dikte metninden soru: sondaki komut sözleri ("tamam", "açıkla", "hepsi bitti"…) atılır
    static func questionText(_ text: String) -> String {
        return ExplanationPhrases.questionText(text)
    }

    // MARK: Bağlantılar (kamera denemesindeki adımların aynısı)

    private func switchToCamera() async {
        if cameraSettings.stayOnWifi {
            lines.append("Bağlantılar hep açık: kestirme çalıştırılmadı, kameraya doğrudan bağlanılıyor.")
            return
        }
        let name = cameraSettings.cameraShortcutName.trimmed
        lines.append("Kameraya geçiliyor: “\(name)”…")
        let outcome = await shortcuts.run(name: name)
        lines.append(SettingsViewModel.text(for: outcome))
    }

    private func backToInternet() async {
        var name = settings.internetShortcut.trimmed
        if cameraSettings.stayOnWifi {
            for poll in 0..<ExplanationRunner.stayInternetPolls {
                if await health.internetReachable() { return }
                if poll < ExplanationRunner.stayInternetPolls - 1 { await sleep(ExplanationRunner.pollInterval) }
            }
            // İnternet gerçekten yok: Wi-Fi'ye dokunmayan hücresel onarım kestirmesi (sınavdaki kural); telefon kameranın ağından çıkarılmaz
            let repair = settings.shortcutName(for: .cellular)
            if !repair.isEmpty { name = repair }
        }
        guard !name.isEmpty else {
            lines.append("✗ İnternet yok ve internete geçiş kestirmesinin adı yazılmamış.")
            return
        }
        guard health.hasCellularService() else {
            lines.append("Telefonda SIM kart yok: “\(name)” kestirmesi çalıştırılmadı. Kamera ağından çıkıp internet olan bir Wi-Fi ağına bağlanın.")
            return
        }
        lines.append("İnternete geçiliyor: “\(name)”…")
        let outcome = await shortcuts.run(name: name)
        lines.append(SettingsViewModel.text(for: outcome))
        for poll in 0..<ExplanationRunner.internetPolls {
            if await health.internetReachable() { return }
            if poll < ExplanationRunner.internetPolls - 1 { await sleep(ExplanationRunner.pollInterval) }
        }
        lines.append("✗ İnternet gelmedi; açıklama yine de denenecek.")
    }
}
