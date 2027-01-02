import Foundation
import Combine

/// Ayarlar ekranındaki değerler. Modül 1: başlama saati, Gemini API anahtarı, 3 kestirme adı. Modül 6: tekrar boşluğu.
/// Anahtar Keychain'de, diğerleri UserDefaults'ta saklanır.
final class AppSettings: ObservableObject {
    enum Key {
        static let startEnabled = "v3.startEnabled"
        static let startMinutes = "v3.startMinutes"
        static let shortcutWifi = "v3.shortcut.wifi"
        static let shortcutCellular = "v3.shortcut.cellular"
        static let shortcutBluetooth = "v3.shortcut.bluetooth"
        static let shortcutReset = "v3.shortcut.reset"
        static let replayGap = "v3.replayGap"
        static let sendAudio = "v3.sendAudio"
        static let englishDictation = "v3.englishDictation"
        static let geminiVoice = "v3.geminiVoice"
        static let geminiProfiles = "v3.geminiProfiles"
        static let dimScreen = "v3.dimScreen"
        static let spokenWarnings = "v3.spokenWarnings"
        static let instantDetection = "v3.instantDetection"
        static let finishedExamFolder = "v4.finishedExamFolder"
        static let shortcutOutput = "v3.shortcutOutput"
        static let phoneVoice = "v3.phoneVoice"
        static let shortcutPresetApplied = "v3.shortcutPresetApplied"
        static let askMissingNumber = "v3.askMissingNumber"
        static let askNextQuestion = "v3.askNextQuestion"
        static let readAnswersAtEnd = "v3.readAnswersAtEnd"
        static let spokenProgress = "v3.spokenProgress"
        static let smartResume = "v3.smartResume"
        static let shortcutInternet = "v3.shortcut.internet"
        static let askCaptureKind = "v4.askCaptureKind"
        static let cameraCheckMinutes = "v4.cameraCheckMinutes"
        static let gapNarration = "v4.gapNarration"
        static let gapNarrationSeconds = "v4.gapNarrationSeconds"
        static let sectionsOn = "v4.sectionsOn"
        static let sectionQuestions = "v4.sectionQuestions"
        static let closeGuard = "v4.closeGuard"
        static let useSources = "v4.useSources"
        static let solveRules = "v4.solveRules"
        static let deepThinking = "v4.deepThinking"
        static let auditBestModel = "v4.auditBestModel"
        static let lastAnsweredModel = "v4.lastAnsweredModel"
        static let explanationRepeats = "v5.explanationRepeats"
        static let explainByVoice = "v5.explainByVoice"
        static let answerRate = "v5.answerRate"
        static let sentencePause = "v5.sentencePause"
        static let scheduledSection = "v5.scheduledSection"
        static let explanationWaitNotice = "v5.explanationWaitNotice"
    }

    /// Kullanıcının verdiği kestirme adları. Uygulama ilk açıldığında (bir kez) ilgili alanlara yazılır; sonra Ayarlar'dan silinip
    /// başka bir ad yazılabilir ya da boş bırakılabilir (bir daha geri yazılmaz).
    enum PresetShortcut {
        /// Sürüm 4: kamera Wi-Fi bağlantısını onaran kestirme (Wi-Fi'yi yenileyip kameranın ağına yeniden bağlanır)
        static let wifi = "Kamera Bağlantısını Onar"
        static let cellular = "Hücresel Veri"
        static let bluetooth = "Bluetooth"
        static let reset = "Sistemi Sıfırla"
        static let output = "Kulaklık Düzeltme"
        /// Sürüm 4: çekim bitince Wi-Fi'yi bırakıp hücresel veriyi açan kestirme. Kullanıcının telefonundaki "Hücresel Veri" kestirmesi
        /// (önce Wi-Fi'yi kapatır, sonra hücreseli açar) tam bu işi yapar; ayrı bir "Hücresele Geç" kestirmesi gerekmez.
        static let internet = "Hücresel Veri"
        /// Önceki sürümlerin yazdığı ad: telefonda böyle bir kestirme yoktu ("bulunamadı"); `moveInternetPresetOnce` bunu yenisiyle değiştirir
        static let legacyInternet = "Hücresele Geç"
        /// Sürüm 4: hücresel veriyi kesip kameranın Wi-Fi ağına bağlanan kestirme (`CameraSettings.cameraShortcutName`)
        static let camera = "Kameraya Geç"
    }

    /// Hazır kestirme adlarını yalnız bir kez yazar (uygulama başlarken çağrılır; ayarlar testlerde etkilenmesin diye `init` yazmaz)
    func applyShortcutPresetOnce() {
        guard !defaults.bool(forKey: Key.shortcutPresetApplied) else { return }
        defaults.set(true, forKey: Key.shortcutPresetApplied)
        wifiShortcut = PresetShortcut.wifi
        cellularShortcut = PresetShortcut.cellular
        bluetoothShortcut = PresetShortcut.bluetooth
        resetShortcut = PresetShortcut.reset
        outputShortcut = PresetShortcut.output
    }

