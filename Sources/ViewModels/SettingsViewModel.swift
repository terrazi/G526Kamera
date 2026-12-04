import Foundation
import Combine
import UIKit

/// "Anahtarı dene" sonucu
struct KeyTestResult: Equatable {
    var ok: Bool
    var text: String
}

/// Ayarlar ekranının ViewModel'i: her profilin anahtarını yapıştır / dene, kayıt klasörünü seç, kestirmeleri dene
@MainActor
final class SettingsViewModel: ObservableObject {
    /// Profil numarası (1…4) → son "Anahtarı dene" / yapıştırma sonucu
    @Published var keyResults: [Int: KeyTestResult] = [:]
    /// Ortak anahtar alanlarının (false: ücretli, true: ücretsiz) yapıştırma sonucu
    @Published var sharedKeyResults: [Bool: KeyTestResult] = [:]
    /// Şu an denenen profil (0 = yok)
    @Published var testingKeySlot = 0
    @Published var shortcutResults: [RecoveryStep: String] = [:]
    @Published var runningShortcut: RecoveryStep?
    @Published var outputShortcutResult = ""
    /// Sürüm 4: kamera ve internet geçiş kestirmelerinin deneme sonucu (anahtar: "camera" / "internet") ve şu an çalışan
    @Published var namedShortcutResults: [String: String] = [:]
    @Published var runningNamedShortcut: String?
    @Published var testingOutputShortcut = false
    /// Profil numarası → anahtarın gördüğü, metin üretebilen modeller ("Modelleri listele")
    @Published var modelLists: [Int: [String]] = [:]
    /// Şu an modelleri listelenen profil (0 = yok)
    @Published var listingModelsSlot = 0
    @Published var folderStatus = ""
    /// "Ekranı kıs" açıkken ekranın şu an kısılıp kısılmadığı ve nedeni (boşsa ayar kapalı)
    @Published var dimStatus = ""
    @Published var folderMessage = ""
    /// Kaynaklar (Ayarlar > Gemini): durum satırları, süren senkronun adımı, senkron sürüyor mu ve son senkronun raporu
    @Published var sourceLines: [String] = []
    @Published var sourceProgress = ""
    @Published var sourceBusy = false
    @Published var sourceReport: [String] = []

    let settings: AppSettings
    let folder: FolderStore
    private let shortcuts: ShortcutRunning
    /// Oturum sürerken klasör değiştirilemez (yazılmakta olan dosyaların yeri değişmesin)
    private let sessionActive: () -> Bool
    /// Kaynakları senkronize eden bileşen (ekran görüntüsü ve eski sınamalarda yok)
    private let sources: SourceSync?
    private var sourceLinks = Set<AnyCancellable>()

    init(settings: AppSettings, shortcuts: ShortcutRunning, folder: FolderStore = FolderStore(),
         sessionActive: @escaping () -> Bool = { false }, sources: SourceSync? = nil) {
        self.settings = settings
        self.shortcuts = shortcuts
        self.folder = folder
        self.sessionActive = sessionActive
        self.sources = sources
        folderStatus = folder.statusText()
        if let sources = sources {
            sources.$lines.sink { [weak self] in self?.sourceLines = $0 }.store(in: &sourceLinks)
            sources.$progress.sink { [weak self] in self?.sourceProgress = $0 }.store(in: &sourceLinks)
            sources.$busy.sink { [weak self] in self?.sourceBusy = $0 }.store(in: &sourceLinks)
            sources.$report.sink { [weak self] in self?.sourceReport = $0 }.store(in: &sourceLinks)
        }
    }

    // MARK: Kaynaklar

    /// Ayarlar ekranı açılınca kaynak durumu yeniden okunur (klasöre dosya konmuş olabilir)
    func refreshSources() {
        sources?.refresh()
    }

    /// "Dosyaları senkronize et" düğmesi: klasörün son hâli Gemini deposuna işlenir, bitince rapor yazılır
    func syncSources() {
        sources?.syncNow()
    }

    // MARK: Gemini anahtarları

