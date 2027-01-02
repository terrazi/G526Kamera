import Foundation
import Combine
import UserNotifications

/// Uygulamanın kurulum noktası: gerçek servisleri yaratır, birbirine bağlar. İş mantığı burada değil, SessionViewModel'dedir.
@MainActor
final class AppEnvironment: ObservableObject {
    let settings: AppSettings
    /// Kamera ayarları
    let camera: CameraSettings
    /// Sürüm 4: soruyu kamera ile çeken bileşen (çekim sürerken ana ekranda canlı görüntü gösterir)
    let cameraController: CameraCaptureController
    /// Sürüm 4: sınavdan önce kamera yolunu uçtan uca sınar (Ayarlar > Kamera > "Kamerayı dene")
    let cameraTester: CameraTester
    /// Geniş açıklama bölümü (ana ekran): soru kamerayla ya da Lightning yaka mikrofonuyla sorulur, Gemini'nin en geniş açıklaması okunur
    let explainer: ExplanationRunner
    let session: SessionViewModel
    let settingsModel: SettingsViewModel
    private let folderStore: FolderStore
    /// Kaynakları (Kaynaklar klasörü) Gemini'deki dosya arama deposuyla eş tutan bileşen
    let sourceSync: SourceSync
    /// Pano işareti (kapanma engeli ayarı ve uygulamadan çıkış bunu eşitler)
    private let journal: RunJournal
    /// Uygulama önde mi (pano işareti öndeyken kullanıcının kopyaladığı metnin üstüne yazılmaz)
    private let foreground: ForegroundFlag

    private let starter = StartScheduler()
    private let notificationRouter = StartNotificationRouter()
    private var cancellables = Set<AnyCancellable>()

