import Foundation

/// Gemini model profili. Ücretli / ücretsiz olmak modelin değil API anahtarının özelliğidir (anahtarın bağlı olduğu
/// projenin faturalandırması), bu yüzden her profilin kendi anahtarı vardır; anahtar Keychain'de saklanır, burada tutulmaz.
struct GeminiProfile: Codable, Equatable {
    var name: String
    var model: String
    /// Anahtar ücretsiz katmandaysa işaretlenir
    var free: Bool
}

/// Zincirin gördüğü profil: anahtarla birlikte, 1'den başlayan yuva numarasıyla
struct GeminiProfileInfo: Equatable {
    var slot: Int
    var name: String
    var model: String
    var key: String
    var free: Bool

    /// Anahtarı ve modeli dolu profil zincire girer; boş olanlar atlanır
    var usable: Bool { return !key.trimmed.isEmpty && !model.trimmed.isEmpty }

    /// Profilin kimliği: yuva numarası değil kendisi (kullanıcı sırayı değiştirince "dinlenen" profil kendisiyle birlikte taşınsın)
    var identity: String { return "\(name)|\(model)|\(key)" }
}

/// 6 yedekli Gemini profili (4 idi; kullanıcı kararı 2026-12-04: ücretli anahtar tıkanınca güçlü modeller ücretsiz anahtarla da denensin).
/// Soru sırayla 1 → 2 → … → 6 profilin kendi anahtarı ve modeliyle sorulur; kota dolarsa, sunucu hata verirse ya da cevap gecikirse sıradakine geçilir.
enum GeminiProfiles {
    static let slotCount = 6

    /// Keychain adı: 1. profil, tek anahtarlı sürümün adını korur (eski anahtar 1. profile gelir)
    static func keychainName(slot: Int) -> String {
        return slot == 1 ? "geminiKeyV3" : "geminiKeyV3_\(slot)"
    }

    /// Varsayılan sıra (kullanıcı kararı 2026-11-19: ücretli modeller kullanılır, en iyisi en başta; 4. model ücretsiz, orta halli bir modeldir):
    /// 1. Gemini 4 Neon, 2. Gemini 4 Hydrogen, 3. Gemini 3.8 Flash (üçü de ücretli anahtar), 4. Gemini 3.5 Flash-Lite (ücretsiz anahtar).
    /// Model adları Google'ın uç adlarıdır (2026-12-04'te bakıldı). Bir model anahtarda açık değilse zincir sıradakine geçer.
    /// Önceki sıra (2026-11-19): Gemini 4 Argon, 3.8 Flash, 3.7 Flash. Google 3.7 Flash'ı 2026-10-08'de kaldırdı (istekleri 3.8 Flash'a yönleniyor:
    /// 2. ve 3. sıra aynı modeldi), Argon'u 2026-12-01'de kaldırdı (2026-12-15'ten sonra istekleri en ağır ve en pahalı model Carbon'a yönlenecek)
    /// 4–6. sıra (kullanıcı kararı 2026-12-04): ücretsiz anahtarla Hydrogen (ücretsiz katmandaki en yetenekli model), 3.8 Flash ve en sonda
    /// 3.5 Flash-Lite. Ücretsiz katmanın sınırları Google'ca yayımlanmıyor (bildirilen: Hydrogen ve Flash günde 20, Flash-Lite 500 istek; proje başına).
    static let defaultNames = ["Ücretli Gemini 4 Neon", "Ücretli Gemini 4 Hydrogen", "Ücretli Gemini 3.8 Flash",
                               "Ücretsiz Gemini 4 Hydrogen", "Ücretsiz Gemini 3.8 Flash", "Gemini 3.5 Flash-Lite"]
    static let defaultModels = ["gemini-4-neon", "gemini-4-hydrogen", "gemini-3.8-flash", "gemini-4-hydrogen", "gemini-3.8-flash", "gemini-3.5-flash-lite"]
    static let defaultFree = [false, false, false, true, true, true]

    /// Kayıtlı anahtarlar altı sıralı varsayılan düzene yerleştirilir (kullanıcı isteği 2026-12-04; bkz. `AppSettings.applySixSlotsOnce`):
    /// ücretli anahtar ücretli sıraların, ücretsiz anahtar ücretsiz sıraların hepsine yazılır; modeller ve adlar varsayılana döner.
    /// Hiç anahtar yoksa nil. Biri yoksa onun sıraları boş kalır (boş anahtarlı profil zincire girmez).
    static func sixLineup(profiles: [GeminiProfile], keys: [String]) -> (profiles: [GeminiProfile], keys: [String])? {
        let pairs = Array(zip(profiles, keys))
        let paid = pairs.first(where: { !$0.0.free && !$0.1.trimmed.isEmpty })?.1.trimmed ?? ""
        let free = pairs.first(where: { $0.0.free && !$0.1.trimmed.isEmpty })?.1.trimmed ?? ""
        guard !paid.isEmpty || !free.isEmpty else { return nil }
        let lineup = defaults()
        return (lineup, lineup.map { $0.free ? free : paid })
    }