    /// Sürüm 4 kestirme adları (V3'ten yükseltilen telefonda ön ayar bir kez daha yazılır; V4 anahtarı ayrıdır)
    func applyCameraPresetOnce(camera: CameraSettings) {
        guard !defaults.bool(forKey: "v4.shortcutPresetApplied") else { return }
        defaults.set(true, forKey: "v4.shortcutPresetApplied")
        if internetShortcut.trimmed.isEmpty { internetShortcut = PresetShortcut.internet }
        // V3'te "Wifi" internet için Wi-Fi açardı; V4'te bu adım kamera bağlantısını onarır: eski ön ayar yenisiyle değişir, kullanıcının kendi adına dokunulmaz
        if wifiShortcut.trimmed.isEmpty || wifiShortcut == "Wifi" { wifiShortcut = PresetShortcut.wifi }
        if camera.cameraShortcutName.trimmed.isEmpty { camera.cameraShortcutName = PresetShortcut.camera }
    }

    /// Eski ön ayar "Hücresele Geç" telefonlarda hiç yoktu (günlükte "kestirmesi bulunamadı"): kullanıcı kendi adını yazmadıysa
    /// internete dönüş kestirmesi bir kez "Hücresel Veri"ye çevrilir. Kullanıcının kendi yazdığı ada dokunulmaz.
    func moveInternetPresetOnce() {
        guard !defaults.bool(forKey: "v4.internetPresetMoved") else { return }
        defaults.set(true, forKey: "v4.internetPresetMoved")
        let current = internetShortcut.trimmed
        if current.isEmpty || current == PresetShortcut.legacyInternet { internetShortcut = PresetShortcut.internet }
    }

    /// Gemini profilleri yeni düzene bir kez çevrilir (kullanıcı kararı 2026-11-19: ücretli modeller, en iyisi en başta; 4. model ücretsiz ve orta halli).
    /// Ücretli anahtar ilk üç yuvaya kopyalanır (dosya bir kez yüklenir, üç model de görür). Ücretli anahtar kayıtlı değilse dokunulmaz ve bir sonraki
    /// açılışta yeniden bakılır. Sonrasında kullanıcı Ayarlar'dan dilediği gibi değiştirebilir.
    func applyPaidLineupOnce() {
        guard !defaults.bool(forKey: "v4.paidLineupApplied") else { return }
        guard let lineup = GeminiProfiles.paidLineup(profiles: geminiProfiles, keys: geminiKeys) else { return }
        defaults.set(true, forKey: "v4.paidLineupApplied")
        geminiProfiles = lineup.profiles
        geminiKeys = lineup.keys
    }

    /// Google'ın kaldırdığı modeller kayıtlı profillerde bir kez yenileriyle değiştirilir (kullanıcı kararı 2026-12-04; bkz. `GeminiProfiles.renewed`).
    /// Değişiklik olduysa öne, cevap verdiği bilinen model (3.8 Flash) alınır: yeni modellerin bu yükte ne kadar sürede cevap verdiği bilinmiyor,
    /// en üstteki yeni model önce denetçi olarak denenir (makul sürede cevap verirse kendiliğinden öne geçer). Sonrası kullanıcının: Ayarlar'dan değiştirebilir.
    func applyModelRenewalOnce() {
        guard !defaults.bool(forKey: "v4.modelsRenewed2026Dec") else { return }
        defaults.set(true, forKey: "v4.modelsRenewed2026Dec")
        guard let renewed = GeminiProfiles.renewed(geminiProfiles) else { return }
        geminiProfiles = renewed
        if let flash = renewed.first(where: { $0.model.trimmed.lowercased() == GeminiProfiles.keptFlash.model }) {
            lastAnsweredModel = "\(flash.name)|\(flash.model)"
        }
    }

    /// Dört sıradan altı sıraya geçiş, bir kez (kullanıcı isteği 2026-12-04: "6 sıralı olsun, anahtarlarımız ilgili yerlere yerleşsin"): kayıtlı
    /// ücretli anahtar ilk üç sıraya, ücretsiz anahtar son üç sıraya yazılır; modeller ve adlar varsayılan altılı düzene döner. Hiç anahtar yoksa
    /// (yeni kurulum) yapılacak bir şey yoktur: düzen zaten varsayılandır, anahtar girilince `applyPaidLineupOnce` yerleştirir.
    func applySixSlotsOnce() {
        guard !defaults.bool(forKey: "v4.sixSlotsApplied") else { return }
        defaults.set(true, forKey: "v4.sixSlotsApplied")
        guard let lineup = GeminiProfiles.sixLineup(profiles: geminiProfiles, keys: geminiKeys) else { return }
        geminiProfiles = lineup.profiles
        geminiKeys = lineup.keys
    }