    init() {
        let settings = AppSettings()
        let camera = CameraSettings()
        BackgroundGrace.enabled = true   // ağ işleri arka plana geçilse de bitsin (gönderim yarıda kesilmesin)
        CameraCaptureController.purgeLeftoverVideos()
        let cameraController = CameraCaptureController(settings: camera)
        settings.applyShortcutPresetOnce()
        settings.applyCameraPresetOnce(camera: camera)
        settings.moveInternetPresetOnce()
        settings.applyPaidLineupOnce()
        settings.applyModelRenewalOnce()
        settings.applySixSlotsOnce()
        camera.applyAlwaysOnOnce()
        let folderStore = FolderStore()
        let recorder = PCMRecorder()
        let route = AudioSessionGuard()
        let listener = OnDeviceSpeechListener(recorder: recorder, wantsEnglish: { false })   // sesli sınav kaldırıldı: yardımcı İngilizce tanıyıcı çalıştırılmaz (yalnız Türkçe komut dinlenir)
        let phoneVoice = SpeechRenderer(voice: { SpeechVoiceChooser.voice(preferredID: settings.phoneVoiceID) })
        let geminiVoice = GeminiVoice(keys: { settings.usableGeminiProfiles.map { $0.key } })
        // Cevap okuma hızı (Ayarlar; %100 olağan): cevaplar ve geniş açıklama bu hızla okunur, duyurular olağan hızda kalır
        let answerVoice = SpeechRenderer(voice: { SpeechVoiceChooser.voice(preferredID: settings.phoneVoiceID) },
                                         rate: { AnswerRate.utteranceRate(percent: settings.answerRatePercent) })
        let speaker = HeadphoneSpeaker(
            // Çıkış yalnız Bluetooth kulaklıksa çalınır (KURAL 1)
            isRouteSafe: { AudioRouting.verdict(route.snapshot()).headphonesOK },
            // Kaydedilen cevaplar Gemini sesiyle (ayar açıksa), kısa anonslar hızlı olsun diye telefonun sesiyle. Gemini sesinin dosyası en çok yarı
            // hıza yavaşlatılabilir: cevap okuma hızı bundan yavaşsa cevaplar telefonun sesiyle (o hızla) okunur
            engines: { saving in
                guard saving else { return [phoneVoice] }
                return settings.geminiVoice && settings.answerRatePercent >= AnswerRate.geminiVoiceMin ? [geminiVoice, answerVoice] : [answerVoice]
            },
            voice: { SpeechVoiceChooser.voice(preferredID: settings.phoneVoiceID) },
            answerEngines: { [answerVoice] },
            answerRate: { AnswerRate.utteranceRate(percent: settings.answerRatePercent) },
            // Gemini sesinin dosyaları (WAV) cevap okuma hızıyla çalınır; telefonun sesiyle üretilenler zaten o hızla üretilmiştir
            playbackRate: { url in
                url.pathExtension.lowercased() == "wav" ? AnswerRate.playbackRate(percent: settings.answerRatePercent) : 1
            })
        let shortcuts = ShortcutRunner()
        let health = NetworkHealth()
        let journal = RunJournal()
        journal.closeGuardEnabled = { settings.closeGuard }
        let foreground = ForegroundFlag()
        journal.appInForeground = { foreground.value }
        let captureStore = FileCaptureStore(root: FileCaptureStore.documentsRoot())
        captureStore.prepare()
        shortcuts.onLeaving = { journal.setAway(true) }
        shortcuts.onReturned = { journal.setAway(false) }
        let answering = GeminiAnswerService(profiles: { settings.geminiProfileInfos() })
        answering.largeFiles = { camera.largeUpload }
        // Ayarlar > Gemini: çözüm kuralları her istekte (varsayılan açık); yüksek düşünme düzeyi sayfa taramasında (varsayılan kapalı)
        answering.solveRulesEnabled = { settings.solveRules }
        answering.deepThinkingEnabled = { settings.deepThinking }
        // Kaynaklara göre cevaplama (Ayarlar > Gemini): seçenek kapalıyken depo adı verilmez, istekler eskisi gibi gider
        let sourceSync = SourceSync(settings: settings, root: { folderStore.resolution().url })
        answering.sourceStore = { profile in sourceSync.requestStore(forKey: profile.key) }
        sourceSync.onChange = { [weak answering] in answering?.sourcesChanged() }
        var deps = SessionDependencies(route: route,
                                       listener: listener,
                                       recorder: recorder,
                                       speaker: speaker,
                                       network: NetworkWatcher(),
                                       health: health,
                                       shortcuts: shortcuts,
                                       answering: answering,
                                       permissions: SystemPermissions(),
                                       replayPlayer: speaker.filePlayer,
                                       screen: SystemScreen(),
                                       scheduler: DispatchScheduler(),
                                       library: AnswerLibrary(resolver: { folderStore.resolution() }, refresh: { folderStore.refresh() }),
                                       camera: cameraController,
                                       captureStore: captureStore,
                                       battery: SystemBattery(),
                                       system: SystemHealthMonitor(),
                                       volume: SystemVolumeControl(),
                                       journal: journal)
        // Bağlantı onarımı (kullanıcı kararı 2026-11-19): kopan aygıtın kestirmesi 3 kez, açılmazsa uçak modu kestirmesi; tur başarısızsa beklenip
        // yeniden denenir (en çok 3 saat; bkz. `SessionViewModel.Timing.outageLimit`)
        deps.recoveryConfig = RecoveryCoordinator.Config(maxCycles: 1, deviceTries: 3)
        deps.sources = { sourceSync.readiness() }
        let session = SessionViewModel(settings: settings, deps: deps, camera: camera)
        sourceSync.sessionActive = { [weak session] in session?.phase.isRunning ?? false }
        // Bölümlü sınavda isteğe ortak deponun yanında yalnız o anki bölümün deposu eklenir (kullanıcı isteği 2026-12-03)
        sourceSync.currentSection = { [weak session] in session?.sectionIndex ?? 0 }
        // Gemini kaynak deposunu geri çevirirse (depo silinmiş, model dosya aramayı desteklemiyor) cevap kaynaksız alınır; kullanıcı kırmızı
        // kutuda ve kulaklıktan öğrenir, durum satırına nedeni yazılır
        answering.onSourceRejected = { [weak session] profile, error in
            sourceSync.noteRejection(key: profile.key, status: error.status, message: error.message)
            session?.warn("kaynak", Say.sourceRejected)
        }
        // Model düzeni (kullanıcı kararı 2026-12-04): en son cevap veren model ilk denenir; en iyi model arka planda denetçidir
        answering.auditEnabled = { settings.auditBestModel }
        answering.loadLastAnswered = { settings.lastAnsweredModel }
        answering.saveLastAnswered = { settings.lastAnsweredModel = $0 }
        answering.onPageAudit = { [weak session] shot, replies, profile in
            session?.noteAudit(shot: shot, replies: replies, model: profile.name)
        }
        // Ücretli model kota / hız sınırına takılırsa (429) kulaklıktan söylenir: hangi sınır, ne zaman açılır (kullanıcı isteği 2026-12-03)
        answering.onQuotaHit = { [weak session] profile, error in
            session?.noteQuotaHit(model: profile.name, message: error.message)
        }
        // Geniş açıklama: kendi dinleyicisi ve ses kaydı vardır (sınavın dinleyicisine dokunmaz; ikisi aynı anda çalışmaz: açıklama yalnız sınav
        // dururken başlar). Yaka mikrofonu yalnız Ayarlar'da açıksa ve yalnız bu bölümde kullanılır.
        let explainRecorder = PCMRecorder()
        let explainListener = OnDeviceSpeechListener(recorder: explainRecorder, wantsEnglish: { false })
        var testerBox: CameraTester?
        let explainer = ExplanationRunner(camera: cameraController, shortcuts: shortcuts, health: health, settings: settings, cameraSettings: camera,
                                          explaining: answering, speaker: speaker, route: route, listener: explainListener,
                                          recorder: explainRecorder,
                                          store: FileExplanationStore(root: { folderStore.resolution() }),
                                          scheduler: DispatchScheduler(),
                                          busyElsewhere: { [weak session] in
                                              !(session?.phase.isAtRest ?? true) || (testerBox?.running ?? false)
                                          },
                                          screen: SystemScreen())
        self.settings = settings
        self.camera = camera
        self.cameraController = cameraController
        let tester = CameraTester(camera: cameraController, shortcuts: shortcuts, health: health, settings: settings,
                                  cameraSettings: camera, captureStore: captureStore,
                                  // Açıklama sürerken de kamera denenmez (ikisi aynı kamerayı ve bağlantıları kullanır)
                                  sessionActive: { [weak session, weak explainer] in
                                      (session?.phase.isRunning ?? false) || (explainer?.running ?? false)
                                  })
        testerBox = tester
        self.cameraTester = tester
        self.explainer = explainer
        self.session = session
        self.folderStore = folderStore
        self.sourceSync = sourceSync
        self.journal = journal
        self.foreground = foreground
        self.settingsModel = SettingsViewModel(settings: settings, shortcuts: shortcuts, folder: folderStore,
                                               sessionActive: { [weak session] in session?.phase.isRunning ?? false },
                                               sources: sourceSync)
        ScreenDimmer.shared.restoreIfLeftDimmed()
        wireStartTriggers()
        wireDimming()
        wireCellularRoute()
        wireCloseGuard()
        wireSources()
    }