    /// Google'ın kaldırdığı modeller ve yerlerine yazılan (ad, model). Ad yalnız eski varsayılan adsa değişir: kullanıcının kendi yazdığı ad korunur
    static let retiredArgon = (name: "Ücretli Gemini 4 Argon", model: "gemini-4-argon")
    static let retiredFlash = (name: "Ücretli Gemini 3.7 Flash", model: "gemini-3.7-flash")
    static let keptFlash = (name: "Ücretli Gemini 3.8 Flash", model: "gemini-3.8-flash")

    /// Kayıtlı profillerdeki kaldırılmış modelleri yenileriyle değiştirir (kullanıcı kararı 2026-12-04); değişen yoksa nil. Sıra ve anahtarlar korunur:
    /// Argon → Neon; 3.7 Flash → 3.8 Flash; listede ikisi de varsa (3.7'nin istekleri zaten 3.8'e gittiği için aynı model iki kez deneniyordu)
    /// eski 3.8 Flash satırı Hydrogen olur. Kullanıcının kendi yazdığı başka modellere dokunulmaz.
    static func renewed(_ list: [GeminiProfile]) -> [GeminiProfile]? {
        func model(_ profile: GeminiProfile) -> String { return profile.model.trimmed.lowercased() }
        let both = list.contains { model($0) == keptFlash.model } && list.contains { model($0) == retiredFlash.model }
        func replaced(_ profile: GeminiProfile, oldName: String, slot: Int) -> GeminiProfile {
            var changed = profile
            changed.model = defaultModels[slot]
            if profile.name.trimmed == oldName || profile.name.trimmed.isEmpty { changed.name = defaultNames[slot] }
            return changed
        }
        let result = list.map { profile -> GeminiProfile in
            switch model(profile) {
            case retiredArgon.model: return replaced(profile, oldName: retiredArgon.name, slot: 0)
            case keptFlash.model where both: return replaced(profile, oldName: keptFlash.name, slot: 1)
            case retiredFlash.model: return replaced(profile, oldName: retiredFlash.name, slot: 2)
            default: return profile
            }
        }
        return result == list ? nil : result
    }

    /// Kayıtlı profilleri yeni düzene çevirir (bir kez; bkz. `AppSettings.applyPaidLineupOnce`): ücretli anahtar ilk üç yuvaya, bir ücretsiz anahtar
    /// ücretsiz yuvalara yazılır, modeller ve adlar varsayılana döner. Ücretli anahtar yoksa hiçbir şeye dokunulmaz (nil).
    static func paidLineup(profiles: [GeminiProfile], keys: [String]) -> (profiles: [GeminiProfile], keys: [String])? {
        let pairs = Array(zip(profiles, keys))
        guard let paid = pairs.first(where: { !$0.0.free && !$0.1.trimmed.isEmpty })?.1.trimmed else { return nil }
        let free = pairs.first(where: { $0.0.free && !$0.1.trimmed.isEmpty })?.1.trimmed ?? ""
        let lineup = defaults()
        return (lineup, lineup.map { $0.free ? free : paid })
    }

    static func defaults() -> [GeminiProfile] {
        return (0..<slotCount).map { GeminiProfile(name: defaultNames[$0], model: defaultModels[$0], free: defaultFree[$0]) }
    }

    /// Kaydedilmiş profillerde eksik yuvalar varsayılanla tamamlanır; boş kalan model ve ad varsayılanla dolar.
    /// Kullanıcının yazdığı model ve ad korunur.
    static func migrated(_ saved: [GeminiProfile]) -> [GeminiProfile] {
        var list = Array(saved.prefix(slotCount))
        let defs = defaults()
        while list.count < slotCount { list.append(defs[list.count]) }
        for i in list.indices {
            if list[i].model.trimmed.isEmpty { list[i].model = defs[i].model }
            if list[i].name.trimmed.isEmpty { list[i].name = defs[i].name }
        }
        return list
    }

    /// Anahtarı ve modeli dolu profiller (yuva sırasıyla)
    static func usable(_ list: [GeminiProfileInfo]) -> [GeminiProfileInfo] {
        return list.filter { $0.usable }
    }

    /// Anahtar türü yazısı: anahtar neyse yazı da odur
    static func keyKindLabel(free: Bool) -> String {
        return free ? "Ücretsiz anahtar" : "Ücretli anahtar"
    }

    /// Sıra değiştirme (kullanıcı isteği 2026-11-18: ücretsiz modeller geç ya da yanlış cevap verebiliyor; yukarı / aşağı oklarıyla sıra değişsin):
    /// `index` konumundaki profil bir yukarı (-1) ya da bir aşağı (+1) taşınabilir mi
    static func canMove(_ index: Int, by offset: Int) -> Bool {
        let target = index + offset
        return abs(offset) == 1 && (0..<slotCount).contains(index) && (0..<slotCount).contains(target)
    }

    /// Profil adı boşsa "N. model"
    static func displayName(_ profile: GeminiProfile, slot: Int) -> String {
        let name = profile.name.trimmed
        return name.isEmpty ? "\(slot). model" : name
    }
}