    /// Ortak anahtar (Ayarlar'daki "Ücretli anahtar" / "Ücretsiz anahtar" alanı): o türdeki profillerin ilk dolu anahtarı
    func sharedKey(free: Bool) -> String {
        for (i, profile) in geminiProfiles.enumerated() where profile.free == free && i < geminiKeys.count && !geminiKeys[i].trimmed.isEmpty {
            return geminiKeys[i]
        }
        return ""
    }

    /// Ortak anahtarı o türdeki (ücretli / ücretsiz) profillerin HEPSİNE yazar: aynı anahtar tek tek yapıştırılmasın (kullanıcı isteği 2026-12-04)
    func setSharedKey(_ key: String, free: Bool) {
        var keys = geminiKeys
        for (i, profile) in geminiProfiles.enumerated() where profile.free == free && i < keys.count { keys[i] = key }
        if keys != geminiKeys { geminiKeys = keys }
    }

    /// Tekrar modunda iki cevap arasındaki boşluk (sn): Ayarlar'daki kaydırıcının aralığı
    static let replayGapRange: ClosedRange<Double> = 0...10
    static let defaultReplayGap: Double = 3
    static let defaultCameraCheckMinutes = 5
    static let cameraCheckMinutesRange = 1...60
    /// Boşluk bilgisi: program sessiz bir işle meşgulken kaç saniyede bir kısa bilgi verir (5...30; varsayılan 10)
    static let gapNarrationRange = 5...30
    static let defaultGapNarrationSeconds = 10
    static let defaultStartMinutes = 9 * 60

    private let defaults: UserDefaults

    /// Zamanlı başlatma açık mı (kapalıyken saat dikkate alınmaz)
    @Published var startEnabled: Bool {
        didSet { defaults.set(startEnabled, forKey: Key.startEnabled) }
    }

    /// Başlama saati: gece yarısından beri geçen dakika (0...1439)
    @Published var startMinutes: Int {
        didSet {
            let fixed = AppSettings.clampMinutes(startMinutes)
            if fixed != startMinutes { startMinutes = fixed; return }
            defaults.set(startMinutes, forKey: Key.startMinutes)
        }
    }

    @Published var wifiShortcut: String {
        didSet { defaults.set(wifiShortcut, forKey: Key.shortcutWifi) }
    }

    @Published var cellularShortcut: String {
        didSet { defaults.set(cellularShortcut, forKey: Key.shortcutCellular) }
    }

    @Published var bluetoothShortcut: String {
        didSet { defaults.set(bluetoothShortcut, forKey: Key.shortcutBluetooth) }
    }

    @Published var resetShortcut: String {
        didSet { defaults.set(resetShortcut, forKey: Key.shortcutReset) }
    }

    /// Sürüm 4: çekimden sonra Wi-Fi'yi bırakıp hücresel veriyi açan kestirme ("Hücresele Geç"). Kamera kestirmesi `CameraSettings.cameraShortcutName`.
    @Published var internetShortcut: String {
        didSet { defaults.set(internetShortcut, forKey: Key.shortcutInternet) }
    }

    /// Soruların programa geliş yolu. Program yalnız görüntülü sınavı bilir (kullanıcı kararı 2026-11-19: sesli ve hibrit sınav kaldırıldı): değer
    /// uygulamada hep `.camera`dır, kaydedilmez, ekranda ve sesli komutlarda değiştirilemez. Öteki değerleri yalnız sınamalar verir (ortak soru
    /// çekirdeği onlarla sınanır).
    @Published var examType: ExamType = .camera

    /// Kamera kullanılıyor mu (uygulamada hep doğru). Sınamalar için: kapatmak sesle okunan soru çekirdeğini, açmak kamera sorusunu dener.
    var askCamera: Bool {
        get { return examType.usesCamera }
        set { examType = newValue ? (examType.usesCamera ? examType : .hybrid) : .voice }
    }

    /// Sürüm 4: kamera "evet" denince "soru mu, ortak paragraf mı çekeceksiniz?" diye sorulsun (kapalıyken her çekim soru sayılır)
    @Published var askCaptureKind: Bool {
        didSet { defaults.set(askCaptureKind, forKey: Key.askCaptureKind) }
    }

    /// Kameraya 5 denemede ulaşılamayınca sesle devam edilir ve kamera kaç dakikada bir yeniden kontrol edilir (1...60; varsayılan 5)
    @Published var cameraCheckMinutes: Int {
        didSet {
            let fixed = AppSettings.clampCameraCheckMinutes(cameraCheckMinutes)
            if fixed != cameraCheckMinutes { cameraCheckMinutes = fixed; return }
            defaults.set(cameraCheckMinutes, forKey: Key.cameraCheckMinutes)
        }
    }

    /// Boşluk bilgisi: program sessiz bir işle meşgulken (sistem kontrolü, kameraya / internete geçiş, onarım) ve dinlerken uzun süre ses
    /// çıkmadığında kısa bir cümleyle durumu söyler; kullanıcı "hat mı düştü" diye tedirgin olmaz.
    @Published var gapNarration: Bool {
        didSet { defaults.set(gapNarration, forKey: Key.gapNarration) }
    }