    /// Profili bir yukarı (-1) ya da aşağı (+1) taşır; deneme sonuçları ve model listesi profille birlikte gider. Deneme sürerken taşınmaz.
    func moveProfile(slot: Int, by offset: Int) {
        guard testingKeySlot == 0, listingModelsSlot == 0, settings.moveGeminiProfile(at: slot - 1, by: offset) else { return }
        let other = slot + offset
        let results = (keyResults[slot], keyResults[other])
        keyResults[slot] = results.1
        keyResults[other] = results.0
        let lists = (modelLists[slot], modelLists[other])
        modelLists[slot] = lists.1
        modelLists[other] = lists.0
    }

    /// Ortak anahtar alanının "Yapıştır" düğmesi: panodaki anahtar o türdeki (ücretli / ücretsiz) profillerin hepsine yazılır
    func pasteSharedKey(free: Bool) {
        guard let key = GeminiKey.cleanedKey(fromClipboard: UIPasteboard.general.string) else {
            sharedKeyResults[free] = KeyTestResult(ok: false, text: "Panoda anahtar bulunamadı.")
            return
        }
        settings.setSharedKey(key, free: free)
        let problem = GeminiKey.keyShapeProblem(key)
        let count = settings.geminiProfiles.filter { $0.free == free }.count
        sharedKeyResults[free] = KeyTestResult(ok: problem == nil, text: problem ?? "Yapıştırıldı: \(count) profile yazıldı.")
    }

    func pasteKey(slot: Int) {
        guard (1...GeminiProfiles.slotCount).contains(slot) else { return }
        guard let key = GeminiKey.cleanedKey(fromClipboard: UIPasteboard.general.string) else {
            keyResults[slot] = KeyTestResult(ok: false, text: "Panoda anahtar bulunamadı.")
            return
        }
        settings.geminiKeys[slot - 1] = key
        let problem = GeminiKey.keyShapeProblem(key)
        keyResults[slot] = KeyTestResult(ok: problem == nil, text: problem ?? "Yapıştırıldı. “Anahtarı dene” ile sınayın.")
    }

    func testKey(slot: Int) async {
        guard let profile = settings.geminiProfileInfos().first(where: { $0.slot == slot }) else { return }
        guard !profile.key.isEmpty else {
            keyResults[slot] = KeyTestResult(ok: false, text: Say.noKeyShort)
            return
        }
        guard !profile.model.isEmpty else {
            keyResults[slot] = KeyTestResult(ok: false, text: "Önce model adını yazın.")
            return
        }
        testingKeySlot = slot
        keyResults[slot] = KeyTestResult(ok: true, text: "Google'a soruluyor…")
        defer { testingKeySlot = 0 }
        let client = GeminiClient(key: { profile.key }, model: { profile.model })
        let header = await client.probeKey(model: profile.model, key: profile.key, viaQuery: false)
        var query: KeyProbe?
        if GeminiKey.isKeyRejection(header) { query = await client.probeKey(model: profile.model, key: profile.key, viaQuery: true) }
        let result = GeminiKey.keyProbeText(model: profile.model, key: profile.key, header: header, query: query)
        keyResults[slot] = KeyTestResult(ok: result.ok, text: result.text)
    }

    /// Anahtarın görebildiği modelleri Google'dan getirir; yanlış yazılmış model adı böylece seçilerek düzeltilir
    func listModels(slot: Int) async {
        guard let profile = settings.geminiProfileInfos().first(where: { $0.slot == slot }), !profile.key.isEmpty else {
            keyResults[slot] = KeyTestResult(ok: false, text: Say.noKeyShort)
            return
        }
        listingModelsSlot = slot
        defer { listingModelsSlot = 0 }
        keyResults[slot] = KeyTestResult(ok: true, text: "Modeller Google'a soruluyor…")
        let client = GeminiClient(key: { profile.key }, model: { profile.model })
        do {
            let names = try await client.listModels()
            modelLists[slot] = names
            keyResults[slot] = names.isEmpty
                ? KeyTestResult(ok: false, text: "Bu anahtarın görebildiği, metin üretebilen model bulunamadı.")
                : KeyTestResult(ok: true, text: "\(names.count) model bulundu. “Model seç”ten birini seçin.")
        } catch let error as GeminiError {
            keyResults[slot] = KeyTestResult(ok: false, text: error.message)
        } catch {
            keyResults[slot] = KeyTestResult(ok: false, text: error.localizedDescription)
        }
    }

