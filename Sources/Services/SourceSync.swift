import Foundation
import Combine
import CryptoKit

/// Açılış denetiminin gördüğü kaynak durumu (seçenek kapalıyken hiç sorulmaz)
struct SourceReadiness: Equatable {
    var ok: Bool
    /// Denetim satırının ayrıntısı ("8 kaynak hazır")
    var detail: String
    /// Kırmızı kutuya yazılacak uyarı; sorun yoksa nil
    var warning: String?
}

/// Kaynakları senkronize eden bileşen (kullanıcı isteği 2026-11-20): kayıt klasörünün içindeki "Kaynaklar" klasörü Gemini'deki dosya arama
/// deposuna işlenir. Klasöre konan (ya da değişen) dosya yüklenir, klasörden silinen dosya depodan da silinir; depoda eksilen belge yeniden
/// yüklenir; değişmemiş dosya yeniden gönderilmez. KENDİLİĞİNDEN ÇALIŞMAZ (kullanıcı kararı 2026-11-20: otomatik güncelleme olmasın): yalnız
/// Ayarlar'daki "Dosyaları senkronize et" düğmesiyle çalışır; test sürerken çalışmaz (cevapların yüklemesiyle yarışmasın).
/// "Soruları verilen kaynaklara göre cevapla" kapalıyken hiçbir şey yapmaz.
@MainActor
final class SourceSync: ObservableObject {
    /// Ayarlar ekranındaki durum satırları
    @Published private(set) var lines: [String] = []
    /// Senkron sürerken ne yapıldığı ("yükleniyor 3/8: …"); boşsa senkron sürmüyor
    @Published private(set) var progress = ""
    @Published private(set) var busy = false
    /// Son senkronun raporu ("63 MB boyutunda 8 dosya senkronize edildi…"); senkron yapılmadıysa boş
    @Published private(set) var report: [String] = []

    static let statesKey = "v4.sourceStates"
    /// Google'ın dosyayı işlemesi için son bekleme: 5 sn arayla en çok bu kadar yoklama
    static let settlePolls = 24
    static let settlePause: TimeInterval = 5

    /// Yükleme için süre sınırı: 120 sn + MB başına 10 sn (24 MB ≈ 6 dk; yavaş hücreselde de yetsin)
    static func uploadLimit(bytes: Int) -> TimeInterval {
        return 120 + Double(bytes) / 1_000_000 * 10
    }

    /// Google'ın yüklenen dosyayı parçalayıp dizinlemesi için bekleme: 90 sn + MB başına 8 sn
    static func indexLimit(bytes: Int) -> TimeInterval {
        return 90 + Double(bytes) / 1_000_000 * 8
    }