    /// Meşgulken kaç saniyede bir bilgi verilir (5...30). Dinlerken "Dinliyorum" bunun üç katı aralıkla söylenir.
    @Published var gapNarrationSeconds: Int {
        didSet {
            let fixed = AppSettings.clampGapNarrationSeconds(gapNarrationSeconds)
            if fixed != gapNarrationSeconds { gapNarrationSeconds = fixed; return }
            defaults.set(gapNarrationSeconds, forKey: Key.gapNarrationSeconds)
        }
    }

    /// Sürüm 4: sınavın bölümleri. En çok `sectionSlots` bölüm; her biri etkin olabilir ve soru sayısı girilir (0: sayı girilmemiş). Etkin bölümler
    /// sırayla çalışır ("1. bölüme başlıyorum"); hiçbiri etkin değilse sınav tek parçadır (eski davranış).
    @Published var sectionsOn: [Bool] {
        didSet { defaults.set(sectionsOn, forKey: Key.sectionsOn) }
    }
    @Published var sectionQuestions: [Int] {
        didSet { defaults.set(sectionQuestions, forKey: Key.sectionQuestions) }
    }

    /// İsteğe bağlı: "Oynatma Hedefini Ayarla → Bluetooth kulaklık" kestirmesi. Ses iPhone'a düşünce çıkışı kulaklığa alır (Bluetooth'u kapatıp açmaz)
    @Published var outputShortcut: String {
        didSet { defaults.set(outputShortcut, forKey: Key.shortcutOutput) }
    }

    /// Tekrar modunda iki cevap arasında beklenecek saniye (0...10)
    @Published var replayGap: Double {
        didSet {
            let fixed = AppSettings.clampGap(replayGap)
            if fixed != replayGap { replayGap = fixed; return }
            defaults.set(replayGap, forKey: Key.replayGap)
        }
    }

    /// Soru sesi de Gemini'ye gönderilsin mi (dikte metniyle birlikte; ses asıl kaynak olur)
    @Published var sendAudio: Bool {
        didSet { defaults.set(sendAudio, forKey: Key.sendAudio) }
    }

    /// İngilizce yardımcı dikte: aynı ses bir de İngilizce tanıyıcıdan geçirilip Gemini'ye ikinci metin olarak gönderilir
    @Published var englishDictation: Bool {
        didSet { defaults.set(englishDictation, forKey: Key.englishDictation) }
    }

    /// Cevaplar Gemini'nin ses modeliyle mi okunsun (kapalıysa telefonun sesi)
    @Published var geminiVoice: Bool {
        didSet { defaults.set(geminiVoice, forKey: Key.geminiVoice) }
    }

    /// Ekrana yazılan uyarılar kulaklıktan da söylensin mi (internet koptu, mikrofon yok, şarj azaldı…)
    @Published var spokenWarnings: Bool {
        didSet { defaults.set(spokenWarnings, forKey: Key.spokenWarnings) }
    }

    /// TAMAMLANAN son sınavın klasör adı (soru sayısına ulaşılıp cevaplar baştan okunarak kapanan sınav). "Başlat" bu sınava devam etmez, yeni sınav açar;
    /// başka her kapanan sınav kaldığı yerden sürer (bkz. `AutoStart.startsNewExam`). Ayarlarda görünmez.
    var finishedExamFolder: String {
        get { return defaults.string(forKey: Key.finishedExamFolder) ?? "" }
        set { defaults.set(newValue, forKey: Key.finishedExamFolder) }
    }


    /// Anında tespit: mikrofon ve internet için yarım saniyelik nabız; kopmayı bildirim beklemeden yakalar ve hemen onarır
    @Published var instantDetection: Bool {
        didSet { defaults.set(instantDetection, forKey: Key.instantDetection) }
    }

    /// Soru numarası okunmadıysa program numarayı sorsun mu ("Lütfen okuduğunuz sorunun numarasını söyleyin"); kapalıyken sıradaki numara verilir
    @Published var askMissingNumber: Bool {
        didSet { defaults.set(askMissingNumber, forKey: Key.askMissingNumber) }
    }

    /// Cevap kulaklıktan okunup bitince program "Lütfen sonraki soruyu okuyun" der, sonra dinlemeye geçer
    @Published var askNextQuestion: Bool {
        didSet { defaults.set(askNextQuestion, forKey: Key.askNextQuestion) }
    }

    /// Sesle "Testi bitir" onaylanınca kaydedilen cevaplar kulaklıktan sırayla okunur (Modül 6 tekrarı kendiliğinden başlar)
    @Published var readAnswersAtEnd: Bool {
        didSet { defaults.set(readAnswersAtEnd, forKey: Key.readAnswersAtEnd) }
    }