    /// Kaynaklar: seçenek açılınca Kaynaklar klasörü hazırlanır ve durum yazılır. Yükleme kendiliğinden yapılmaz (kullanıcı kararı 2026-11-20):
    /// yalnız Ayarlar'daki "Dosyaları senkronize et" düğmesi yükler.
    private func wireSources() {
        settings.$useSources
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.sourceSync.optionChanged() }
            .store(in: &cancellables)
    }

    /// Ayarlar > "Kapanma engeli" değişince pano işareti hemen eşitlenir (@Published değişmeden önce yayınlar: ana kuyrukta okunur)
    private func wireCloseGuard() {
        settings.$closeGuard
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.journal.syncCloseGuard() }
            .store(in: &cancellables)
        // "Pano işaretini kullan" kapatılınca panodaki işaret hemen silinir (yalnız kalıcı bayrak kalır)
        settings.$clipboardMarker
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.journal.syncCloseGuard() }
            .store(in: &cancellables)
    }

    /// Toplu çekim kipi açıkken Gemini ve internet yoklaması, telefon kameranın Wi-Fi'sindeyse hücresel yoldan da gidebilir (bkz. `CellularRoute`)
    private func wireCellularRoute() {
        camera.$pageSeries
            .sink { CellularRoute.enabled = $0 }
            .store(in: &cancellables)
    }

    /// Ekran yalnız şu durumda kısılır: ayar açık, uygulama önde ve kırmızı uyarı yok (uyarı görünsün). Test sürmesi şart değildir.
    private var isActive = true

    private func wireDimming() {
        Publishers.CombineLatest(session.$warnings, settings.$dimScreen)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.syncDimming() }
            .store(in: &cancellables)
    }

    /// Son verilen karar (günlüğe yalnız değişince yazılır)
    private var lastDimDecision: DimDecision?

    func syncDimming() {
        let decision = DimDecision.decide(enabled: settings.dimScreen, active: isActive, warnings: session.warnings.map { $0.text })
        if decision != lastDimDecision {
            lastDimDecision = decision
            if decision != .settingOff { tlog("[ekran] \(decision.statusText)") }
        }
        settingsModel.dimStatus = decision.statusText
        ScreenDimmer.shared.update(dim: decision.shouldDim)
    }

    /// Uygulama arka plana ya da pasife geçerken kullanıcının parlaklığı geri verilir
    func appBecameInactive() {
        tlog("[uygulama] arka plana ya da pasife geçti")
        isActive = false
        foreground.value = false
        syncDimming()
        journal.syncCloseGuard()   // engel kapalıysa: çıkarken pano işareti yerinde olsun (kopyalanmış günlük korunur)
    }

    /// Zamanlı başlatma: uygulama açıkken saat dolunca, ya da bildirime dokunulunca oturum başlar
    private func wireStartTriggers() {
        starter.onFire = { [weak self] in self?.scheduledStart() }
        notificationRouter.onTap = { [weak self] in self?.scheduledStart() }
        UNUserNotificationCenter.current().delegate = notificationRouter
        Publishers.CombineLatest(settings.$startEnabled, settings.$startMinutes)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled, minutes in
                Task { @MainActor in self?.starter.apply(enabled: enabled, minutes: minutes) }
            }
            .store(in: &cancellables)
    }

    /// Saat geldi (uygulama içi saat, bildirim ya da Kestirmeler'in açtığı seslikontrol://basla): Ayarlar > Başlama saati'nde seçilen bölüm açılır
    /// (kullanıcı isteği 2027-01-02). Açıklama seçiliyse sınav dururken yaka mikrofonuyla sürekli açıklama oturumu başlar ve soru beklenir.
    func scheduledStart() {
        switch settings.scheduledSection {
        case .exam:
            startExam()
        case .explanation:
            guard session.phase.isAtRest else {
                tlog("[açıklama] zamanlama: sınav sürüyor, açıklama oturumu başlatılmadı")
                return
            }
            guard !explainer.running else {
                tlog("[açıklama] zamanlama: açıklama zaten sürüyor")
                return
            }
            tlog("[açıklama] zamanlama: yaka mikrofonuyla açıklama oturumu başlıyor")
            Task { [weak self] in await self?.explainer.runVoice(auto: true) }
        }
    }

    /// seslikontrol:// adresleri: "basla" seçilen bölümü açar, gerisi oturuma gider
    func handleURL(_ url: URL) {
        if ShortcutLink.isStartURL(url) {
            scheduledStart()
            return
        }
        session.handleURL(url)
    }

    /// Zamanlanmış sınav başlıyor: geniş açıklama sürüyorsa önce durdurulur (kamera ve ses ikisine birden verilemez), bitince sınav başlar
    private func startExam() {
        guard explainer.running else {
            session.start()
            return
        }
        tlog("[açıklama] sınav saati geldi: açıklama durduruluyor")
        Task { [weak self] in
            await self?.explainer.stopAndWait()
            self?.session.start()
        }
    }

    /// Uygulama öne gelince zamanlayıcı yeniden kurulur (arka planda zamanlayıcılar duraklar); duraklatılmışsa ses yoluna yeniden bakılır
    func appBecameActive() {
        tlog("[uygulama] öne geldi")
        cameraController.renderer.refresh()   // arka planda bozulmuş olabilecek önizleme katmanı yeniden başlatılır
        isActive = true
        foreground.value = true
        syncDimming()
        journal.syncCloseGuard(releasingPasteHold: true)   // günlük yapıştırıldı sayılır: işaret kalkar, pano yalnız günlük olur
        starter.apply(enabled: settings.startEnabled, minutes: settings.startMinutes)
        session.recheckHardware()
        session.refreshRouteText()
        settingsModel.refreshFolderStatus()
        sourceSync.refresh()   // kaynak durumu yeniden yazılır (klasöre dosya konmuş olabilir); yükleme yapılmaz
    }
}