    /// Anahtarın kendisi saklanmaz: durumlar anahtarın özetiyle (SHA-256'nın ilk 8 baytı) eşlenir
    static func keyID(_ key: String) -> String {
        let digest = SHA256.hash(data: Data(key.trimmed.utf8))
        return Array(digest).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Kullanılabilir profillerin ayrı anahtarları (yuva sırasıyla). Depo anahtarın projesine aittir: her ayrı anahtar kendi deposunu ister.
    static func keyGroups(_ profiles: [GeminiProfileInfo]) -> [(key: String, profiles: [GeminiProfileInfo])] {
        var groups: [(key: String, profiles: [GeminiProfileInfo])] = []
        for profile in GeminiProfiles.usable(profiles) {
            let key = profile.key.trimmed
            if let index = groups.firstIndex(where: { $0.key == key }) {
                groups[index].profiles.append(profile)
            } else {
                groups.append((key: key, profiles: [profile]))
            }
        }
        return groups
    }

    /// Birden çok anahtar varsa durum satırının başına yazılan ad: "1., 2. ve 3. profilin anahtarı"
    static func groupLabel(_ profiles: [GeminiProfileInfo]) -> String {
        let slots = profiles.map { "\($0.slot)." }
        if slots.count <= 1 { return (slots.first ?? "") + " profilin anahtarı" }
        return slots.dropLast().joined(separator: ", ") + " ve " + (slots.last ?? "") + " profilin anahtarı"
    }

    private let settings: AppSettings
    private let defaults: UserDefaults
    /// Kayıt klasörünün kökü (kullanıcının seçtiği klasör; seçilmediyse uygulamanın kendi klasörü)
    private let root: () -> URL
    private let makeClient: (GeminiProfileInfo) -> GeminiClient
    private let now: () -> Date
    private let pause: (TimeInterval) async -> Void
    private let fileManager: FileManager
    private var states: [String: SourceState]
    private var task: Task<Void, Never>?
    /// Test sürüyor mu: sürerken senkron başlatılmaz, süren senkron sıradaki dosyada durur
    var sessionActive: () -> Bool = { false }
    /// Senkron bitti: cevap servisi "kaynak reddedildi" kayıtlarını siler
    var onChange: () -> Void = {}
    /// O anda hangi bölümün soruları soruluyor (0: bölümsüz sınav ya da test yok): isteğe o bölümün deposu da eklenir
    var currentSection: () -> Int = { 0 }

    init(settings: AppSettings,
         defaults: UserDefaults = .standard,
         root: @escaping () -> URL,
         fileManager: FileManager = .default,
         now: @escaping () -> Date = { Date() },
         pause: @escaping (TimeInterval) async -> Void = { seconds in
             try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
         },
         makeClient: ((GeminiProfileInfo) -> GeminiClient)? = nil) {
        self.settings = settings
        self.defaults = defaults
        self.root = root
        self.fileManager = fileManager
        self.now = now
        self.pause = pause
        self.makeClient = makeClient ?? { profile in GeminiClient(key: { profile.key }, model: { profile.model }) }
        let saved = defaults.data(forKey: SourceSync.statesKey).flatMap { try? JSONDecoder().decode([String: SourceState].self, from: $0) }
        self.states = saved ?? [:]
    }

    // MARK: Klasör

    var sourceFolder: URL {
        return root().appendingPathComponent(SourceRules.folderName, isDirectory: true)
    }

    /// Ekranda gösterilen yer: "Sesli Kontrol Cevaplar › Kaynaklar"
    var folderText: String {
        return root().lastPathComponent + " › " + SourceRules.folderName
    }

    /// Kaynaklar klasörünü (yoksa) açar: kullanıcı Dosyalar uygulamasında görüp içine dosya koyabilsin. Sınav bölümlüyse her bölüm için
    /// "1. Bölüm", "2. Bölüm"… klasörleri de açılır (o bölümün numarasını taşıyan bir klasör zaten varsa yenisi açılmaz).
    @discardableResult
    func prepareFolder() -> Bool {
        do {
            try fileManager.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
            let present = SourceRules.sectionFolders(sourceFolder, fileManager: fileManager).folders.map { $0.section }
            let count = settings.sectionPlan.count
            if count > 0 {
                for section in 1...count where !present.contains(section) {
                    try fileManager.createDirectory(at: sourceFolder.appendingPathComponent(SourceRules.sectionFolderName(section), isDirectory: true),
                                                    withIntermediateDirectories: true)
                }
            }
            return true
        } catch {
            tlog("[kaynak] Kaynaklar klasörü açılamadı: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: Durum

    /// Durum kaydının anahtarı: ortak depo için anahtarın özeti, bölüm deposu için özet + "#bölüm"
    static func stateID(key: String, scope: Int) -> String {
        return scope > 0 ? keyID(key) + "#\(scope)" : keyID(key)
    }

    /// `scope` 0 ortak depodur ("Kaynaklar" klasörünün kendi dosyaları); 1… bölüm deposudur ("N. Bölüm" klasörü)
    func saved(forKey key: String, scope: Int = 0) -> SourceState? {
        return states[SourceSync.stateID(key: key, scope: scope)]
    }

    private func save(_ state: SourceState, forKey key: String, scope: Int = 0) {
        states[SourceSync.stateID(key: key, scope: scope)] = state
        defaults.set(try? JSONEncoder().encode(states), forKey: SourceSync.statesKey)
    }

    /// Bu anahtarın bir deposu: seçenek açık ve depoda hazır kaynak varsa adı; yoksa nil
    func store(forKey key: String, scope: Int = 0) -> String? {
        guard settings.useSources, let state = saved(forKey: key, scope: scope), !state.store.isEmpty, !state.active.isEmpty else { return nil }
        return state.store
    }

    /// Bu anahtarla cevap istenirken kullanılacak depolar: ortak depo ve o anki bölümün deposu (hazır olanlar), `SourceRules.storeSeparator`
    /// ile birleşik; hiçbiri yoksa nil (istek kaynaksız gider). Başka bölümlerin depoları isteğe girmez.
    func requestStore(forKey key: String) -> String? {
        var names: [String] = []
        if let common = store(forKey: key) { names.append(common) }
        let section = currentSection()
        if section > 0, let own = store(forKey: key, scope: section) { names.append(own) }
        return names.isEmpty ? nil : names.joined(separator: SourceRules.storeSeparator)
    }

    /// Eşitlenecek depolar: ortak depo, dosyası olan bölüm klasörleri ve klasörü boşalmış ya da silinmiş ama deposu duran bölümler (depoları
    /// boşaltılsın). Boş bölüm klasörleri `empty` içinde, kullanılmayan alt klasörler `skipped` içinde döner.
    private func scopes() -> (list: [(scope: Int, dir: URL, files: [SourceFile], skipped: [String])], empty: [String], skipped: [String]) {
        let root = sourceFolder
        let common = SourceRules.scan(root, fileManager: fileManager)
        var list: [(scope: Int, dir: URL, files: [SourceFile], skipped: [String])] = [(0, root, common.files, common.skipped)]
        let sections = SourceRules.sectionFolders(root, fileManager: fileManager)
        var empty: [String] = []
        let keys = groups.map { $0.key }
        func stored(_ section: Int) -> Bool {
            return keys.contains { key in !(saved(forKey: key, scope: section)?.store.isEmpty ?? true) }
        }
        for folder in sections.folders {
            let scan = SourceRules.scan(folder.url, fileManager: fileManager)
            if scan.files.isEmpty && scan.skipped.isEmpty && !stored(folder.section) {
                empty.append(folder.url.lastPathComponent)
                continue
            }
            list.append((folder.section, folder.url, scan.files, scan.skipped.map { "\(folder.url.lastPathComponent) › \($0)" }))
        }
        for section in 1...SourceRules.maxSection where stored(section) && !list.contains(where: { $0.scope == section }) {
            list.append((section, root.appendingPathComponent(SourceRules.sectionFolderName(section), isDirectory: true), [], []))
        }
        return (list.sorted { $0.scope < $1.scope }, empty, sections.skipped)
    }

    /// Durum ve rapor satırlarında deponun adı: bölüm klasörü yokken boş (eski görünüm), varken "Ortak" / "1. bölüm"
    private static func scopeLabel(_ scope: Int, sectioned: Bool) -> String {
        if scope > 0 { return "\(scope). bölüm" }
        return sectioned ? "Ortak" : ""
    }

    /// Gemini bu anahtarın deposuyla gelen isteği geri çevirdi: durum satırında görünür; depo bulunamadıysa (404) bir daha kullanılmaz ve
    /// bir sonraki senkronda yeniden kurulur. İstekte ortak depo ile o anki bölümün deposu birlikte gider; hangisinin geri çevrildiği
    /// bilinemediği için ikisine de işlenir.
    func noteRejection(key: String, status: Int, message: String) {
        for scope in Set([0, currentSection()]).sorted() {
            guard var state = saved(forKey: key, scope: scope), !state.store.isEmpty else { continue }
            state.rejected = String(message.prefix(160))
            if status == 404 {
                state.store = ""
                state.active = []
                state.uploaded = [:]
            }
            save(state, forKey: key, scope: scope)
        }
        refreshLines()
    }

    private var groups: [(key: String, profiles: [GeminiProfileInfo])] {
        return SourceSync.keyGroups(settings.geminiProfileInfos())
    }

    /// Açılış denetimi: seçenek kapalıysa nil; açıksa kaynakların hazır olup olmadığı ve gerekiyorsa uyarı. Ortak depo ile bölüm depoları
    /// birlikte değerlendirilir.
    func readiness() -> SourceReadiness? {
        guard settings.useSources else { return nil }
        let plan = scopes().list
        let all = groups
        guard plan.contains(where: { !$0.files.isEmpty }) else {
            return SourceReadiness(ok: false, detail: "klasör boş",
                                   warning: "Kaynaklara göre cevaplama açık ama Kaynaklar klasöründe dosya yok. Sorular kaynaksız cevaplanacak.")
        }
        let ready = all.filter { group in plan.contains { store(forKey: group.key, scope: $0.scope) != nil } }
        guard !ready.isEmpty else {
            return SourceReadiness(ok: false, detail: "Gemini'ye yüklenmemiş",
                                   warning: "Kaynaklar Gemini'ye yüklenmemiş. Sorular kaynaksız cevaplanacak. Test bitince Ayarlar, Gemini bölümünden dosyaları senkronize edin.")
        }
        let stale = all.contains { group in
            plan.contains { item in
                let state = saved(forKey: group.key, scope: item.scope)
                if item.files.isEmpty && state == nil { return false }
                return SourceRules.outOfDate(state: state, files: item.files) || (state?.active.count ?? 0) < item.files.count
            }
        }
        let count = ready.map { group in plan.reduce(0) { $0 + (saved(forKey: group.key, scope: $1.scope)?.active.count ?? 0) } }.max() ?? 0
        if stale {
            return SourceReadiness(ok: false, detail: "\(count) kaynak hazır, klasörle eşit değil",
                                   warning: "Kaynaklar senkronize değil: cevaplar depodaki \(count) kaynağa göre verilecek. Test bitince Ayarlar, Gemini bölümünden dosyaları senkronize edin.")
        }
        return SourceReadiness(ok: true, detail: "\(count) kaynak hazır", warning: nil)
    }

    /// Ayarlar ekranındaki satırları yeniden kurar
    func refreshLines() {
        if !busy { progress = "" }
        guard settings.useSources else {
            lines = []
            report = []
            return
        }
        let plan = scopes()
        let sectioned = plan.list.count > 1
        let common = plan.list[0]
        var out = ["Klasör: \(folderText)"]
        if sectioned {
            out.append("Ortak (bütün bölümler için): " + (common.files.isEmpty ? "kaynak yok." : SourceRules.summary(common.files) + "."))
            for item in plan.list.dropFirst() {
                out.append("\(item.scope). bölüm (\(item.dir.lastPathComponent)): " + (item.files.isEmpty ? "kaynak yok." : SourceRules.summary(item.files) + "."))
            }
        } else {
            out.append(common.files.isEmpty ? "Klasörde kaynak yok." : "Klasörde \(SourceRules.summary(common.files)).")
        }
        if !plan.empty.isEmpty { out.append("Boş bölüm klasörleri: " + plan.empty.joined(separator: ", ")) }
        out.append(contentsOf: plan.list.flatMap { $0.skipped }.map { "Yüklenmeyecek: \($0)" })
        out.append(contentsOf: plan.skipped.map { "Kullanılmayacak: \($0)" })
        let all = groups
        if all.isEmpty { out.append("Gemini anahtarı yok: kaynaklar yüklenemez.") }
        for group in all {
            for item in plan.list {
                let text = SourceRules.stateText(saved(forKey: group.key, scope: item.scope), files: item.files)
                let scope = SourceSync.scopeLabel(item.scope, sectioned: sectioned)
                let owner = all.count > 1 ? SourceSync.groupLabel(group.profiles) : "Gemini deposu"
                out.append((scope.isEmpty ? owner : "\(owner), \(scope)") + ": \(text)")
            }
        }
        lines = out
    }

    // MARK: Senkron

    /// "Soruları verilen kaynaklara göre cevapla" açıldı ya da kapandı. Açılınca yalnız klasör hazırlanır ve durum yazılır; yükleme yapılmaz
    /// (kullanıcı "Dosyaları senkronize et"e basar).
    func optionChanged() {
        if settings.useSources {
            tlog("[kaynak] kaynaklara göre cevaplama AÇILDI (klasör: \(folderText))")
        } else {
            tlog("[kaynak] kaynaklara göre cevaplama kapatıldı: sorular eskisi gibi kaynaksız cevaplanır")
        }
        refresh()
    }

    /// Durumu tazeler (uygulama öne gelince, Ayarlar açılınca): seçenek açıksa Kaynaklar klasörü yoksa açılır ve satırlar yeniden yazılır.
    /// Ağa çıkılmaz, hiçbir dosya yüklenmez ya da silinmez.
    func refresh() {
        if settings.useSources { prepareFolder() }
        refreshLines()
    }

    /// Ayarlar'daki "Dosyaları senkronize et" düğmesi: depo Google'dan okunur ve klasörle arasındaki fark kapatılır
    func syncNow() {
        guard settings.useSources, !busy else { return }
        prepareFolder()
        guard !sessionActive() else {
            progress = "Test sürerken senkron yapılmaz. Önce testi bitirin."
            return
        }
        start()
    }

    /// Süren senkronun bitmesini bekler (sınamalar için)
    func waitUntilIdle() async {
        _ = await task?.value
    }

    private func start() {
        busy = true
        report = []
        progress = "Senkron başlıyor…"
        task = Task { [weak self] in
            guard let self = self else { return }
            await self.run()
        }
    }

    private func run() async {
        let plan = scopes()
        let sectioned = plan.list.count > 1
        let all = groups
        let skipped = plan.list.flatMap { $0.skipped } + plan.skipped
        tlog("[kaynak] senkron başladı: " + plan.list.map { item in
            let name = item.scope > 0 ? "\(item.scope). bölüm" : (sectioned ? "ortak" : "klasörde")
            return name + " " + SourceRules.summary(item.files)
        }.joined(separator: "; ") + "; \(all.count) ayrı anahtar" + (skipped.isEmpty ? "" : "; yüklenmeyecek: " + skipped.joined(separator: " | ")))
        var texts: [String] = []
        if all.isEmpty { texts.append("Senkron yapılamadı: Gemini API anahtarı girilmemiş.") }
        groupLoop: for group in all {
            for item in plan.list {
                if Task.isCancelled { break groupLoop }
                let scope = SourceSync.scopeLabel(item.scope, sectioned: sectioned)
                let result = await sync(group: group, files: item.files, dir: item.dir, labelled: all.count > 1, scope: item.scope, scopeName: scope)
                let owner = all.count > 1 ? SourceSync.groupLabel(group.profiles) : ""
                let label = [owner, scope.isEmpty ? "" : scope.prefix(1).uppercased() + scope.dropFirst()].filter { !$0.isEmpty }.joined(separator: ", ")
                texts.append((label.isEmpty ? "" : label + ": ") + SourceRules.reportText(result))
            }
        }
        busy = false
        progress = ""
        refreshLines()
        report = texts
        onChange()
        tlog("[kaynak] senkron bitti: " + texts.joined(separator: " | "))
    }

    private func sync(group: (key: String, profiles: [GeminiProfileInfo]), files: [SourceFile], dir: URL, labelled: Bool,
                      scope: Int = 0, scopeName: String = "") async -> SourceReport {
        let key = group.key
        let prefix = (labelled ? SourceSync.groupLabel(group.profiles) + ": " : "") + (scopeName.isEmpty ? "" : scopeName + ": ")
        var state = saved(forKey: key, scope: scope) ?? SourceState()
        var result = SourceReport()
        // Klasör boş ve depo hiç açılmamışsa Google'a gidilmez
        if files.isEmpty && state.store.isEmpty {
            state = SourceState()
            state.date = now()
            save(state, forKey: key, scope: scope)
            return result
        }
        let client = makeClient(group.profiles[0])
        do {
            progress = prefix + "Gemini deposuna bakılıyor…"
            let store = try await client.sourceStore(saved: state.store, title: SourceRules.storeTitle(section: scope), key: key)
            if store != state.store { state.uploaded = [:] }   // başka (yeni) depo: eski yükleme kayıtları onun için geçerli değil
            state.store = store
            save(state, forKey: key, scope: scope)
            var remote = try await client.sourceDocuments(store: store, key: key)
            let plan = SourceRules.plan(local: files, remote: remote, uploaded: state.uploaded)
            tlog("[kaynak] \(prefix)depo \(store): \(remote.count) belge; yüklenecek \(plan.upload.count), silinecek \(plan.remove.count), yerinde \(plan.keep.count)")

            // 1) Klasörde olmayan (ya da değişmiş, bozuk, çift) belgeler depodan silinir
            for document in plan.remove {
                try Task.checkCancellation()
                progress = prefix + "depodan siliniyor: \(document.title)"
                do {
                    try await client.deleteSourceDocument(document.id, key: key)
                    if !plan.keep.contains(where: { $0.title == document.title }) { state.uploaded[document.title] = nil }
                    result.removed += 1
                    tlog("[kaynak] \(prefix)depodan silindi: \(document.title)")
                } catch {
                    tlog("[kaynak] \(prefix)depodan silinemedi: \(document.title) (\(SourceSync.text(error)))")
                }
            }
            save(state, forKey: key, scope: scope)

            // 2) Depoda karşılığı olmayan dosyalar yüklenir
            result.unchanged = plan.keep.count
            var sent: [SourceFile] = []
            var failed: [String: String] = [:]
            var stopped = false
            for (index, file) in plan.upload.enumerated() {
                try Task.checkCancellation()
                if sessionActive() {
                    stopped = true
                    tlog("[kaynak] \(prefix)test başladı: kalan \(plan.upload.count - index) dosya yüklenmedi; test bitince yeniden senkronize edilmeli")
                    break
                }
                let place = "\(index + 1)/\(plan.upload.count): \(file.name) (\(SourceRules.sizeText(file.bytes)))"
                progress = prefix + "yükleniyor " + place
                let began = now()
                do {
                    let data = try Data(contentsOf: dir.appendingPathComponent(file.name), options: .mappedIfSafe)
                    let operation = try await client.uploadSource(data, mimeType: SourceRules.mimeType(for: file.name) ?? "application/octet-stream",
                                                                 title: file.name, store: store, key: key,
                                                                 timeout: SourceSync.uploadLimit(bytes: file.bytes))
                    state.uploaded[file.name] = file.bytes
                    save(state, forKey: key, scope: scope)
                    sent.append(file)
                    tlog("[kaynak] \(prefix)yüklendi (\(Int(now().timeIntervalSince(began))) sn) \(place)")
                    var problem: String? = operation.error.isEmpty ? nil : operation.error
                    if problem == nil && !operation.done {
                        progress = prefix + "Google işliyor " + place
                        problem = await client.waitForSourceOperation(operation.name, key: key, limit: SourceSync.indexLimit(bytes: file.bytes))
                    }
                    if let problem = problem {
                        failed[file.name] = problem
                        tlog("[kaynak] \(prefix)Google işleyemedi: \(file.name) (\(problem))")
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    failed[file.name] = SourceSync.text(error)
                    tlog("[kaynak] \(prefix)yüklenemedi: \(file.name) (\(SourceSync.text(error)))")
                }
            }

            // 3) Son durum depodan okunur; Google hâlâ işliyorsa bir süre beklenir
            remote = try await client.sourceDocuments(store: store, key: key)
            var polls = 0
            while SourceSync.pendingNames(files: files, remote: remote).count > 0 && polls < SourceSync.settlePolls && !sessionActive() {
                try Task.checkCancellation()
                progress = prefix + "Google \(SourceSync.pendingNames(files: files, remote: remote).count) kaynağı işliyor…"
                await pause(SourceSync.settlePause)
                polls += 1
                remote = try await client.sourceDocuments(store: store, key: key)
            }
            state.active = files.filter { file in remote.contains { $0.title == file.name && $0.isActive } }.map { $0.name }
            state.pending = SourceSync.pendingNames(files: files, remote: remote)
            for file in files where failed[file.name] == nil {
                if remote.contains(where: { $0.title == file.name && $0.isFailed }) && !state.active.contains(file.name) {
                    failed[file.name] = "Google dosyayı işleyemedi"
                } else if !remote.contains(where: { $0.title == file.name }) && !stopped {
                    failed[file.name] = "depoda görünmüyor"
                }
            }
            let activeNames = state.active
            state.failed = failed.filter { !activeNames.contains($0.key) }
            // Test başladığı için yarım kalan senkron "tamam" sayılmaz: durum satırı ve açılış uyarısı yeniden senkron ister
            if !stopped { state.synced = files }
            state.problem = ""
            state.rejected = ""
            state.date = now()
            save(state, forKey: key, scope: scope)
            result.uploaded = sent.filter { state.failed[$0.name] == nil }
            result.ready = files.filter { activeNames.contains($0.name) }
            result.pending = state.pending.count
            result.failed = state.failed
            result.stopped = stopped
        } catch is CancellationError {
            tlog("[kaynak] \(prefix)senkron yarıda kesildi")
            result.problem = "senkron yarıda kesildi"
        } catch {
            state.problem = SourceSync.text(error)
            state.date = now()
            save(state, forKey: key, scope: scope)
            tlog("[kaynak] \(prefix)senkronize edilemedi: \(state.problem)")
            result.problem = state.problem
        }
        return result
    }

    /// Klasördeki dosyalardan depoda hâlâ işlenenler (hazır kopyası olmayanlar)
    static func pendingNames(files: [SourceFile], remote: [SourceDocument]) -> [String] {
        return files.filter { file in
            let own = remote.filter { $0.title == file.name }
            return !own.contains(where: { $0.isActive }) && own.contains(where: { !$0.isActive && !$0.isFailed })
        }.map { $0.name }
    }

    static func text(_ error: Error) -> String {
        return String(((error as? GeminiError)?.message ?? error.localizedDescription).prefix(200))
    }
}