    /// Soru Gemini'ye gidince "soru başarıyla alınıp gönderildi, cevap bekleniyor" denir; cevap uzun sürerse arada "cevap bekleniyor" denir
    @Published var spokenProgress: Bool {
        didSet { defaults.set(spokenProgress, forKey: Key.spokenProgress) }
    }

    /// Onarımdan sonra akıllı devam: soru Gemini'ye gitmişken kesinti olduysa "sorunuz yarım kaldıysa tekrar okuyunuz" denir; okuma yarıda
    /// kesildiyse en son cümle tekrarlanır ve devam edilen metin öncekiyle birleştirilir (kapalıyken eldeki yarım metin silinir)
    @Published var smartResume: Bool {
        didSet { defaults.set(smartResume, forKey: Key.smartResume) }
    }

    /// Kapanma engeli (varsayılan açık): açıkken program yalnız "Programı kapat" düğmesiyle kapanır, başka her kapanmayı (kaydırma, çökme) Kestirmeler
    /// otomasyonu geri açar. Kapalıyken pano işareti hep yerinde tutulur, otomasyon hiçbir kapanmada geri açmaz (kullanıcı kararı 2026-11-17)
    @Published var closeGuard: Bool {
        didSet { defaults.set(closeGuard, forKey: Key.closeGuard) }
    }

    /// Pano işaretini kullan (varsayılan açık: eski otomasyon panoya bakar). Kestirmeler'deki otomasyon "Yeniden açılsın mı" eylemiyle yeniden
    /// kurulduktan sonra kapatılır: program panoya hiçbir şey yazmaz (kullanıcı isteği 2026-11-19: işaret kopyalanan metnin yerine yapıştırılıyordu).
    /// Anahtar `ClipboardFlag.usesClipboardKey` ile aynıdır: pano katmanı ayarı doğrudan okur.
    @Published var clipboardMarker: Bool {
        didSet { defaults.set(clipboardMarker, forKey: ClipboardFlag.usesClipboardKey) }
    }

    /// Soruları verilen kaynaklara göre cevapla (kullanıcı isteği 2026-11-20; varsayılan kapalı): açıkken kayıt klasörünün içindeki "Kaynaklar"
    /// klasörüne konan belgeler Gemini'nin dosya arama deposuna yüklenir ve sorular onlara göre cevaplanır (bkz. `SourceSync`). Kapalıyken program
    /// eskisi gibi çalışır: klasöre, depoya ve isteklere dokunulmaz.
    @Published var useSources: Bool {
        didSet { defaults.set(useSources, forKey: Key.useSources) }
    }

    /// Çözüm kuralları (kullanıcı isteği 2026-11-25; varsayılan açık): her istekte Gemini'ye çözüm kuralları da gider (genel dikkat, sayısal,
    /// Türkçe ve sözel, İngilizce, açıköğretim alan dersleri). Cevap süresini uzatmaz. Kapalıyken sistem komutu önceki sürümdeki gibidir.
    @Published var solveRules: Bool {
        didSet { defaults.set(solveRules, forKey: Key.solveRules) }
    }

    /// Yüksek düşünme düzeyi (varsayılan KAPALI; kullanıcı bildirimi 2026-11-26): sayfa taramasında Gemini'den en yüksek düşünme düzeyi istenir ve
    /// model başına bekleme uzar. İlk sürümde çözüm kurallarıyla tek seçenekti ve açık geliyordu; gerçek kullanımda kamera taramalarında (tek
    /// istekte onlarca kare) Gemini'den cevap gelmedi, seçenek kapatılınca geldi. O yüzden ayrı ve kapalı: isteyen dener.
    @Published var deepThinking: Bool {
        didSet { defaults.set(deepThinking, forKey: Key.deepThinking) }
    }

    /// En iyi model denetçi olsun (varsayılan AÇIK; kullanıcı kararı 2026-12-04): tarama, en son cevap veren (hızlı) modelle birlikte ondan üst
    /// sıradaki en iyi modele de gider. Hızlı modelin cevabı beklemeden okunur; en iyi modelin cevabı sonradan gelirse farklı cevaplar düzeltilir.
    /// Açıkken her tarama iki kez ücretlenir. Kapalıyken yalnız "en son cevap veren model ilk denenir" kuralı çalışır.
    @Published var auditBestModel: Bool {
        didSet { defaults.set(auditBestModel, forKey: Key.auditBestModel) }
    }

    /// Geniş açıklama (kullanıcı isteği 2027-01-01): açıklama kulaklıktan kaç kez okunsun (1...5; varsayılan 1)
    @Published var explanationRepeats: Int {
        didSet {
            let fixed = AppSettings.clampExplanationRepeats(explanationRepeats)
            if fixed != explanationRepeats { explanationRepeats = fixed; return }
            defaults.set(explanationRepeats, forKey: Key.explanationRepeats)
        }
    }