    func chooseModel(_ name: String, slot: Int) {
        guard (1...GeminiProfiles.slotCount).contains(slot) else { return }
        settings.geminiProfiles[slot - 1].model = name
        keyResults[slot] = KeyTestResult(ok: true, text: "Model: \(name). “Anahtarı dene” ile sınayın.")
    }

    // MARK: Kayıt klasörü

    func refreshFolderStatus() {
        if !sessionActive() { folder.refresh() }
        folderStatus = folder.statusText()
    }

    func chooseFolder() {
        folderMessage = ""
        guard !sessionActive() else {
            folderMessage = "Test sürerken klasör değiştirilemez. Önce testi bitirin."
            return
        }
        let opened = FolderPicker.shared.present(onPick: { [weak self] url in self?.folderPicked(url) })
        if !opened { folderMessage = "Klasör seçici açılamadı. Uygulamayı kapatıp yeniden açın." }
    }

    private func folderPicked(_ url: URL) {
        do {
            try folder.choose(url)
            folderMessage = ""
        } catch {
            folderMessage = "Klasör hatırlanamadı: \(error.localizedDescription)"
        }
        folderStatus = folder.statusText()
    }

    func writeFolderTest() {
        do {
            let url = try folder.writeTestFile()
            folderMessage = "Yazıldı: \(url.lastPathComponent). Dosyalar uygulamasında klasöre bakıp görüp görmediğinizi kontrol edin."
        } catch {
            folderMessage = "Yazılamadı: \(error.localizedDescription)"
        }
        folderStatus = folder.statusText()
    }

    // MARK: Kestirmeler

    func testShortcut(_ step: RecoveryStep) async {
        let name = settings.shortcutName(for: step)
        guard !name.isEmpty else {
            shortcutResults[step] = "Önce kestirmenin adını yazın."
            return
        }
        runningShortcut = step
        defer { runningShortcut = nil }
        shortcutResults[step] = SettingsViewModel.text(for: await shortcuts.run(name: name))
    }

    /// Sürüm 4 geçiş kestirmelerinden birini dener (`id`: sonucun yazılacağı yer)
    func testNamedShortcut(_ name: String, id: String) async {
        let trimmed = name.trimmed
        guard !trimmed.isEmpty else {
            namedShortcutResults[id] = "Önce kestirmenin adını yazın."
            return
        }
        runningNamedShortcut = id
        defer { runningNamedShortcut = nil }
        namedShortcutResults[id] = SettingsViewModel.text(for: await shortcuts.run(name: trimmed))
    }

    /// "Çıkışı kulaklığa al" kestirmesini dener (isteğe bağlı kestirme)
    func testOutputShortcut() async {
        let name = settings.outputShortcut.trimmed
        guard !name.isEmpty else {
            outputShortcutResult = "Önce kestirmenin adını yazın."
            return
        }
        testingOutputShortcut = true
        defer { testingOutputShortcut = false }
        outputShortcutResult = SettingsViewModel.text(for: await shortcuts.run(name: name))
    }

    static func text(for outcome: ShortcutOutcome) -> String {
        switch outcome {
        case .success: return "✓ Kestirme çalıştı ve uygulamaya döndü."
        case .cancelled: return "Kestirme iptal edildi."
        case .failed(let message): return "✗ Kestirme çalışmadı" + (message.isEmpty ? "." : ": \(message)")
        case .timedOut: return "Kestirme açıldı ama geri dönüş gelmedi (adı doğru mu, Kestirmeler'de var mı?)."
        case .notConfigured: return "Önce kestirmenin adını yazın."
        }
    }
}