    /// Geniş açıklamada soru, iPhone'un Lightning girişine takılı kablosuz yaka mikrofonundan sesle de sorulabilsin (varsayılan KAPALI). Açıkken
    /// ana ekranda "Yaka mikrofonuyla sor ve açıkla" düğmesi görünür. Çoktan seçmeli sınav bundan etkilenmez: orada giriş kulaklığın mikrofonudur.
    @Published var explainByVoice: Bool {
        didSet { defaults.set(explainByVoice, forKey: Key.explainByVoice) }
    }

    static let explanationRepeatsRange = 1...5

    /// Geniş açıklamada cümleler arası bekleme, saniye (kullanıcı isteği 2027-01-01; 0 = bekleme yok, varsayılan). 0'dan büyükse açıklama cümle cümle
    /// okunur ve her cümleden sonra bu kadar beklenir.
    @Published var sentencePause: Double {
        didSet {
            let fixed = AppSettings.clampSentencePause(sentencePause)
            if fixed != sentencePause { sentencePause = fixed; return }
            defaults.set(sentencePause, forKey: Key.sentencePause)
        }
    }

    static let sentencePauseRange: ClosedRange<Double> = 0...10
    static let sentencePauseStep = 0.5

    /// 0…10 sn, yarım saniyelik adımlarla
    static func clampSentencePause(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        let bounded = min(max(seconds, sentencePauseRange.lowerBound), sentencePauseRange.upperBound)
        return (bounded / sentencePauseStep).rounded() * sentencePauseStep
    }

    /// Cevap okuma hızı, yüzde (kullanıcı isteği 2027-01-01; bkz. `AnswerRate`): %100 olağan (önceki sürümler), %10 aşırı yavaş, %200 çok hızlı.
    /// Gemini'den gelen sınav cevaplarına, cevap tekrarına ve geniş açıklamaya uygulanır; programın duyuruları olağan hızda kalır.
    @Published var answerRatePercent: Int {
        didSet {
            let fixed = AnswerRate.clamp(answerRatePercent)
            if fixed != answerRatePercent { answerRatePercent = fixed; return }
            defaults.set(answerRatePercent, forKey: Key.answerRate)
        }
    }

    /// Zamanlama gelince açılacak bölüm (kullanıcı isteği 2027-01-02): sınav (varsayılan, önceki sürümler) ya da yaka mikrofonuyla açıklama.
    /// Açıklama seçiliyse saat gelince (seslikontrol://basla, uygulama içi saat ya da bildirim) program kendiliğinden soruyu beklemeye geçer.
    @Published var scheduledSection: ScheduledSection {
        didSet { defaults.set(scheduledSection.rawValue, forKey: Key.scheduledSection) }
    }

    /// Geniş açıklamada Gemini beklenirken "Cevap bekleniyor" bu aralıkla söylenir, saniye (kullanıcı isteği 2027-01-02; 0 = söylenmez).
    @Published var explanationWaitNotice: Int {
        didSet {
            let fixed = AppSettings.clampWaitNotice(explanationWaitNotice)
            if fixed != explanationWaitNotice { explanationWaitNotice = fixed; return }
            defaults.set(explanationWaitNotice, forKey: Key.explanationWaitNotice)
        }
    }

    static let waitNoticeRange = 0...60
    static let waitNoticeStep = 5
    static let waitNoticeDefault = 10

    /// 0 (kapalı) ya da 5…60 sn, beşer saniyelik adımlarla
    static func clampWaitNotice(_ seconds: Int) -> Int {
        let bounded = min(max(seconds, waitNoticeRange.lowerBound), waitNoticeRange.upperBound)
        return Int((Double(bounded) / Double(waitNoticeStep)).rounded()) * waitNoticeStep
    }

    static func clampExplanationRepeats(_ count: Int) -> Int {
        return min(max(count, explanationRepeatsRange.lowerBound), explanationRepeatsRange.upperBound)
    }

    /// Dosya yolunda en son cevap veren Gemini profili (ad ve model; anahtar yazılmaz): sıradaki taramada ilk o denenir, uygulama yeniden açılınca
    /// da hatırlanır (bkz. `GeminiAnswerService.fileOrder`)
    var lastAnsweredModel: String? {
        get { return defaults.string(forKey: Key.lastAnsweredModel) }
        set { defaults.set(newValue, forKey: Key.lastAnsweredModel) }
    }

    /// Test sürerken (kırmızı uyarı yokken) ekran pil için kısılsın mı
    @Published var dimScreen: Bool {
        didSet { defaults.set(dimScreen, forKey: Key.dimScreen) }
    }

    /// Telefonun kısa anons / yedek sesi: boşsa "Otomatik" (kurulu en kaliteli Türkçe ses), değilse seçilen sesin kimliği
    @Published var phoneVoiceID: String {
        didSet { defaults.set(phoneVoiceID, forKey: Key.phoneVoice) }
    }

    /// Gemini model profilleri (ad, model, ücretsiz mi); anahtarları `geminiKeys` içinde, Keychain'de
    @Published var geminiProfiles: [GeminiProfile] {
        didSet { defaults.set(try? JSONEncoder().encode(geminiProfiles), forKey: Key.geminiProfiles) }
    }

    /// Profillerin API anahtarları (Keychain: geminiKeyV3, geminiKeyV3_2 … _6); yalnız bu telefonda saklanır
    @Published var geminiKeys: [String] {
        didSet {
            for (i, key) in geminiKeys.enumerated() {
                Keychain.set(key.trimmed, for: GeminiProfiles.keychainName(slot: i + 1))
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        startEnabled = defaults.bool(forKey: Key.startEnabled)
        startMinutes = AppSettings.clampMinutes(defaults.object(forKey: Key.startMinutes) as? Int ?? AppSettings.defaultStartMinutes)
        wifiShortcut = defaults.string(forKey: Key.shortcutWifi) ?? ""
        cellularShortcut = defaults.string(forKey: Key.shortcutCellular) ?? ""
        bluetoothShortcut = defaults.string(forKey: Key.shortcutBluetooth) ?? ""
        resetShortcut = defaults.string(forKey: Key.shortcutReset) ?? ""
        internetShortcut = defaults.string(forKey: Key.shortcutInternet) ?? ""
        askCaptureKind = defaults.object(forKey: Key.askCaptureKind) as? Bool ?? true
        cameraCheckMinutes = AppSettings.clampCameraCheckMinutes(defaults.object(forKey: Key.cameraCheckMinutes) as? Int ?? AppSettings.defaultCameraCheckMinutes)
        sectionsOn = AppSettings.fitted(defaults.array(forKey: Key.sectionsOn) as? [Bool] ?? [], fill: false)
        sectionQuestions = AppSettings.fitted((defaults.array(forKey: Key.sectionQuestions) as? [Int] ?? []).map(AppSettings.clampQuestions), fill: 0)
        outputShortcut = defaults.string(forKey: Key.shortcutOutput) ?? ""
        replayGap = AppSettings.clampGap(defaults.object(forKey: Key.replayGap) as? Double ?? AppSettings.defaultReplayGap)
        sendAudio = defaults.object(forKey: Key.sendAudio) as? Bool ?? true
        englishDictation = defaults.object(forKey: Key.englishDictation) as? Bool ?? true
        geminiVoice = defaults.object(forKey: Key.geminiVoice) as? Bool ?? true
        askMissingNumber = defaults.object(forKey: Key.askMissingNumber) as? Bool ?? true
        askNextQuestion = defaults.object(forKey: Key.askNextQuestion) as? Bool ?? true
        readAnswersAtEnd = defaults.object(forKey: Key.readAnswersAtEnd) as? Bool ?? true
        spokenProgress = defaults.object(forKey: Key.spokenProgress) as? Bool ?? true
        gapNarration = defaults.object(forKey: Key.gapNarration) as? Bool ?? true
        gapNarrationSeconds = AppSettings.clampGapNarrationSeconds(defaults.object(forKey: Key.gapNarrationSeconds) as? Int ?? AppSettings.defaultGapNarrationSeconds)
        smartResume = defaults.object(forKey: Key.smartResume) as? Bool ?? true
        dimScreen = defaults.object(forKey: Key.dimScreen) as? Bool ?? false
        closeGuard = defaults.object(forKey: Key.closeGuard) as? Bool ?? true
        useSources = defaults.object(forKey: Key.useSources) as? Bool ?? false
        solveRules = defaults.object(forKey: Key.solveRules) as? Bool ?? true
        deepThinking = defaults.object(forKey: Key.deepThinking) as? Bool ?? false
        auditBestModel = defaults.object(forKey: Key.auditBestModel) as? Bool ?? true
        explanationRepeats = AppSettings.clampExplanationRepeats(defaults.object(forKey: Key.explanationRepeats) as? Int ?? 1)
        explainByVoice = defaults.object(forKey: Key.explainByVoice) as? Bool ?? false
        answerRatePercent = AnswerRate.clamp(defaults.object(forKey: Key.answerRate) as? Int ?? AnswerRate.normal)
        sentencePause = AppSettings.clampSentencePause(defaults.object(forKey: Key.sentencePause) as? Double ?? 0)
        scheduledSection = ScheduledSection(rawValue: defaults.string(forKey: Key.scheduledSection) ?? "") ?? .exam
        explanationWaitNotice = AppSettings.clampWaitNotice(defaults.object(forKey: Key.explanationWaitNotice) as? Int ?? AppSettings.waitNoticeDefault)
        clipboardMarker = defaults.object(forKey: ClipboardFlag.usesClipboardKey) as? Bool ?? true
        spokenWarnings = defaults.object(forKey: Key.spokenWarnings) as? Bool ?? true
        instantDetection = defaults.object(forKey: Key.instantDetection) as? Bool ?? true
        phoneVoiceID = defaults.string(forKey: Key.phoneVoice) ?? ""
        let saved = defaults.data(forKey: Key.geminiProfiles).flatMap { try? JSONDecoder().decode([GeminiProfile].self, from: $0) }
        geminiProfiles = GeminiProfiles.migrated(saved ?? [])
        geminiKeys = (1...GeminiProfiles.slotCount).map { Keychain.get(GeminiProfiles.keychainName(slot: $0)) ?? "" }
    }

    // MARK: Yardımcılar

    static func clampMinutes(_ minutes: Int) -> Int {
        return min(max(minutes, 0), 24 * 60 - 1)
    }

    // MARK: Bölümler

    static let sectionSlots = 4
    /// Hiçbir sınavda 100'den fazla soru yoktur
    static let sectionQuestionRange = 0...100

    static func clampQuestions(_ count: Int) -> Int {
        return min(max(count, sectionQuestionRange.lowerBound), sectionQuestionRange.upperBound)
    }

    /// Dizi tam `sectionSlots` uzunlukta olsun (eksik kalanlar `fill` ile tamamlanır, fazlalar atılır)
    static func fitted<T>(_ values: [T], fill: T) -> [T] {
        return (0..<sectionSlots).map { $0 < values.count ? values[$0] : fill }
    }

    /// Etkin bölümler, sırayla, soru sayılarıyla (0: sayı girilmemiş). Boşsa sınav bölümsüzdür.
    var sectionPlan: [Int] {
        return (0..<AppSettings.sectionSlots).compactMap { index -> Int? in
            guard index < sectionsOn.count, sectionsOn[index] else { return nil }
            return index < sectionQuestions.count ? AppSettings.clampQuestions(sectionQuestions[index]) : 0
        }
    }

    func setSection(_ index: Int, on: Bool) {
        guard sectionsOn.indices.contains(index) else { return }
        sectionsOn[index] = on
    }

    func setSectionQuestions(_ index: Int, _ count: Int) {
        guard sectionQuestions.indices.contains(index) else { return }
        sectionQuestions[index] = AppSettings.clampQuestions(count)
    }

    static func clampCameraCheckMinutes(_ minutes: Int) -> Int {
        return min(max(minutes, cameraCheckMinutesRange.lowerBound), cameraCheckMinutesRange.upperBound)
    }

    static func clampGapNarrationSeconds(_ seconds: Int) -> Int {
        return min(max(seconds, gapNarrationRange.lowerBound), gapNarrationRange.upperBound)
    }

    static func clampGap(_ seconds: Double) -> Double {
        return min(max(seconds, replayGapRange.lowerBound), replayGapRange.upperBound)
    }

    /// DatePicker için: başlama saati bugünün bir saati olarak
    var startTime: Date {
        get {
            return Calendar.current.date(bySettingHour: startMinutes / 60, minute: startMinutes % 60, second: 0, of: Date()) ?? Date()
        }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            startMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }

    /// Profili bir yukarı (-1) ya da aşağı (+1) taşır: ad, model, anahtar türü ve anahtarı birlikte gider; sıra kalıcıdır ve zincir bu sırayla sorar.
    /// Taşınamazsa (en üst / en alt) false döner ve hiçbir şey değişmez.
    @discardableResult
    func moveGeminiProfile(at index: Int, by offset: Int) -> Bool {
        guard GeminiProfiles.canMove(index, by: offset),
              geminiProfiles.count == GeminiProfiles.slotCount, geminiKeys.count == GeminiProfiles.slotCount else { return false }
        var profiles = geminiProfiles
        var keys = geminiKeys
        profiles.swapAt(index, index + offset)
        keys.swapAt(index, index + offset)
        geminiKeys = keys
        geminiProfiles = profiles
        return true
    }

    /// Zincirin gördüğü profiller (anahtarlarıyla, yuva sırasıyla)
    func geminiProfileInfos() -> [GeminiProfileInfo] {
        return geminiProfiles.enumerated().map { i, p in
            GeminiProfileInfo(slot: i + 1, name: GeminiProfiles.displayName(p, slot: i + 1), model: p.model.trimmed,
                              key: i < geminiKeys.count ? geminiKeys[i].trimmed : "", free: p.free)
        }
    }

    /// Anahtarı ve modeli dolu profiller; soru bunların sırasıyla sorulur
    var usableGeminiProfiles: [GeminiProfileInfo] {
        return GeminiProfiles.usable(geminiProfileInfos())
    }

    /// Bağlantı yoklamaları için anahtar: ilk kullanılabilir profilinki (yoksa boş)
    var primaryKey: String {
        return usableGeminiProfiles.first?.key ?? ""
    }

    /// Adımın kestirme adı (boşluklar kırpılmış; boşsa o adım kapalıdır)
    func shortcutName(for step: RecoveryStep) -> String {
        switch step {
        case .wifi: return wifiShortcut.trimmed
        case .cellular: return cellularShortcut.trimmed
        case .bluetooth: return bluetoothShortcut.trimmed
        case .reset: return resetShortcut.trimmed
        }
    }
}
