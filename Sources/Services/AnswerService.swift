import Foundation

struct GeminiReply: Equatable {
    /// Gemini'nin okuduğu soru numarası (bulunamadıysa nil)
    let number: Int?
    let option: String
    let text: String
    /// Kulaklıktan okunacak cümle
    let spoken: String
    /// Cevabı veren model
    let model: String
    /// Cevap ilk sıradaki profilden gelmediyse nedenini anlatan kısa not ("1. profil kotası doldu; cevap … modelinden geldi"); aksi hâlde boş
    var note: String = ""
    /// Kulaklıktan söylenen tek kısa cümle: yalnız cevap diğer modeller yanıt vermeyince ÜCRETLİ modelden geldiyse "Ücretli modelden cevaplandı."
    /// (para harcandığı bilinsin). Hangi ücretsiz modelin cevapladığı ve sunucunun hata metinleri söylenmez; ayrıntı yalnız ekrandaki `note` içindedir.
    var spokenNote: String = ""
    /// Soru izi: sorunun başı ve A şıkkının başı (bkz. `QuestionTrace`); Gemini yazmadıysa boş
    var trace: String = ""
}

@MainActor
protocol Answering: AnyObject {
    /// Dikte edilen soruyu Gemini'ye sorar. `expectedNumber`: soru numarası okunmamışsa kullanılacak sıradaki numara.
    /// `audio`: soruyu okuyanın ses kaydı (WAV); verilirse asıl kaynak odur, `question` dikte metni ipucu olur.
    /// `english`: aynı sesin İngilizce tanıyıcıdan geçmiş hâli (boş olabilir); İngilizce cümlelerde Türkçe metinden daha doğrudur.
    /// `passage`: kamerayla çekilmiş ortak paragraf varsa görüntüleri (soru metni paragrafa göndermeyi söyler); yoksa nil
    func answer(question: String, english: String, expectedNumber: Int, audio: Data?, passage: PassageMedia?) async throws -> GeminiReply
    /// Sürüm 4: kamera ile çekilmiş soru (sayfa fotoğrafı + kısa video). Cevap biçimi ve profil zinciri sesle gelen soruyla aynıdır.
    func answer(capture: CapturedQuestion, expectedNumber: Int) async throws -> GeminiReply
    /// Toplu sayfa çekimi: bir çekim bir sayfadır; sayfadaki BÜTÜN sorular cevaplanır (her soru için bir cevap, Gemini'nin verdiği sırayla)
    func answerPage(capture: CapturedQuestion, expectedNumber: Int) async throws -> [GeminiReply]
    /// Bir taramanın cevabı için ilk turun en uzun süresi (sn): yüklemeler + sıradaki bütün modellerin bekleme süreleri. 0: bilinmiyor
    /// (çağıran kendi sabit sınırını kullanır). Bekleme sınırı bundan kısa olursa sıra cevap verecek modele gelmeden bırakılır (gerçek günlük
    /// 2026-12-04 13:57: yükleme 198 + 240 + 150 sn = 588 sn; 600 sn'lik sınır doldu, cevabı verecek üçüncü model hiç denenmedi)
    func pageBudget(capture: CapturedQuestion) -> TimeInterval
}

extension Answering {
    func pageBudget(capture: CapturedQuestion) -> TimeInterval { return 0 }

    func answerPage(capture: CapturedQuestion, expectedNumber: Int) async throws -> [GeminiReply] {
        return [try await answer(capture: capture, expectedNumber: expectedNumber)]
    }

    func answer(question: String, english: String, expectedNumber: Int, audio: Data?) async throws -> GeminiReply {
        return try await answer(question: question, english: english, expectedNumber: expectedNumber, audio: audio, passage: nil)
    }

    func answer(question: String, expectedNumber: Int, audio: Data?) async throws -> GeminiReply {
        return try await answer(question: question, english: "", expectedNumber: expectedNumber, audio: audio)
    }
}

/// Bir sayfa isteği boyunca yüklenen dosyaların adresleri: aynı anahtarla dosya bir kez yüklenir, başka anahtarlı profil kendi yüklemesini yapar
/// (yüklenen dosyayı yalnız yükleyen anahtar görür). Yükleme başarısız olan anahtar bir daha denenmez.
final class GeminiUploadCache {
    var uris: [String: String] = [:]
    var failed = Set<String>()
}

/// Modül 5: soruyu Gemini'ye gönderir, kısa cevabı çözer. 4 profil (her birinin kendi anahtarı ve modeli) sırayla denenir:
/// kota dolarsa, sunucu hata verirse, cevap gecikirse ya da anahtar/model sorunluysa sıradaki profile geçilir.
@MainActor
final class GeminiAnswerService: Answering {
    /// Her profilde cevap için beklenecek süre (sn); dolunca sıradaki profil denenir (kullanıcı kararı 2026-11-18: modeller çok beklenmesin; 40 idi)
    static let perModelLimit: TimeInterval = 25
    /// Kamera ile çekilen soruda (fotoğraf + video yüklenir, hücresel veriyle) her profilde beklenecek süre: yükleme de buna girer (100 idi)
    static let capturePerModelLimit: TimeInterval = 60
    /// Bütün profiller sırayla denenip hiçbiri cevap vermezse sıra BAŞTAN, aynı sırayla yeniden denenir (kullanıcı kararı 2026-11-18: cevap alınana kadar);
    /// her turda bekleme süresi bu çarpanla uzar (yavaş ağda ya da büyük yüklemede hiçbir model yetişemezse sonsuz boşa dönülmesin); son çarpan sonraki turlarda sürer
    static let roundFactors: [Double] = [1, 1.5, 2]
    /// En çok kaç tur denenir (tur = bütün profillerin sırayla denenmesi)
    static let maxRounds = 5
    /// Turlar arasında beklenecek süre (sn)
    static let roundPause: TimeInterval = 3

    /// Büyük PDF'i önce Gemini'ye dosya olarak yükle, isteğe yalnız adresini koy (Ayarlar > "Büyük PDF'i dosya olarak yükle"). Dosya bir kez yüklenir;
    /// model yoğun olup sıradaki modele geçilse de onlarca MB yeniden gönderilmez. Varsayılan kapalı (testler ve eski davranış); uygulama ayara bağlar
    var largeFiles: () -> Bool = { false }
    /// PDF bu boyutu aşarsa dosya olarak yüklenir; daha küçükler isteğin içinde gider. Gerçek günlük 2026-11-18 23:10: isteğin içinde giden 9,4 MB'lık
    /// PDF'te güçlü modellerin 120 sn'lik süresinin bir kısmı hücresel yüklemeye gitti, ikisi de yetişemedi ve cevap en zayıf modelden geldi; dosya
    /// olarak yüklenen 35 MB'lık PDF'lerde ise cevap yüklemeden 11 sn sonra geldi. Bu yüzden küçük PDF'ler de dosya olarak yüklenir
    static let fileUploadThreshold = 3_000_000
    /// PDF dosya olarak yüklendiyse her modele verilen süre (sn): istek küçüktür, süre yalnız modelin okumasına kalır; güçlü model yetişebilsin
    static let fileModeLimit: TimeInterval = 150

    /// Kaynaklara göre cevap (Ayarlar > "Soruları verilen kaynaklara göre cevapla", kullanıcı isteği 2026-11-20): profilin anahtarında hazır bir
    /// kaynak deposu varsa adı; yoksa nil. Varsayılan nil: istek eskisi gibi, kaynaksız gider (uygulama `SourceSync`'e bağlar)
    var sourceStore: (GeminiProfileInfo) -> String? = { _ in nil }
    /// Gemini kaynak depolu isteği geri çevirdi ama aynı isteği kaynaksız kabul etti: durum satırı bunu gösterir, depo yoksa (404) bir sonraki
    /// senkronda yeniden kurulur
    var onSourceRejected: (GeminiProfileInfo, GeminiError) -> Void = { _, _ in }
    /// Bu çalıştırmada kaynak depolu isteği geri çevrilen profiller (ör. model dosya aramayı desteklemiyor): her soruda boşuna denenmez.
    /// Yeni senkrondan sonra silinir (`sourcesChanged`)
    private var sourceRefused = Set<String>()
    /// Ücretli bir profil 429 (kota / hız sınırı) döndürdü: kullanıcıya sesli söylenir. Profil başına `quotaTellEvery` süresinde bir kez.
    var onQuotaHit: (GeminiProfileInfo, GeminiError) -> Void = { _, _ in }
    private var quotaToldUntil: [String: Date] = [:]

    /// Kaynaklar yeniden senkronize edildi: geri çevrilen profiller yeniden denenir
    func sourcesChanged() {
        sourceRefused.removeAll()
    }

    /// Çözüm kuralları (Ayarlar > Gemini; kullanıcı isteği 2026-11-25, uygulamada varsayılan açık): her isteğin sistem komutuna çözüm kuralları
    /// eklenir. Neden: 30 soruluk ALES sayısal denemesinde tek istekte 13 yanlış çıkmıştı; aynı kurallar Windows programında denendi ve cevaplar
    /// düzeldi. Varsayılan kapalı (testler ve eski davranış: istek gövdesine dokunulmaz); uygulama ayara bağlar
    var solveRulesEnabled: () -> Bool = { false }
    /// Yüksek düşünme düzeyi (Ayarlar > Gemini; uygulamada varsayılan KAPALI): sayfa taramasında Gemini'den en yüksek düşünme düzeyi istenir ve
    /// model başına bekleme `deepLimit`e çıkar. Kurallarla birlikte açık geldiği ilk sürümde gerçek kamera taramalarında cevap gelmedi (kullanıcı
    /// bildirimi 2026-11-26; seçenek kapatılınca geldi): tek istekte onlarca kare ve en yüksek düşünme düzeyi süreye sığmıyor. Ayrı seçenek oldu
    var deepThinkingEnabled: () -> Bool = { false }
    /// Bu çalıştırmada düşünme düzeyi ayarını geri çeviren profiller: her istekte boşuna denenmez
    private var thinkingRefused = Set<String>()
    /// Yüksek düşünme düzeyi istenen sayfa isteğinde her modele verilen süre (sn): model soruları daha uzun düşünerek çözer
    static let deepLimit: TimeInterval = 240
    /// Bu örnekte kullanılan süre (testler kısaltır)
    var deepWait: TimeInterval = GeminiAnswerService.deepLimit

    /// Çözüm kuralları: okuma komutunun ardına ayrı bir parça olarak eklenir. Cevap biçimini değiştirmez, yalnız NASIL çözüleceğini anlatır
    /// (genel dikkat, sayısal, Türkçe ve sözel, İngilizce, açıköğretim alan dersleri). Windows programındaki metnin aynısıdır.
    static let solveRules = """
    ÇÖZÜM KURALLARI (her soruya uygula; cevap biçimi yukarıda anlatıldığı gibidir, burada yalnız NASIL çözeceğin anlatılır).

    GENEL: Soru kökünü ve beş şıkkı sonuna kadar oku. Kökteki olumsuz ve sınırlayıcı sözlere özellikle dikkat et: değildir, olamaz, yanlıştır, söylenemez, ulaşılamaz, hangisi dışında, en az, en fazla, kesinlikle, her zaman, yalnız. Önce kendi sonucunu bul, sonra şıklarla karşılaştır; diğer şıkların neden yanlış olduğunu da denetle. Yazmadan önce seçtiğin şıkkın sorudaki BÜTÜN koşulları sağladığını bir kez daha kontrol et. İlk akla gelen şıkkı yazma. Sorular çok diye sonrakileri yüzeysel geçme: her soruya ayrı ve tam düşünme payı ayır. Ortak bir bilgiye ya da paragrafa bağlı soru gruplarında (örneğin "25. - 26. soruları aşağıdaki bilgilere göre cevaplayınız") ortak bilgiyi o grubun her sorusunda yeniden kullan.

    SAYISAL (matematik, geometri, sayısal mantık, tablo ve grafik): İşlemi adım adım yap; işlem önceliğine, artı-eksi işaretine, üs, kök, mutlak değer ve kesir yazımına dikkat et. Sözel problemde bilinmeyenleri tanımla, denklemi kur ve çöz. Bulduğun değer şıklarda yoksa çözümü baştan kontrol et; şıklarda olmayan bir değeri cevap diye yazma ve yazdığın değer seçtiğin şıktaki değerle aynı olsun. Sonucu soruya geri koyup sağlamasını yap. Şekil, tablo ve grafikteki değerleri (açı, yüzde, etiket, hangi harfin hangi sayıyla eşleştiği) dikkatle oku. "En az, en çok, kesinlikle, olamaz" sorularında bütün durumları tek tek dene.

    TÜRKÇE VE SÖZEL (sözcükte ve cümlede anlam, paragraf, dil bilgisi, yazım ve noktalama, sözel mantık): Paragraf sorularında yalnız metinde söylenene dayan; metinde olmayan bilgiyi ya da kendi yorumunu katma. "Değinilmemiştir, çıkarılamaz" sorularında her şıkkın metindeki karşılığını ara. Numaralanmış cümlelerde ve altı çizili sözlerde numara ile cümleyi karıştırma. Boşluk doldurmada anlamı ve dil bilgisi uyumunu birlikte denetle. Sözel mantıkta verilen koşulları tek tek sırala ve hepsini birden sağlayan durumu bul.

    İNGİLİZCE (YDS, YÖKDİL, açıköğretim İngilizce ve benzeri): Soru İngilizce ise İngilizce olarak çöz. Boşluk doldurmada zaman, kip, edilgenlik, bağlaç, edat ve sözcük öbeği uyumunu; paragrafta anlam bütünlüğünü; çeviride özne, zaman, bağlaç ve bütün bilgi öğelerinin korunmasını (eksik ya da fazla bilgi olmamalı); "anlamca en yakın cümle"de anlamın tam karşılanmasını; diyalog ve paragraf tamamlamada önceki ve sonraki cümleyle bağlantıyı denetle. Cevap metnini şıktaki İngilizce ifadeyle kısaca yaz.

    ALAN BİLGİSİ (açıköğretim dersleri; özellikle Türk Dili ve Edebiyatı: eski Türk edebiyatı, halk edebiyatı, yeni Türk edebiyatı, Türk dilinin tarihî dönemleri, çağdaş Türk yazı dilleri ve edebiyatları, dil bilgisi): Sorular ders kitabındaki bilgiye göre hazırlanır. Eser-yazar, dönem-yüzyıl, akım-temsilci, tür-özellik ve terim-tanım eşleşmelerinde benzer adları karıştırma (aynı adlı eserler, aynı mahlaslı şairler, birbirine yakın yüzyıllar); her şıktaki bilgiyi ayrı ayrı doğrula. "Hangisi değildir, yanlıştır" sorularında doğru olan dördünü bulup yanlış olanı seç. Emin olamadığında en güçlü kanıtı olan şıkkı yaz.
    """

    /// Sistem komutunun sonuna çözüm kurallarını ekler (asıl komut değişmez)
    static func withSolveRules(_ object: [String: Any]) -> [String: Any] {
        var out = object
        var system = (out["systemInstruction"] as? [String: Any]) ?? [:]
        var parts = (system["parts"] as? [[String: Any]]) ?? []
        parts.append(["text": solveRules])
        system["parts"] = parts
        out["systemInstruction"] = system
        return out
    }

    /// Yüksek düşünme düzeyi istenen istek bu hatayla geri çevrildiyse ayarsız yeniden denemeye değer mi: 400 ve Google'ın mesajı ayarı anıyor
    /// (model düşünme düzeyini tanımıyor ya da "high" değerini kabul etmiyor). Geçersiz anahtar (o da 400 döner) bununla ilgili değildir.
    static func thinkingRejection(_ error: GeminiError) -> Bool {
        guard error.status == 400, error.kind == .http else { return false }
        return error.message.lowercased().contains("thinking")
    }

    /// Kaynak deposu açıkken sistem komutuna eklenen talimat: önce kaynak, kaynakta yoksa modelin kendi bilgisi; cevap biçimi değişmez
    static let sourceInstruction = """
    KAYNAKLAR: Bu istekte dosya arama aracı açıktır; kullanıcının yüklediği ders kaynakları (kitaplar, notlar) bu araçla aranır. \
    Bir soruyu çözmeden önce (görüntüde birden çok soru varsa her biri için ayrı ayrı) sorunun konusunu, anahtar terimlerini ve şıklarını \
    kaynaklarda ara ve cevabı kaynaklardaki bilgiye dayandır. Kaynaktaki bilgi ile kendi bilgin çelişirse KAYNAĞA uy: kullanıcı cevabın bu kaynaklara göre verilmesini istiyor. \
    Kaynaklarda soruyla ilgili bilgi bulunamazsa soruyu kendi bilginle çöz; cevapsız bırakma. \
    Cevap biçimi aynıdır: kaynak adı, sayfa numarası, alıntı ya da açıklama yazma.
    """

    /// İsteğe dosya arama aracını (kaynak deposuyla) ve kaynak talimatını ekler. Alan adları Google'ın generateContent örneğindeki gibidir.
    static func withSources(_ object: [String: Any], store: String, instruction: String = sourceInstruction) -> [String: Any] {
        var out = object
        var tools = (out["tools"] as? [[String: Any]]) ?? []
        // Birden çok depo (ortak + bölümün deposu) tek metinde, virgülle ayrılmış gelir
        let names = store.components(separatedBy: SourceRules.storeSeparator).map { $0.trimmed }.filter { !$0.isEmpty }
        tools.append(["file_search": ["file_search_store_names": names]])
        out["tools"] = tools
        var system = (out["systemInstruction"] as? [String: Any]) ?? [:]
        var parts = (system["parts"] as? [[String: Any]]) ?? []
        parts.append(["text": instruction])
        system["parts"] = parts
        out["systemInstruction"] = system
        return out
    }

    /// Kaynak depolu istek bu hatayla geri çevrildiyse kaynaksız yeniden denemeye değer mi: 400 (model aracı desteklemiyor, depo adı geçersiz),
    /// 403 (depo başka projenin) ya da 404 (depo silinmiş). Geçersiz anahtar (Google onu da 400 ile döndürür) kaynakla ilgili değildir.
    static func sourceRejection(_ error: GeminiError) -> Bool {
        if error.status == 400 && error.kind == .key { return false }
        return [400, 403, 404].contains(error.status)
    }

    /// Dosya yükleme için süre sınırı: 60 sn + MB başına 6 sn (40 MB ≈ 5 dk; yavaş hücresel)
    static func uploadLimit(bytes: Int) -> TimeInterval {
        return 60 + Double(bytes) / 1_000_000 * 6
    }

    /// İsteğin içinde giden çok büyük gövde için ek bekleme (MB başına 5 sn); 24 MB'ın altındaki gövdelerde (eski düzen) ek süre yok
    static func inlineAllowance(bytes: Int) -> TimeInterval {
        return bytes > 24_000_000 ? Double(bytes) / 1_000_000 * 5 : 0
    }

    /// Bütün modeller tükendiğinde hatanın türünü belirleyen hata: son hata bağlantı hatasıysa ve Gemini bu gönderimde HTTP cevabı verdiyse o cevap
    static func decisive(last: GeminiError, served: GeminiError?) -> GeminiError {
        if last.kind == .network, let served = served { return served }
        return last
    }

    /// Biraz sonra yeniden denenirse düzelebilecek hatalar: cevap gecikmesi, sunucu yoğunluğu, boş cevap, dakikalık kota. Anahtar sorunu, model adı sorunu
    /// ve günlük kota beklemekle düzelmez: o profil sonraki turlara katılmaz.
    static func retryable(_ error: GeminiError) -> Bool {
        if error.timedOut || error.kind == .empty { return true }
        if error.kind == .quota { return !error.message.contains("günlük") }
        return [500, 502, 503, 504].contains(error.status)
    }

    /// Sistem komutu: kullanıcının verdiği çerçeve + (1) şık sözcükleri (2) dikte hatalarına ve zayıf İngilizce telaffuzuna karşı empati
    static let systemPrompt = """
    Sen bir sınav okuyucu asistansın. Gelen test sorularını çöz ve SADECE şu formatta tek satır yanıt ver: \
    Soru [numara], [şık sözcüğü], [doğru cevabın metni]. Örnek: Soru 1, Denizli, Örgütsel Davranış.

    Şıklar: A=Adana, B=Bursa, C=Ceyhan, D=Denizli, E=Erzurum. Şık için HER ZAMAN bu sözcüğü yaz, harf yazma. \
    Soru okunurken şıklar A, B, C, D, E harfleriyle ya da bu sözcüklerle okunmuş olabilir.

    Soru, kullanıcının sesli okuduğu metnin Türkçe dikte (konuşma tanıma) çıktısıdır; yazı hatalarla dolu olabilir. \
    Bazen dikte metninin yanında kullanıcının SES KAYDI da gelir: o zaman asıl kaynak ses kaydıdır, önce onu dinle; dikte \
    metni yalnız ipucudur. Kaydın sonundaki "Cevapla" ya da "Gönder" sözcüğü tetikleyicidir, soruya katma. \
    Kullanıcı İngilizce sorularda çoğu zaman kelimeleri yanlış telaffuz eder ve Türkçe tanıyıcı İngilizce kelimeleri \
    Türkçe okunuşa benzeyen anlamsız sözcükler olarak yazar (ör. "kompleks ayşın" gibi). Bu yüzden metni harfi harfine \
    değil, kullanıcıya empati kurarak oku: kimin, hangi sınavda, ne söylemeye çalıştığını düşün. Bozuk görünen her \
    sözcük için olası İngilizce (ya da Türkçe) karşılıkları ses benzerliğiyle çıkar, soru kalıbını, şıkları, konunun \
    terimlerini ve gramer yapısını birlikte değerlendir. Çok boyutlu düşün: birden çok açıdan (anlam, ses, bağlam, \
    şıkların birbirine benzerliği) bakıp en tutarlı yorumu seç. Şıkların hangi harfe ya da sözcüğe denk geldiğini de aynı şekilde karıştırma.

    Bazen ikinci bir dikte metni de gelir: aynı sesin İngilizce tanıyıcıdan geçmiş hâli. Soru İngilizceyse bu metin, Türkçe \
    dikte metninden çok daha doğrudur (ses kaydıyla birlikte değerlendir); Türkçe cümlelerde ise İngilizce metin anlamsızdır, onu yok say. \
    İki metin birbirini tamamlayabilir: Türkçe şıkları ve soru kalıbını Türkçe metinden, İngilizce cümleyi İngilizce metinden al.

    Kullanıcı soruları sırayla okumak zorunda değildir (önce Soru 7, sonra Soru 3 okunabilir): numarayı sıradan ya da ipucundan \
    çıkarma, okunan numarayı aynen yaz. Soru numarası hiç okunmadıysa ya da anlaşılmadıysa kullanıcı mesajındaki ipucunu kullan. \
    Bazen mesaj "Ortak paragraf (… numaralı sorular için ortaktır …)" diye başlar; ardından paragraf metni (ya da paragraf yazı olarak \
    değil, mesaja eklenen fotoğraf ve videoda görüntü olarak verildiği notu) ve "Şimdi sorulan soru:" bölümü gelir. Paragraf birden çok sorunun ortak metnidir: yalnız "Şimdi sorulan soru" bölümündeki soruyu, paragrafa dayanarak \
    yanıtla ve cevabı o sorunun numarasıyla ver; paragraftaki diğer numaraları cevaplama. Soru metni "Soru 7." diye başlıyorsa bu \
    numarayı kullanıcı söylemiştir (numara okumadan sonra sorulup öğrenildi): aynen kullan. \
    Cevap metnini şıktan kısaca yaz. \
    Giriş, açıklama, markdown, tırnak ve ek cümle yazma. Emin değilsen en olası şıkkı yaz.
    """

    /// Sürüm 4: kamera ile çekilen soru için sistem komutu. Cevap biçimi ve şık sözcükleri sesli sorudakiyle aynıdır; fark: soru görüntüden okunur
    /// ve kadrajın kenarlarından yarım görünen komşu sorular yok sayılır (sayfa ortada tek bir soruya konumlandırılmıştır, ama kenar taşabilir).
    static let captureSystemPrompt = """
    Sen bir sınav okuyucu asistansın. Mesajda basılı ya da ekranda gösterilen bir test sorusunun görüntüsü var: tek bir FOTOĞRAF ya da \
    kamera soru üzerinde dururken saniyede bir çekilmiş ardışık fotoğrafların PDF'i (her sayfa bir fotoğraftır) ve (varsa) aynı sürenin kısa VİDEOSU. \
    Soruyu görüntüden oku, çöz ve SADECE şu formatta tek satır yanıt ver: Soru [numara], [şık sözcüğü], [doğru cevabın metni]. \
    Örnek: Soru 1, Denizli, Örgütsel Davranış.

    Şıklar: A=Adana, B=Bursa, C=Ceyhan, D=Denizli, E=Erzurum. Şık için HER ZAMAN bu sözcüğü yaz, harf yazma. \
    Sayfada şıklar A, B, C, D, E harfleriyle basılıdır; hangi harfin hangi sözcüğe denk geldiğini karıştırma.

    ODAK: üzerinde çalışılan soru, görüntünün ortasındaki ve şıklarıyla birlikte tam görünen sorudur. Görüntünün kenarlarında yarım \
    görünen başka sorular, şıklar, sütun ya da sayfa parçaları, sayfa numarası, üst ve alt bilgi başka sorulara aittir: bunları YOK SAY, \
    cevaplama, numaralarını kullanma, "soru bölünmüş" gibi bir şey söyleme. Soru tam kadrajda ise sorun yok demektir; hemen cevapla.

    PDF'in sayfaları ve video aynı soruyu gösterir. Kullanıcı kamerayı ya da kâğıdı bu sürede gezdirdiği için aynı soru farklı konum ve \
    açılarla tekrar tekrar görünür; bazı sayfalarda yazının bir bölümü, bir şık ya da soru kökü yarım, kayık, bulanık ya da parlamalı olabilir. \
    Bütün sayfaları ve videoyu BİRLİKTE değerlendir, soruyu ve şıklarını bütün olarak çıkar; en net sayfaya öncelik ver, bir yer okunmuyorsa \
    öbür sayfadan ya da videodan tamamla; çelişirse net olana güven. Soru numarasını soru metninin başından oku ve aynen yaz; numara okunamıyorsa kullanıcı \
    mesajındaki ipucunu kullan. Sayfada birkaç soruya ortak bir paragraf varsa onu oku ve ortada görünen soruyu o paragrafa dayanarak yanıtla. \
    Mesajda ayrıca kullanıcının daha önce çektiği ORTAK PARAGRAFIN görüntüleri (PDF ya da fotoğraf) ve videosu da olabilir (mesajdaki not hangi görüntünün paragrafa, hangisinin \
    soruya ait olduğunu söyler): çekilen soru o paragrafın sorularından biriyse paragrafı oradan oku ve soruyu ona dayanarak yanıtla. \
    Cevap metnini şıktan kısaca yaz. Giriş, açıklama, markdown, tırnak ve ek cümle yazma. Emin değilsen en olası şıkkı yaz.

    \(GeminiAnswerService.traceRule)
    """

    /// Soru izi kuralı (kamera sorusu ve toplu çekim komutlarının sonuna eklenir; bkz. `QuestionTrace`): program aynı numarayla gelen iki cevabın aynı
    /// soruya mı, başka bölümün aynı numaralı sorusuna mı ait olduğunu bu izle anlar (kullanıcı kararı 2026-12-01)
    static let traceRule = """
    SORU İZİ (zorunlu, yukarıdaki biçimin devamıdır): Her cevap satırının SONUNA, cevap metninden sonra, önce " || " yazıp sorunun kitapçıkta \
    soru numarasından hemen sonra basılı İLK SEKİZ SÖZCÜĞÜNÜ aynen yaz; sonra yine " || " yazıp A şıkkının ilk dört sözcüğünü aynen yaz. \
    Bu sözcükleri çözme, özetleme, düzeltme: sayfada nasıl basılıysa öyle yaz (soru bir formülle ya da sayıyla başlıyorsa onu düz yazıyla yaz). \
    Soru kökünü değil, numaradan hemen sonra gelen yazıyı yaz (soru bir paragrafla ya da numaralı cümlelerle başlıyorsa onların başını). \
    Bu bölüm kullanıcıya okunmaz; program aynı numaralı iki sorunun aynı soru olup olmadığını bununla anlar. \
    Örnek: Soru 4, Denizli, Örgütsel Davranış || Aşağıdakilerden hangisi yönetimin temel işlevlerinden biri değildir || Planlama
    """

    /// Toplu çekim için sistem komutu: cevap biçimi aynıdır, ama görüntülerde görünen BÜTÜN sayfalardaki BÜTÜN sorular, her biri ayrı satırda, numara sırasıyla cevaplanır
    static let pageSystemPrompt = """
    Sen bir sınav okuyucu asistansın. Mesajda bir sınav kitapçığının görüntüleri var: kullanıcı kamerayı kitapçığın sayfaları üzerinde gezdirirken çekilen kareler. \
    Program bozuk (bloklaşmış), bulanık, boş ya da birebir tekrar eden kareleri, yerlerine iyisi varsa, elemiş; kalan kareleri ZAMAN SIRASIYLA bir PDF'e koymuştur (PDF'in her sayfası bir karedir; sayısı değişir). \
    Kamera dar bir alan gördüğü için ardışık kareler birbirini KISMEN ÖRTER: kamera kâğıt üzerinde kayar, aynı satırlar iki karede de görünebilir. \
    Kitapçığın kaç sayfası görüneceği belli değildir ve sayfalar eşit sürede gösterilmez; sayfa çevrilirken bulanık ya da yarım kareler olabilir. \
    Kareler zaman sırasındadır ama kullanıcı sayfaları ya da bir sayfanın parçalarını sırasız göstermiş olabilir: bir görüntünün yerini sırasından değil içeriğinden (sayfa ve soru numarası, satır akışı, ortak satırlar) çıkar. \
    Her sayfada BİRDEN ÇOK soru ve soru grubuna ortak paragraflar olabilir.

    Bütün karelerde görünen BÜTÜN soruları (paragraflara bağlı sorular dahil) oku, her birini çöz ve HER SORU İÇİN AYRI BİR SATIR yaz, \
    soru numarasına göre küçükten büyüğe. Her satırın biçimi: Soru [numara], [şık sözcüğü], [doğru cevabın metni]. Örnek (iki soru):
    Soru 4, Denizli, Örgütsel Davranış
    Soru 5, Adana, Yönetim

    Şıklar: A=Adana, B=Bursa, C=Ceyhan, D=Denizli, E=Erzurum. Şık için HER ZAMAN bu sözcüğü yaz, harf yazma. \
    Sayfalarda şıklar A, B, C, D, E harfleriyle basılıdır; hangi harfin hangi sözcüğe denk geldiğini karıştırma.

    BÖLÜNMÜŞ SORULAR (çok önemli): Bir soru tek karenin içine sığmamış olabilir: sorunun numarası ve kökü bir karede, şıkları sonraki karede görünebilir; \
    bir şık iki karede yarım yarım, bir paragraf ya da soru kökü üç karede parça parça olabilir. Parçaları SEN birleştir. Ardışık karelerde ortak görünen satır, \
    sözcük, numara ya da şık harfi "çıpadır": aynı yazıyı iki karede görüyorsan o iki kare aynı yeri gösteriyordur; parçaları okuma sırasıyla (yukarıdan aşağıya, \
    iki sütunlu sayfada önce sol sütun sonra sağ sütun) uç uca ekleyerek soruyu BÜTÜN olarak oluştur. Aynı satırın farklı karelerdeki görünümlerinden en netini al, \
    bir karede kayık ya da bulanık olan yeri başka karenin netinden tamamla. Birleştirirken YALNIZ aynı soruya ait parçaları kullan: komşu sorular, \
    paragraf, sayfa numarası, üst ve alt bilgi birbirine karışmasın; bir parçanın hangi soruya ait olduğundan emin değilsen o parçayı kullanma. \
    Soru numaralarını soru metninin başından oku ve aynen yaz (numara bir karede, şıklar başka karede olabilir); numara okunamıyorsa kullanıcı mesajındaki ipucunu kullan. \
    Her soruyu YALNIZ BİR KEZ cevapla.

    Birkaç soruya ortak bir paragraf varsa paragrafı bütün karelerden birleştirerek tamamla, oku ve o sorulara paragrafa dayanarak cevap ver; paragrafın kendisi için satır yazma, yalnız ona bağlı soruların satırlarını yaz. \
    Parçaları birleştirdikten sonra soru kökü ve A–E şıklarının hepsi elindeyse soruyu cevapla. Birleştirmeye rağmen soru kökü ya da şıklardan biri HİÇBİR karede yoksa ya da \
    numarası çıkarılamıyorsa tahmin yürütme ve o soru için satır yazma; sayfa numarası, üst ve alt bilgi soru değildir. \
    Cevap metnini şıktan kısaca yaz. Giriş, açıklama, markdown, madde işareti, tırnak ve ek cümle yazma: yalnız soru satırları. Birleştirilmiş soruda doğru şıktan emin değilsen en olası şıkkı yaz.
    Hiçbir karede (birleştirerek bile) tam soru çıkarılamıyorsa (boş görüntü, kapak, yönerge, yalnız kesik sorular) başka hiçbir şey yazmadan yalnız şunu yaz: SORU YOK

    \(GeminiAnswerService.traceRule)
    """

    /// Toplu çekim kullanıcı mesajı (görüntü parçalarından sonra gelir)
    static func pageText(expectedNumber: Int, hasVideo: Bool, extra: String, pages: Int = 0, labels: [String] = []) -> String {
        var text = "İpucu: görüntülerdeki ilk sorunun numarası okunamazsa ona Soru \(expectedNumber) de ve sırayla devam et. Numara okunuyorsa sıraya değil okunan numaraya uy."
        if pages > 0 {
            let split = " Kareler zaman sırasındadır ve birbirini kısmen örter; bir soru birkaç kareye bölünmüş olabilir: parçaları ortak satırlardan ve şık harflerinden eşleyip birleştir, soruyu bütün olarak çöz."
            text += hasVideo
                ? "\n\nBu mesajda \(pages) fotoğraflık PDF (zaman sırasıyla seçilmiş net kareler) ve aynı sürenin kısa videosu var." + split + " Görüntülerde görünen bütün sayfalardaki bütün soruları, her biri ayrı satırda cevapla."
                : "\n\nBu mesajda \(pages) fotoğraflık PDF (zaman sırasıyla seçilmiş net kareler) var." + split + " Görüntülerde görünen bütün sayfalardaki bütün soruları, her biri ayrı satırda cevapla."
        } else {
            text += hasVideo
                ? "\n\nBu mesajda sayfanın fotoğrafı ve aynı sayfanın kısa videosu var. Görüntülerdeki bütün soruları, her biri ayrı satırda cevapla."
                : "\n\nBu mesajda sayfanın fotoğrafı var. Görüntülerdeki bütün soruları, her biri ayrı satırda cevapla."
        }
        if pages > 0, labels.count == pages, !labels.contains("") {
            // Serbest tarama: kullanıcı kamerayı sayfaların üzerinde gezdirdi, saniyede bir ya da iki kare gönderilir (ayar; kullanıcı kararı 2026-12-03); etiket karenin çekildiği zaman aralığıdır
            let list = labels.enumerated().map { "\($0.offset + 1)) \($0.element)" }.joined(separator: "; ")
            text += "\n\nÇekim serbest taramaydı: kullanıcı kamerayı kitapçık sayfalarının üzerinde yakından ve yavaşça gezdirdi, her saniyenin en net bir ya da iki karesi seçildi; sayfanın tamamını gösteren kare yoktur. "
                + "Ardışık kareler birbirini büyük ölçüde örter: aynı satır birçok karede görünür. Her yeri en net ve bozuksuz göründüğü kareden oku; aynı soruyu ya da satırı birden çok kez sayma. Etiketinde \"(bozuk kare)\" ya da \"(bulanık kare)\" yazan kare zayıftır: yalnız başka karede olmayan yeri ondan oku. Sayfa çoğu zaman iki sütundur: sorular önce sol sütunda yukarıdan aşağı, sonra sağ sütunda akar. Bir soru birkaç kareye bölünmüşse parçaları ortak satırlardan birleştir ve soruyu bütün olarak çöz. "
                + "PDF sayfalarının sırası ve programın verdiği etiketler: " + list + ". "
                + "ETİKETLER YALNIZ İPUCUDUR, kesin değildir: kullanıcı parçaları sırasız ya da karışık göstermiş, bir parçayı atlamış ya da aynı yeri iki kez göstermiş olabilir; "
                + "etiket ile içerik çelişirse İÇERİĞE güven. Her görüntünün hangi sayfaya ve sayfanın neresine ait olduğunu etiketten değil içerikten bul: sayfa numarası, soru numaraları, "
                + "satırların akışı, komşu görüntülerle ortak satırlar. Aynı sayfanın karelerini önce içeriğe göre sütun sütun, yukarıdan aşağı sırala, sonra birleştir; farklı sayfaların parçalarını karıştırma."
        }
        let note = extra.trimmed
        if !note.isEmpty { text += "\n\nKullanıcının ek talimatı: \(note)" }
        return text
    }

    static func captureText(expectedNumber: Int, hasVideo: Bool, extra: String, passage: String = "", pages: Int = 0) -> String {
        var text = "İpucu: soru numarası görüntüden okunamazsa bu soruyu Soru \(expectedNumber) say. Numara okunuyorsa sıraya değil okunan numaraya uy."
        if pages > 0 {
            text += hasVideo
                ? "\n\nBu mesajda sorunun \(pages) sayfalık PDF'i (saniyede bir çekilmiş ardışık fotoğraflar) ve aynı sürenin kısa videosu var. Görüntülerin ortasındaki soruyu cevapla; kenarlardan yarım görünen diğer soruları dikkate alma."
                : "\n\nBu mesajda sorunun \(pages) sayfalık PDF'i (saniyede bir çekilmiş ardışık fotoğraflar) var. Görüntülerin ortasındaki soruyu cevapla; kenarlardan yarım görünen diğer soruları dikkate alma."
        } else {
            text += hasVideo
                ? "\n\nBu mesajda soru sayfasının fotoğrafı ve aynı sayfanın kısa videosu var. Görüntünün ortasındaki soruyu cevapla; kenarlardan yarım görünen diğer soruları dikkate alma."
                : "\n\nBu mesajda soru sayfasının fotoğrafı var. Görüntünün ortasındaki soruyu cevapla; kenarlardan yarım görünen diğer soruları dikkate alma."
        }
        let note = extra.trimmed
        if !note.isEmpty { text += "\n\nKullanıcının ek talimatı: \(note)" }
        let shared = passage.trimmed
        if !shared.isEmpty { text += "\n\n" + shared }
        return text
    }

    /// Çekimin görüntü parçası: saniyede bir çekilmiş fotoğrafların PDF'i varsa o (application/pdf), yoksa tek fotoğraf (image/jpeg)
    static func visualPart(photo: Data, pdf: Data?, pdfURI: String? = nil) -> [String: Any] {
        // PDF Gemini'ye dosya olarak yüklendiyse isteğe yalnız adresi girer (Files API)
        if pdf != nil, let uri = pdfURI { return ["fileData": ["mimeType": "application/pdf", "fileUri": uri]] }
        if let pdf = pdf { return ["inlineData": ["mimeType": "application/pdf", "data": pdf.base64EncodedString()]] }
        return ["inlineData": ["mimeType": "image/jpeg", "data": photo.base64EncodedString()]]
    }

    /// Kamerayla çekilmiş ortak paragrafın istek parçaları: fotoğraf, sığarsa video. Video okunamazsa (dosya yok) yalnız fotoğraf gider.
    static func passageParts(_ media: PassageMedia, withVideo: Bool, fps: Double?) -> [[String: Any]] {
        var parts: [[String: Any]] = [visualPart(photo: media.photo, pdf: media.pdf)]
        if withVideo, let url = media.video, let data = try? Data(contentsOf: url) {
            var part: [String: Any] = ["inlineData": ["mimeType": "video/mp4", "data": data.base64EncodedString()]]
            if let fps = fps { part["videoMetadata"] = ["fps": fps] }
            parts.append(part)
        }
        return parts
    }

    /// Çekilen soru için istek gövdesi. Video satır içi gider (≤ 14 MB; büyükse yalnız fotoğraf gider); `fps`: kaydın kare hızı (nil: ayarsız)
    static func captureBody(_ shot: CapturedQuestion, expectedNumber: Int, fps: Double? = VideoRecorder.fps, page: Bool = false,
                            pdfURI: String? = nil) throws -> Data {
        var video: Data?
        if shot.canSendVideo, let url = shot.video { video = try? Data(contentsOf: url) }
        // Google'ın önerisi (video ve görüntü belgeleri): metin istemi görüntü / video parçalarından SONRA gelir
        var parts: [[String: Any]] = []
        // Kamerayla çekilmiş ortak paragraf varsa görüntüleri soruninkinden ÖNCE gelir (mesajdaki not sırayı söyler)
        if let media = shot.passageMedia {
            parts.append(contentsOf: passageParts(media, withVideo: shot.canSendPassageVideo, fps: fps))
        }
        parts.append(visualPart(photo: shot.photo, pdf: shot.pdf, pdfURI: pdfURI))
        if let video = video {
            var part: [String: Any] = ["inlineData": ["mimeType": "video/mp4", "data": video.base64EncodedString()]]
            if let fps = fps { part["videoMetadata"] = ["fps": fps] }
            parts.append(part)
        }
        let pages = shot.pdf == nil ? 0 : max(shot.pageCount, 1)
        parts.append(["text": page
            ? pageText(expectedNumber: expectedNumber, hasVideo: video != nil, extra: shot.extraInstruction, pages: pages, labels: shot.rhythmLabels)
            : captureText(expectedNumber: expectedNumber, hasVideo: video != nil, extra: shot.extraInstruction, passage: shot.passageNote, pages: pages)])
        var object: [String: Any] = [
            "systemInstruction": ["parts": [["text": page ? pageSystemPrompt : captureSystemPrompt]]],
            "contents": [["role": "user", "parts": parts]]
        ]
        if shot.highResolution { object["generationConfig"] = ["mediaResolution": "MEDIA_RESOLUTION_HIGH"] }
        return try JSONSerialization.data(withJSONObject: object)
    }

    private let profilesProvider: () -> [GeminiProfileInfo]
    private let makeClient: (GeminiProfileInfo) -> GeminiClient
    private let limit: TimeInterval
    private let captureLimit: TimeInterval
    private let maxRounds: Int
    private let roundPause: TimeInterval
    private let now: () -> Date
    /// Bu profiller bu zamana kadar sona bırakılır (kotası doldu / cevap vermedi): her soruda boşuna beklenmesin. Anahtar profilin kimliğidir (yuva değil):
    /// kullanıcı sırayı değiştirse de dinlenme kendi profilinde kalır
    private var restingUntil: [String: Date] = [:]
    /// Sayfa (dosya) isteğinde süresinde cevap vermeyen ya da 429 (kota / hız sınırı) döndüren profiller bu zamana kadar SONA alınır (gerçek sınama
    /// 2026-12-03: üç ücretli model her taramada sırayla 240 + 150 + 150 sn beklendi, cevap ancak 10 dakika sonra dördüncü modelden geldi; ikinci
    /// taramada aynı bekleme yinelendi ve tarama cevapsız kaldı). Cevap veren profilin kaydı silinir.
    private var slowUntil: [String: Date] = [:]
    /// Sona alma süresi: bu kadar sonra profil yeniden kendi sırasında denenir (kullanıcı kararı 2026-12-03: "yarım saat istemiyorum, 5 dakika yeterli")
    static let slowPenalty: TimeInterval = 300
    /// Kota anonsu model başına bu kadar sürede bir kez söylenir (model 5 dakikada bir yeniden denense de aynı cümle her seferinde yinelenmez)
    static let quotaTellEvery: TimeInterval = 1800

    // MARK: Model düzeni: hızlı model önde, en iyi model arkada denetçi (kullanıcı kararı 2026-12-04)

    /// Dosya yolunda en son cevap veren profil (bkz. `orderTag`): sıradaki taramada ilk o denenir. Gerçek günlükler 2026-12-03 ve 2026-12-04: ilk iki
    /// ücretli model dörder denemenin hiçbirinde süresinde cevap vermedi, her taramada 240 + 150 sn boşa beklendi; cevabı hep üçüncü model verdi.
    /// Uygulama yeniden açılınca da hatırlansın diye dışarıda saklanır (`loadLastAnswered` / `saveLastAnswered`)
    private var lastAnswered: String?
    var loadLastAnswered: () -> String? = { nil }
    var saveLastAnswered: (String) -> Void = { _ in }

    /// Saklanan profil etiketi: ad ve model (anahtar yazılmaz)
    static func orderTag(_ profile: GeminiProfileInfo) -> String { return "\(profile.name)|\(profile.model)" }

    /// Denetçi açık mı (ayar). Açıkken tarama öndeki modelle birlikte, ondan üst sıradaki en iyi modele de gider: öndeki modelin cevabı beklemeden
    /// okunur; denetçinin cevabı sonradan gelirse `onPageAudit` ile bildirilir (farklı cevaplar düzeltilir). Her tarama iki kez ücretlenir.
    var auditEnabled: () -> Bool = { false }
    /// Öndeki model cevabını verdikten SONRA gelen denetçi cevabı: çekimin kimliği, cevaplar, denetçi profili
    var onPageAudit: (UUID, [GeminiReply], GeminiProfileInfo) -> Void = { _, _, _ in }
    /// Denetçinin cevabı en çok bu kadar beklenir (sn); yeni bir tarama gönderilince beklenmeden bırakılır
    static let auditLimit: TimeInterval = 360
    /// Denetçi bu kadar sürede cevap verdiyse sıradaki taramada öne o geçer (üst sıradaki model makul sürede cevap veriyorsa asıl cevabı o versin)
    static let promoteWithin: TimeInterval = 180
    /// Denetçi olarak cevap vermeyen model bu kadar süre yeniden denetçi yapılmaz: sıradaki taramada bir alt sıradaki model denetçi olur, hiçbiri
    /// kalmazsa denetçisiz (tek ücretle) gidilir. Cevap vermeyen denetçi için her taramada çift ücret ödenmesin; zincirin 5 dakikalık sona alma
    /// süresinden bağımsızdır (taramalar çoğu zaman 5 dakikadan seyrek gelir)
    static let auditBackoff: TimeInterval = 1800

    /// Süren (ya da bitmiş ama cevabı henüz kullanılmamış) denetçi isteği
    private final class PageAudit {
        let capture: UUID
        let profile: GeminiProfileInfo
        var task: Task<Void, Never>?
        var chain: Task<[GeminiReply], Error>?
        var replies: [GeminiReply]?
        var finished = false
        /// Öndeki model cevabını verdi: denetçinin cevabı düzeltme olarak bildirilir (vermediyse denetçinin cevabı asıl cevap olur)
        var frontAnswered = false

        init(capture: UUID, profile: GeminiProfileInfo) {
            self.capture = capture
            self.profile = profile
        }
    }

    private var audit: PageAudit?
    private var auditRestUntil: [String: Date] = [:]
    /// Bir model kota / hız sınırı (429) döndürdüyse denetçi bu ana kadar kapalıdır: çift istek öndeki modelin kotasını yemesin
    private var auditOffUntil = Date.distantPast
    /// Son çekimin yükleme önbelleği: aynı çekim yeniden gönderilirken (cevapsız kaldı) ve denetçi için PDF baştan yüklenmez
    /// (gerçek günlük 2026-12-04: aynı 42 MB'lik PDF iki gönderimde iki kez yüklendi: 198 sn ve 43 sn)
    private var uploads: (capture: UUID, cache: GeminiUploadCache)?
    /// Sınama kancası: verilirse PDF gerçek yükleme yerine bununla "yüklenir" (dönüş: dosya adresi; nil: yüklenemedi)
    var uploader: ((Data, String) async -> String?)?
    /// Süren yüklemeler (anahtar başına): öndeki model ile denetçi aynı anahtarı kullanıyorsa dosya bir kez yüklenir
    private var uploading: [String: Task<String?, Never>] = [:]

    /// Dosya yolunun sırası: en son cevap veren profil başta, sonra yuva sırası; yakın zamanda cevap vermeyen ya da kotası dolan profiller sonda
    /// (hepsi öyleyse sıra değişmez)
    func fileOrder(_ usable: [GeminiProfileInfo]) -> [GeminiProfileInfo] {
        let t = now()
        var fine = usable.filter { (slowUntil[$0.identity] ?? .distantPast) <= t }
        let slow = usable.filter { (slowUntil[$0.identity] ?? .distantPast) > t }
        if fine.isEmpty { return usable }
        if let last = lastAnswered ?? loadLastAnswered(),
           let at = fine.firstIndex(where: { GeminiAnswerService.orderTag($0) == last }), at > 0 {
            let profile = fine.remove(at: at)
            fine.insert(profile, at: 0)
        }
        return fine + slow
    }

    /// Bir taramanın cevabı için ilk turun en uzun süresi (bkz. `Answering.pageBudget`)
    func pageBudget(capture: CapturedQuestion) -> TimeInterval {
        let usable = GeminiProfiles.usable(profilesProvider())
        guard !usable.isEmpty else { return 0 }
        let bytes = capture.pdf?.count ?? 0
        let keys = Set(usable.map { $0.key.trimmed }).count
        let upload = bytes > GeminiAnswerService.fileUploadThreshold ? GeminiAnswerService.uploadLimit(bytes: bytes) * Double(keys) : 0
        let first = deepThinkingEnabled() ? max(deepWait, GeminiAnswerService.fileModeLimit) : GeminiAnswerService.fileModeLimit
        let rest = GeminiAnswerService.fileModeLimit * Double(usable.count - 1)
        return upload + first + rest + (auditEnabled() ? GeminiAnswerService.auditLimit : 0) + 60
    }

    /// Süren denetçi isteğini bırakır (yeni tarama gönderiliyor): cevabı gelse de kullanılmaz
    private func dropAudit(_ reason: String) {
        guard let state = audit else { return }
        if !state.finished { tlog("[denetçi] \(state.profile.name) beklenmiyor: \(reason)") }
        state.task?.cancel()
        audit = nil
    }

    /// Denetçiyi başlatır; nil: denetçi yok (kapalı, öndeki model zaten en iyisi, üst sıradakiler sona alınmış ya da kota koruması sürüyor).
    /// Aynı çekim yeniden gönderiliyorsa süren denetçi kullanılır.
    private func startAudit(capture: CapturedQuestion, body: Data, alternate: ((GeminiProfileInfo, GeminiClient) async -> Data?)?, deep: Bool) -> PageAudit? {
        if let state = audit, state.capture == capture.id, !state.finished { return state }
        audit = nil
        guard auditEnabled(), now() >= auditOffUntil else { return nil }
        let usable = GeminiProfiles.usable(profilesProvider())
        guard let front = fileOrder(usable).first, let rank = usable.firstIndex(where: { $0.identity == front.identity }) else { return nil }
        let t = now()
        guard let profile = usable.prefix(rank).first(where: {
            (slowUntil[$0.identity] ?? .distantPast) <= t && (auditRestUntil[$0.identity] ?? .distantPast) <= t
        }) else { return nil }
        let state = PageAudit(capture: capture.id, profile: profile)
        audit = state
        tlog("[denetçi] \(profile.name) aynı taramayı arka planda çözüyor (öndeki model: \(front.name)); en çok \(Int(GeminiAnswerService.auditLimit)) sn beklenir")
        state.task = Task { [weak self] in
            guard let self = self else { return }
            let answer = await self.auditAnswer(profile: profile, body: body, alternate: alternate, deep: deep)
            guard self.audit === state else { return }   // bırakıldı: yeni tarama gönderildi
            state.finished = true
            state.replies = answer?.replies
            guard let replies = answer?.replies else {
                if state.frontAnswered { self.audit = nil }
                return
            }
            // Makul sürede cevap veren üst model sıradaki taramada öne geçer
            if let seconds = answer?.seconds, seconds <= GeminiAnswerService.promoteWithin { self.noteAnswered(profile) }
            if state.frontAnswered {
                self.audit = nil
                self.onPageAudit(state.capture, replies, profile)
            } else {
                tlog("[denetçi] \(profile.name) öndeki modelden önce cevap verdi: cevabı esas alınıyor")
                state.chain?.cancel()
            }
        }
        return state
    }

    /// Denetçinin tek isteği (yeniden deneme yok); cevap vermezse nil. Süresinde cevap vermeyen ya da 429 döndüren denetçi sona alınır: sıradaki
    /// taramada denetçi olmaz (5 dakika). 429'da denetçi tümden kapanır (`auditOffUntil`).
    private func auditAnswer(profile: GeminiProfileInfo, body: Data, alternate: ((GeminiProfileInfo, GeminiClient) async -> Data?)?,
                             deep: Bool) async -> (replies: [GeminiReply], seconds: TimeInterval)? {
        let client = makeClient(profile)
        var sendBody = body
        if let alternate = alternate, let fileBody = await alternate(profile, client) { sendBody = fileBody }
        let began = now()   // yüklemeden sonra: süre yalnız modelin cevaplamasıdır
        var store: String?
        if !sourceRefused.contains(profile.identity), let name = sourceStore(profile)?.trimmed, !name.isEmpty { store = name }
        do {
            let object = try await send(client, profile, body: sendBody, store: store, solve: solveRulesEnabled(), deep: deep,
                                        timeout: GeminiAnswerService.auditLimit + GeminiAnswerService.inlineAllowance(bytes: sendBody.count))
            let parsed = GeminiAnswerService.parsePage(try GeminiAnswerService.replyText(from: object))
            if parsed.isEmpty || (parsed.count == 1 && parsed[0].spoken.isEmpty) { throw GeminiError("Gemini cevap satırı vermedi.", .empty) }
            slowUntil[profile.identity] = nil
            let seconds = now().timeIntervalSince(began)
            tlog("[denetçi] \(profile.name) (\(profile.model)) \(Int(seconds)) sn'de \(parsed.count) cevap verdi")
            let replies = parsed.map { item in
                GeminiReply(number: item.number, option: item.option, text: item.text, spoken: item.spoken, model: profile.model, trace: item.trace)
            }
            return (replies: replies, seconds: seconds)
        } catch let error as GeminiError {
            tlog("[denetçi] \(profile.name) (\(profile.model)) \(Int(now().timeIntervalSince(began))) sn sonra cevapsız: "
                 + (error.timedOut ? "süre doldu" : (error.status > 0 ? "HTTP \(error.status)" : "hata")) + " (\(String(error.message.prefix(140))))")
            auditRestUntil[profile.identity] = now().addingTimeInterval(GeminiAnswerService.auditBackoff)
            if error.timedOut || error.status == 429 { slowUntil[profile.identity] = now().addingTimeInterval(GeminiAnswerService.slowPenalty) }
            if error.status == 429 {
                auditOffUntil = now().addingTimeInterval(GeminiAnswerService.slowPenalty)
                if !profile.free, (quotaToldUntil[profile.identity] ?? .distantPast) <= now() {
                    quotaToldUntil[profile.identity] = now().addingTimeInterval(GeminiAnswerService.quotaTellEvery)
                    onQuotaHit(profile, error)
                }
            }
            return nil
        } catch {
            return nil   // bırakıldı (iptal)
        }
    }

    init(profiles: @escaping () -> [GeminiProfileInfo],
         limit: TimeInterval = GeminiAnswerService.perModelLimit,
         captureLimit: TimeInterval = GeminiAnswerService.capturePerModelLimit,
         maxRounds: Int = GeminiAnswerService.maxRounds,
         roundPause: TimeInterval = GeminiAnswerService.roundPause,
         now: @escaping () -> Date = { Date() },
         makeClient: ((GeminiProfileInfo) -> GeminiClient)? = nil) {
        self.profilesProvider = profiles
        self.limit = limit
        self.captureLimit = captureLimit
        self.maxRounds = max(1, maxRounds)
        self.roundPause = roundPause
        self.now = now
        self.makeClient = makeClient ?? { profile in GeminiClient(key: { profile.key }, model: { profile.model }) }
    }

    // MARK: İstek ve cevap (saf yardımcılar)

    static func userText(question: String, english: String = "", expectedNumber: Int, hasAudio: Bool = false) -> String {
        let hint = "İpucu: soru numarası okunmadıysa bu soruyu Soru \(expectedNumber) say. Numara okunduysa sıraya değil okunan numaraya uy."
        var text: String
        if hasAudio {
            text = "\(hint)\n\nBu mesajda soruyu okuyanın ses kaydı var (asıl kaynak). Dikte metni yalnız ipucudur, hatalı olabilir:\n\(question)"
        } else {
            text = "\(hint)\n\nOkunan soru (dikte çıktısı):\n\(question)"
        }
        let second = english.trimmed
        if !second.isEmpty {
            text += "\n\nAynı sesin İngilizce tanıyıcıdan geçmiş hâli (İngilizce cümleleri Türkçe metinden daha doğru yazmış olabilir; Türkçe cümleleri bozuk yazar):\n\(second)"
        }
        return text
    }

    static func requestBody(question: String, english: String = "", expectedNumber: Int, audio: Data? = nil, passage: PassageMedia? = nil) throws -> Data {
        var parts: [[String: Any]] = [["text": userText(question: question, english: english, expectedNumber: expectedNumber, hasAudio: audio != nil)]]
        if let audio = audio {
            parts.append(["inlineData": ["mimeType": "audio/wav", "data": audio.base64EncodedString()]])
        }
        if let media = passage {
            // Ses kaydı + paragraf fotoğrafı + paragraf videosu 14 MB'ı (base64 ile ~18,7 MB) aşmasın: sığmazsa yalnız fotoğraf gider
            let used = (audio?.count ?? 0) + media.visualBytes
            let fits = media.canHaveVideo && used + media.videoBytes <= CapturedQuestion.maxInlineVideoBytes
            parts.append(contentsOf: passageParts(media, withVideo: fits, fps: VideoRecorder.fps))
        }
        let object: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemPrompt]]],
            "contents": [["role": "user", "parts": parts]]
        ]
        return try JSONSerialization.data(withJSONObject: object)
    }

    /// generateContent cevabından model metni (düşünce parçaları atlanır). Engellenmiş ya da boş cevapta GeminiError.
    static func replyText(from object: Any) throws -> String {
        guard let obj = object as? [String: Any] else {
            throw GeminiError("Gemini'den anlaşılmaz yanıt geldi.", .error)
        }
        if let feedback = obj["promptFeedback"] as? [String: Any], let reason = feedback["blockReason"] as? String, !reason.isEmpty {
            throw GeminiError("Gemini isteği güvenlik nedeniyle engelledi (\(reason)).", .blocked)
        }
        guard let candidates = obj["candidates"] as? [[String: Any]], let candidate = candidates.first else {
            throw GeminiError("Gemini boş yanıt döndürdü.", .empty)
        }
        let parts = ((candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
        var text = ""
        for part in parts {
            if let thought = part["thought"] as? Bool, thought { continue }
            if let piece = part["text"] as? String { text += piece }
        }
        let trimmed = text.trimmed
        if trimmed.isEmpty {
            let finish = (candidate["finishReason"] as? String) ?? ""
            throw GeminiError("Gemini boş yanıt döndürdü (\(finish.isEmpty ? "neden yok" : finish)).", .empty)
        }
        return trimmed
    }

    /// Sıradaki modelin işe yarayacağı hatalar: kota, sunucu hatası/yoğunluk, cevap gecikmesi, boş cevap, anahtar ya da model adı sorunu.
    /// Harcama sınırı, içerik engeli, çok büyük istek ve internetin hiç olmaması başka modelle düzelmez.
    static func fallbackWorthy(_ error: GeminiError) -> Bool {
        switch error.kind {
        case .cap, .blocked, .tooBig: return false
        case .network: return error.timedOut
        case .empty: return true
        default: return [500, 502, 503, 504].contains(error.status) || error.kind == .quota || error.kind == .key || error.kind == .model
        }
    }

    /// Profilin modeline göre istek gövdesi: Gemma modelleri düşünmeyi yalnız "thinkingLevel" ile açar (soru çözümünde doğruluk için gerekir),
    /// Gemini modellerine dokunulmaz.
    /// `store` verilirse (kaynaklara göre cevap) isteğe dosya arama aracı ve kaynak talimatı da eklenir.
    /// `solve` (ayrıntılı çözüm): sistem komutuna çözüm kuralları eklenir. `deep`: Gemini 3 ve sonrası modellerden de en yüksek düşünme düzeyi istenir
    /// (Gemini 2.x bu ayarı tanımaz, ona gönderilmez). Hiçbiri gerekmiyorsa gövdeye hiç dokunulmaz.
    /// `explanation` (geniş açıklama isteği): kaynak deposu varsa cevap biçimini değil açıklamayı anlatan kaynak talimatı eklenir.
    static func body(_ body: Data, forModel model: String, store: String? = nil, solve: Bool = false, deep: Bool = false,
                     explanation: Bool = false) -> Data {
        let level = GeminiSupport.thinkingLevel(model: model, setting: deep ? "high" : "auto")
        let name = (store ?? "").trimmed
        guard level != nil || !name.isEmpty || solve,
              var object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return body }
        if solve { object = withSolveRules(object) }
        if let level = level { object = GeminiSupport.applyThinking(object, level: level) }
        if !name.isEmpty {
            object = withSources(object, store: name, instruction: explanation ? explainSourceInstruction : sourceInstruction)
        }
        return (try? JSONSerialization.data(withJSONObject: object)) ?? body
    }

    // MARK: Answering

    /// Sıra: dinlenmiş profiller yuva sırasıyla, ardından sona bırakılanlar (hepsi sondaysa yine hepsi denenir)
    func order(_ usable: [GeminiProfileInfo]) -> [GeminiProfileInfo] {
        let t = now()
        let ready = usable.filter { (restingUntil[$0.identity] ?? .distantPast) <= t }
        let resting = usable.filter { (restingUntil[$0.identity] ?? .distantPast) > t }
        return ready + resting
    }

    private func rest(_ profile: GeminiProfileInfo, after error: GeminiError) {
        let seconds: TimeInterval
        switch error.kind {
        case .quota: seconds = error.message.contains("günlük") ? 3600 : 300
        case .key, .model, .cap: seconds = 900
        default: seconds = 120
        }
        restingUntil[profile.identity] = now().addingTimeInterval(seconds)
    }

    func answer(question: String, english: String, expectedNumber: Int, audio: Data?, passage: PassageMedia?) async throws -> GeminiReply {
        guard !GeminiProfiles.usable(profilesProvider()).isEmpty else { throw GeminiError(Say.noKeyShort, .key) }
        let body = try GeminiAnswerService.requestBody(question: question, english: english, expectedNumber: expectedNumber, audio: audio, passage: passage)
        // Paragraf görüntüsü de gidiyorsa istek, yüklemesi daha uzun süren çekilmiş soru gibi bekler
        return try await run(body: body, limit: passage == nil ? limit : captureLimit)
    }

    /// Kamera ile çekilen soru: kare hızı ayarı bu modelde reddedilirse (400) ayarsız bir kez daha denenir. Anahtar hataları (Google onları da
    /// 400 ile döndürür) ve kare hızıyla ilgisi olmayan istekler yeniden denenmez: aynı büyük yükleme boşuna ikinci kez yapılmasın.
    func answer(capture: CapturedQuestion, expectedNumber: Int) async throws -> GeminiReply {
        guard !GeminiProfiles.usable(profilesProvider()).isEmpty else { throw GeminiError(Say.noKeyShort, .key) }
        let body = try GeminiAnswerService.captureBody(capture, expectedNumber: expectedNumber)
        do {
            return try await run(body: body, limit: captureLimit)
        } catch let error as GeminiError where error.status == 400 && error.kind == .http && capture.sendsFrameRate {
            tlog("[kamera] kare hızı ayarıyla istek reddedildi (\(error.message)); ayarsız yeniden deneniyor")
            return try await run(body: try GeminiAnswerService.captureBody(capture, expectedNumber: expectedNumber, fps: nil), limit: captureLimit)
        }
    }

    /// Sayfa cevabı: satır satır cevaplar; model "SORU YOK" derse tek, boş cümleli bir cevap (sayfada soru yok) döner
    static func parsePage(_ raw: String) -> [AnswerParser.Parsed] {
        let lines = AnswerParser.parseLines(raw)
        if !lines.isEmpty { return lines }
        return AnswerParser.isNoQuestion(raw) ? [AnswerParser.Parsed(number: nil, option: "", text: "", spoken: "")] : []
    }

    /// Toplu sayfa çekimi: sayfadaki bütün soruların cevabı (kare hızı ayarı reddedilirse ayarsız bir kez daha denenir, `answer(capture:)` gibi)
    func answerPage(capture: CapturedQuestion, expectedNumber: Int) async throws -> [GeminiReply] {
        guard !GeminiProfiles.usable(profilesProvider()).isEmpty else { throw GeminiError(Say.noKeyShort, .key) }
        // Yeni tarama gönderiliyor: önceki taramanın hâlâ beklenen denetçisi bırakılır (aynı anda tek taramanın cevabı beklenir; cevaplar karışmaz)
        if let old = audit, old.capture != capture.id { dropAudit("yeni tarama gönderiliyor") }
        // Bu çekimin denetçisi önceki gönderimde cevap verdi ama öndeki model cevap vermeden bekleme bırakılmıştı: cevabı şimdi kullanılır
        if let state = audit, state.capture == capture.id, state.finished, let ready = state.replies {
            audit = nil
            tlog("[denetçi] \(state.profile.name) bu çekimi önceki gönderimde cevaplamıştı: cevabı kullanılıyor")
            noteAnswered(state.profile)
            return ready
        }
        let body = try GeminiAnswerService.captureBody(capture, expectedNumber: expectedNumber, page: true)
        // 75 fotoğraflık PDF (≈16 MB) hücresel veriyle yüklenir ve çok görüntü okunur: model başına bekleme iki katıdır (üç katıydı)
        let usual = capture.pageCount > 20 ? captureLimit * 2 : captureLimit
        // Yüksek düşünme düzeyi (ayar açıksa): sayfadaki sorular en yüksek düşünme düzeyiyle çözülür; model daha geç cevaplar, bekleme buna göre uzar
        let deep = deepThinkingEnabled()
        let limit = deep ? max(usual, deepWait) : usual
        // Büyük PDF (sıkıştırılmamış kareler): önce dosya olarak yüklenir, isteğe adresi girer; yüklenemezse PDF isteğin içinde gider
        var alternate: ((GeminiProfileInfo, GeminiClient) async -> Data?)?
        if largeFiles(), let pdf = capture.pdf, pdf.count > GeminiAnswerService.fileUploadThreshold {
            // Aynı çekimde yüklenen dosya yeniden kullanılır; önceki gönderimde yüklenemeyen anahtar yeniden denenir
            if uploads?.capture != capture.id { uploads = (capture: capture.id, cache: GeminiUploadCache()) }
            let cache = uploads?.cache ?? GeminiUploadCache()
            cache.failed.removeAll()
            alternate = { [weak self] profile, client in
                guard let self = self else { return nil }
                return await self.fileBody(capture: capture, pdf: pdf, expectedNumber: expectedNumber, profile: profile, client: client, cache: cache)
            }
        }
        // Dosya yolunun sırası (bkz. `fileOrder`): en son cevap veren model başta, sonra kullanıcının sırası (en güçlüsü önce); "dinlenme" sırayı
        // değiştirmez. Önceki kural (2026-11-18: hep kullanıcının sırası; iki güçlü model hiç denenmeden cevap en zayıf modelden gelmiş ve dil bilgisi
        // sorularında yanılmıştı) güçlü modeller cevap vermeyince her taramada dakikalarca bekletti (2026-12-03 / 04). Yeni düzende güçlü modeller
        // arka planda denetçi olarak yine sorulur (bkz. `startAudit`): cevap verirlerse cevabı düzeltirler, makul sürede verirlerse öne geçerler
        let fileMode = alternate != nil
        do {
            guard fileMode else {
                return try await runChain(body: body, limit: limit, deep: deep, usualLimit: usual, parse: GeminiAnswerService.parsePage)
            }
            return try await answerPageViaFile(capture: capture, body: body, alternate: alternate, deep: deep,
                                               limit: max(limit, GeminiAnswerService.fileModeLimit),
                                               usual: max(usual, GeminiAnswerService.fileModeLimit))
        } catch let error as GeminiError where error.status == 400 && error.kind == .http && capture.sendsFrameRate {
            tlog("[kamera] kare hızı ayarıyla sayfa isteği reddedildi (\(error.message)); ayarsız yeniden deneniyor")
            return try await runChain(body: try GeminiAnswerService.captureBody(capture, expectedNumber: expectedNumber, fps: nil, page: true),
                                      limit: limit, deep: deep, usualLimit: usual, parse: GeminiAnswerService.parsePage)
        }
    }

    /// Dosya yolu: öndeki modellerin zinciri ve (açıksa) arka plandaki denetçi birlikte çalışır. Zincir cevap verirse o döner ve denetçi arkada sürer
    /// (cevabı `onPageAudit` ile bildirilir). Denetçi zincirden ÖNCE cevap verirse zincir bırakılır ve denetçinin cevabı döner. Zincirin hiçbir modeli
    /// cevap vermezse denetçi süresi dolana kadar beklenir. Çağıran beklemeyi bırakırsa (iptal) zincir durur; denetçi sürer ve aynı çekim yeniden
    /// gönderildiğinde cevabı kullanılır.
    private func answerPageViaFile(capture: CapturedQuestion, body: Data, alternate: ((GeminiProfileInfo, GeminiClient) async -> Data?)?, deep: Bool,
                                   limit: TimeInterval, usual: TimeInterval) async throws -> [GeminiReply] {
        let state = startAudit(capture: capture, body: body, alternate: alternate, deep: deep)
        let excluded = state?.profile.identity
        let chain = Task { [weak self] () throws -> [GeminiReply] in
            guard let self = self else { throw CancellationError() }
            return try await self.runChain(body: body, limit: limit, alternate: alternate, slotOrder: true, deep: deep, usualLimit: usual,
                                           excluding: excluded, parse: GeminiAnswerService.parsePage)
        }
        state?.chain = chain
        do {
            let replies = try await withTaskCancellationHandler(operation: { try await chain.value }, onCancel: { chain.cancel() })
            if let state = state, audit === state {
                if state.finished, let better = state.replies {
                    // İkisi de cevap verdi (denetçi az önce bitti): üst modelin cevabı esas alınır
                    audit = nil
                    noteAnswered(state.profile)
                    return better
                }
                state.frontAnswered = true
                if state.finished { audit = nil }   // denetçi cevapsız bitmişti
            }
            return replies
        } catch {
            guard let state = state, audit === state, !Task.isCancelled else { throw error }
            if !state.finished {
                tlog("[denetçi] öndeki modeller cevap vermedi; \(state.profile.name) bekleniyor")
                await state.task?.value
            }
            guard audit === state, let better = state.replies else {
                if audit === state { audit = nil }
                throw error
            }
            audit = nil
            noteAnswered(state.profile)
            return better
        }
    }

    /// Dosya yolunda cevap veren profil kaydedilir: sıradaki taramada ilk o denenir (bkz. `fileOrder`)
    private func noteAnswered(_ profile: GeminiProfileInfo) {
        let tag = GeminiAnswerService.orderTag(profile)
        if lastAnswered != tag {
            lastAnswered = tag
            saveLastAnswered(tag)
        }
    }

    /// PDF'i bu profilin anahtarıyla Gemini'ye yükler (aynı anahtarla bir kez) ve adresli istek gövdesini verir; yüklenemezse nil (PDF isteğin içinde gider)
    private func fileBody(capture: CapturedQuestion, pdf: Data, expectedNumber: Int, profile: GeminiProfileInfo, client: GeminiClient,
                          cache: GeminiUploadCache) async -> Data? {
        let key = profile.key.trimmed
        if key.isEmpty || cache.failed.contains(key) || Task.isCancelled { return nil }
        var uri = cache.uris[key]
        if uri == nil {
            // Yükleme kendi görevinde yapılır: aynı anahtarı kullanan öteki istek (denetçi / öndeki model) aynı yüklemeyi bekler, çağıran beklemeyi
            // bıraksa da yükleme sürer ve sonraki gönderimde hazır olur
            let slot = "\(capture.id.uuidString)|\(key)"
            let running: Task<String?, Never>
            if let existing = uploading[slot] {
                running = existing
            } else {
                running = Task { [weak self] () -> String? in
                    guard let self = self else { return nil }
                    return await self.upload(pdf, key: key, client: client)
                }
                uploading[slot] = running
            }
            uri = await running.value
            uploading[slot] = nil
            if let ready = uri {
                cache.uris[key] = ready
            } else {
                cache.failed.insert(key)
                return nil
            }
        }
        guard let ready = uri else { return nil }
        return try? GeminiAnswerService.captureBody(capture, expectedNumber: expectedNumber, page: true, pdfURI: ready)
    }

    /// PDF'i yükler ve adresini verir; yüklenemezse nil (günlüğe yazılır)
    private func upload(_ pdf: Data, key: String, client: GeminiClient) async -> String? {
        if let uploader = uploader { return await uploader(pdf, key) }
        let limit = GeminiAnswerService.uploadLimit(bytes: pdf.count)
        tlog("[gemini] büyük PDF (\(String(format: "%.1f", Double(pdf.count) / 1_000_000)) MB) dosya olarak yükleniyor (en çok \(Int(limit)) sn)")
        let began = now()
        do {
            let file = try await client.uploadFile(pdf, mimeType: "application/pdf", displayName: "sayfalar.pdf", key: key, timeout: limit)
            guard await client.waitUntilActive(file, key: key) else {
                throw GeminiError("Yüklenen dosya hazır olmadı (\(file.state)).", .error)
            }
            tlog("[gemini] dosya yüklendi (\(Int(now().timeIntervalSince(began))) sn): \(file.name)")
            return file.uri
        } catch {
            tlog("[gemini] dosya yüklenemedi (\((error as? GeminiError)?.message ?? error.localizedDescription)); PDF isteğin içinde gönderilecek")
            return nil
        }
    }

    /// Tek gönderim. Yüksek düşünme düzeyi bu modelde reddedilirse (400) aynı istek ayarsız bir kez daha gönderilir ve profil bu çalıştırmada
    /// ayarsız sorulur (çözüm kuralları yine gider): ayarı tanımayan model yüzünden cevap sıradaki, daha zayıf modele kalmasın
    private func send(_ client: GeminiClient, _ profile: GeminiProfileInfo, body: Data, store: String?, solve: Bool, deep: Bool,
                      timeout: TimeInterval, explanation: Bool = false) async throws -> Any {
        let high = deep && !thinkingRefused.contains(profile.identity)
        do {
            return try await client.generate(model: profile.model, key: profile.key,
                                             body: GeminiAnswerService.body(body, forModel: profile.model, store: store, solve: solve, deep: high,
                                                                            explanation: explanation),
                                             serverRetries: 0, timeout: timeout)
        } catch let error as GeminiError where high && GeminiAnswerService.thinkingRejection(error) {
            tlog("[gemini] düşünme düzeyi ayarı reddedildi (\(error.message)); \(profile.name) ayarsız yeniden deneniyor")
            thinkingRefused.insert(profile.identity)
            return try await client.generate(model: profile.model, key: profile.key,
                                             body: GeminiAnswerService.body(body, forModel: profile.model, store: store, solve: solve,
                                                                            explanation: explanation),
                                             serverRetries: 0, timeout: timeout)
        }
    }

    private func run(body: Data, limit: TimeInterval) async throws -> GeminiReply {
        let replies = try await runChain(body: body, limit: limit, parse: { raw in
            let parsed = AnswerParser.parse(raw)
            return parsed.spoken.isEmpty ? [] : [parsed]
        })
        return replies[0]
    }

    /// Profil zinciri: istek sırayla her profile gönderilir (kota, sunucu hatası, gecikme, anahtar ya da model sorununda sıradakine geçilir). Hiçbiri cevap
    /// vermezse ve hatalar geçici ise (gecikme, yoğunluk, dakikalık kota) sıra BAŞTAN aynı sırayla yeniden denenir, en çok `maxRounds` tur.
    /// `parse`: model metninden cevap satırları (tek soruda bir, sayfada birkaç); boş dönerse cevap satırı verilmemiş sayılır.
    /// `alternate`: profil için başka bir gövde (PDF dosya olarak yüklendiyse adresli gövde); nil dönerse `body` gider. Adresli gövde reddedilirse
    /// (400 / 403 / 404) aynı profilde bir kez `body` ile yeniden denenir.
    /// `slotOrder`: profiller dinlenmeye bakılmadan yuva sırasıyla denenir (bkz. `answerPage`).
    /// `deep`: en yüksek düşünme düzeyi de istenir (yalnız sayfa isteği; sesli soruda bekleme kısa tutulur). Yüksek düşünme düzeyiyle bir model
    /// süresinde cevap veremezse (kullanıcı bildirimi 2026-11-26: "zaman aşımına uğruyor, diğer modele geçiyor, o da zaman aşımına uğruyor; bütün
    /// modelleri dolaştığı hâlde cevap gelmiyor") bu gönderimin kalan denemeleri modelin kendi düşünme düzeyiyle ve olağan süreyle (`usualLimit`)
    /// yapılır: uzun bekleme zincirleme yinelenmez.
    private func runChain(body: Data, limit: TimeInterval, alternate: ((GeminiProfileInfo, GeminiClient) async -> Data?)? = nil,
                          slotOrder: Bool = false, deep: Bool = false, usualLimit: TimeInterval? = nil, excluding: String? = nil,
                          rules: Bool = true, explanation: Bool = false,
                          parse: (String) -> [AnswerParser.Parsed]) async throws -> [GeminiReply] {
        let usable = GeminiProfiles.usable(profilesProvider())
        guard !usable.isEmpty else { throw GeminiError(Say.noKeyShort, .key) }
        // Geniş açıklama isteğine çözüm kuralları eklenmez: kurallar tek satırlık cevap biçimine göre yazılmıştır (`rules` false)
        let solve = rules && solveRulesEnabled()
        if solve { tlog("[gemini] çözüm kuralları eklendi") }
        if deep { tlog("[gemini] yüksek düşünme düzeyi isteniyor; model başına bekleme \(Int(limit)) sn") }
        // `excluding`: arka planda denetçi olarak çalışan profil zincirde ayrıca denenmez (aynı modele iki istek gitmesin)
        var active = (slotOrder ? fileOrder(usable) : order(usable)).filter { $0.identity != excluding }
        if active.isEmpty { active = slotOrder ? fileOrder(usable) : order(usable) }
        if slotOrder {
            let moved = active.map { $0.identity } != usable.filter { $0.identity != excluding }.map { $0.identity }
            tlog("[gemini] dosya yolu: modeller şu sırayla denenecek (\(active.map { $0.name }.joined(separator: " → ")))"
                 + (moved ? "; en son cevap veren model başa, yakın zamanda cevap vermeyen ya da kotası dolan modeller sona alındı" : ""))
        }
        var lastError = GeminiError("Gemini cevap vermedi.", .error)
        var trail: [String] = []
        var failedNames: [String] = []
        /// Cevap vermeyen profillerden en az biri ücretsiz anahtardı: "ücretli modelden cevaplandı" yalnız ücretsizden ücretliye düşülünce söylenir
        /// (varsayılan düzende ilk üç profil zaten ücretlidir; aralarındaki geçiş haber değildir)
        var failedFree = false
        /// Gemini'nin HTTP cevabıyla dönen son hata (kota, yoğunluk…): böyle bir cevap geldiyse telefonun interneti çalışıyordur
        var served: GeminiError?
        var round = 0
        /// Yüksek düşünme düzeyi hâlâ isteniyor mu: bir model bu düzeyle süresinde cevap veremeyince kapanır
        var deepNow = deep
        roundLoop: while round < maxRounds && !active.isEmpty {
            try Task.checkCancellation()
            let factors = GeminiAnswerService.roundFactors
            let factor = factors[min(round, factors.count - 1)]
            var again: [GeminiProfileInfo] = []
            for profile in active {
                let wait = (deepNow ? limit : (usualLimit ?? limit)) * factor
                let began = now()
                do {
                    let client = makeClient(profile)
                    // Sunucu hatasında yeniden deneme ve uzun bekleme yok: hemen sıradakine geçilir; yeniden deneme turlarla yapılır
                    var sendBody = body
                    var viaFile = false
                    if let alternate = alternate, let fileBody = await alternate(profile, client) {
                        sendBody = fileBody
                        viaFile = true
                    }
                    // Kaynaklara göre cevap: bu profilin anahtarında hazır depo varsa (ve bu çalıştırmada geri çevrilmediyse) isteğe dosya arama girer
                    var store: String?
                    if !sourceRefused.contains(profile.identity), let name = sourceStore(profile)?.trimmed, !name.isEmpty { store = name }
                    let object: Any
                    do {
                        object = try await send(client, profile, body: sendBody, store: store, solve: solve, deep: deepNow,
                                                timeout: wait + GeminiAnswerService.inlineAllowance(bytes: sendBody.count), explanation: explanation)
                    } catch let error as GeminiError where store != nil && GeminiAnswerService.sourceRejection(error) {
                        // Önce kaynak deposu bırakılır (istek aynı kalır); yine reddedilirse ve PDF dosya olarak gitmişse PDF isteğin içinde gönderilir.
                        // Aynı istek kaynaksız kabul edilirse reddin nedeni depodur: profil bu çalıştırmada kaynaksız sorulur ve kullanıcı uyarılır.
                        // Kaynaksız da reddedilirse neden depo değildir (model adı, anahtar…): hiçbir şey işaretlenmez, hata olağan yoldan işlenir.
                        tlog("[kaynak] kaynak depolu istek reddedildi (HTTP \(error.status): \(error.message)); \(profile.name) kaynaksız yeniden deneniyor")
                        store = nil
                        var storeWasTheCause = true
                        do {
                            object = try await send(client, profile, body: sendBody, store: nil, solve: solve, deep: deepNow,
                                                    timeout: wait + GeminiAnswerService.inlineAllowance(bytes: sendBody.count), explanation: explanation)
                        } catch let second as GeminiError where viaFile && [400, 403, 404].contains(second.status) {
                            storeWasTheCause = false
                            tlog("[gemini] yüklenen dosyayla istek reddedildi (HTTP \(second.status): \(second.message)); PDF isteğin içinde yeniden gönderiliyor")
                            object = try await send(client, profile, body: body, store: nil, solve: solve, deep: deepNow,
                                                    timeout: wait + GeminiAnswerService.inlineAllowance(bytes: body.count), explanation: explanation)
                        }
                        if storeWasTheCause {
                            sourceRefused.insert(profile.identity)
                            onSourceRejected(profile, error)
                        }
                    } catch let error as GeminiError where viaFile && [400, 403, 404].contains(error.status) {
                        tlog("[gemini] yüklenen dosyayla istek reddedildi (HTTP \(error.status): \(error.message)); PDF isteğin içinde yeniden gönderiliyor")
                        object = try await send(client, profile, body: body, store: nil, solve: solve, deep: deepNow,
                                                timeout: wait + GeminiAnswerService.inlineAllowance(bytes: body.count), explanation: explanation)
                    }
                    let parsedList = parse(try GeminiAnswerService.replyText(from: object))
                    if parsedList.isEmpty { throw GeminiError("Gemini cevap satırı vermedi.", .empty) }
                    if store != nil { tlog("[kaynak] \(GeminiSupport.sourceUseText(GeminiSupport.sourceUse(from: object)))") }
                    restingUntil[profile.identity] = nil
                    slowUntil[profile.identity] = nil
                    if slotOrder { noteAnswered(profile) }
                    // Günlükte yalnız model adı görünürse aynı modeli kullanan iki profil (ücretsiz / ücretli anahtar) ayırt edilemiyor: profil de yazılır
                    tlog("[gemini] cevap \(profile.slot). sıradaki profilden geldi: \(profile.name) (\(profile.model), \(profile.free ? "ücretsiz" : "ücretli") anahtar), \(Int(now().timeIntervalSince(began))) sn sürdü")
                    let note = trail.isEmpty ? "" : "Cevap \(profile.name) modelinden geldi: " + trail.joined(separator: " ")
                    let spokenNote = (!profile.free && failedFree) ? Say.paidModelUsed : ""
                    return parsedList.map { parsed in
                        GeminiReply(number: parsed.number, option: parsed.option, text: parsed.text,
                                    spoken: parsed.spoken, model: profile.model, note: note, spokenNote: spokenNote, trace: parsed.trace)
                    }
                } catch let error as GeminiError {
                    let turn = round == 0 ? "" : "[\(round + 1). tur] "
                    trail.append("\(turn)\(profile.name) (\(profile.model)): \(error.message)")
                    failedNames.append(profile.name)
                    if profile.free { failedFree = true }
                    lastError = error
                    // Her denemenin ne kadar sürdüğü ve nasıl bittiği günlüğe yazılır (hangi modelin neden cevap vermediği tek günlükten anlaşılsın)
                    tlog("[gemini] \(profile.name) (\(profile.model)) \(Int(now().timeIntervalSince(began))) sn sonra cevapsız: "
                         + (error.timedOut ? "süre doldu" : (error.status > 0 ? "HTTP \(error.status)" : "hata")) + " (\(String(error.message.prefix(140))))")
                    if error.timedOut || error.status == 429 { slowUntil[profile.identity] = now().addingTimeInterval(GeminiAnswerService.slowPenalty) }
                    if error.status == 429 { auditOffUntil = now().addingTimeInterval(GeminiAnswerService.slowPenalty) }
                    if error.status == 429, !profile.free, (quotaToldUntil[profile.identity] ?? .distantPast) <= now() {
                        quotaToldUntil[profile.identity] = now().addingTimeInterval(GeminiAnswerService.quotaTellEvery)
                        onQuotaHit(profile, error)
                    }
                    if deepNow, error.timedOut {
                        deepNow = false
                        tlog("[gemini] yüksek düşünme düzeyiyle \(profile.name) süresinde cevap vermedi: kalan denemeler modelin kendi düşünme düzeyiyle ve olağan süreyle yapılacak")
                    }
                    if error.status > 0 { served = error }
                    guard GeminiAnswerService.fallbackWorthy(error) else { break roundLoop }
                    rest(profile, after: error)
                    if GeminiAnswerService.retryable(error) { again.append(profile) }
                }
            }
            active = again
            round += 1
            if active.isEmpty || round >= maxRounds { break }
            tlog("[gemini] hiçbir model cevap vermedi; \(round + 1). tur başlıyor (\(active.map { $0.name }.joined(separator: ", ")))")
            if roundPause > 0 { try await Task.sleep(nanoseconds: UInt64(roundPause * 1_000_000_000)) }
        }
        // Son hata bağlantı hatası (zaman aşımı) olsa da aynı gönderimde Gemini kota ya da yoğunluk cevabı verdiyse internet çalışıyordur: hata
        // "bağlantı koptu" sayılmaz (günlük 19.11.2026: kota + 503 + tek zaman aşımı "internet yok" diye onarımı başlattı, Kestirmeler çalışan
        // bağlantıyı bozdu). Türü Gemini'nin verdiği son cevap belirler.
        let decisive = GeminiAnswerService.decisive(last: lastError, served: served)
        var merged = GeminiError(trail.joined(separator: " "), decisive.kind, status: decisive.status)
        merged.timedOut = decisive.kind == lastError.kind && lastError.timedOut
        throw merged
    }
}

// MARK: - Geniş açıklama (kullanıcı isteği 2027-01-01)

/// Çoktan seçmeli cevap değil, sorunun ve konusunun en geniş, en kapsamlı açıklaması: kulaklıktan okunur ve kayıt klasörüne yazılır
/// (bkz. `ExplanationRunner`). Soru kamerayla çekilir ya da (Ayarlar'da açıksa) Lightning girişine takılı kablosuz mikrofondan sesle okunur.
@MainActor
protocol Explaining: AnyObject {
    /// Kamerayla çekilmiş soru. Dönen cevabın `text` alanı açıklamanın tamamıdır.
    func explain(capture: CapturedQuestion) async throws -> GeminiReply
    /// Sesle okunmuş soru: ses kaydı (WAV; asıl kaynak) ve telefonun konuşma tanımasının metni (ipucu). İkisinden biri boş olabilir.
    func explain(audio: Data?, dictation: String) async throws -> GeminiReply
}

extension GeminiAnswerService: Explaining {
    /// Her modelde açıklama için beklenecek süre (sn): uzun metin yazılır (görüntü ya da ses yüklemesi de buna girer)
    static let explainPerModelLimit: TimeInterval = 240

    /// Açıklamanın nasıl yazılacağı (kamera ve ses isteğinde ortak bölüm)
    static let explainRules = """
    GÖREVİN: Bu soruyu ve konusunu EN GENİŞ VE EN KAPSAMLI biçimde açıklamak; öğrencinin konuyu gerçekten öğrenmesini, benzer soruları \
    kendi başına çözebilmesini sağlamak. Uzunluk sınırı YOKTUR: konunun gerektirdiği kadar uzun, ayrıntılı ve derin yaz; kısaltma, özetle geçiştirme. \
    Soru çoktan seçmeli olmak zorunda değildir: açık uçlu bir soru, bir konu başlığı, bir kavram, bir metin ya da bir problem olabilir.

    Açıklamada (soruya uyanların hepsi) şunlar bulunsun: önce soruyu kendi sözlerinle kısaca yeniden söyle ve neyin sorulduğunu belirt; \
    konunun temel kavramları ve tanımları; konunun arka planı, tarihi ya da bağlamı; soruyu adım adım, gerekçeleriyle çöz ya da cevapla; \
    açıklayıcı örnekler ve benzer durumlar; sık yapılan yanlışlar ve birbirine karıştırılan noktalar; konunun başka konularla bağlantıları; \
    en sonda akılda kalması için kısa bir özet. Soru çoktan seçmeliyse doğru şıkkı harfi ve metniyle söyle, neden doğru olduğunu açıkla ve \
    öbür şıkların her birinin neden yanlış olduğunu tek tek anlat. Sayısal bir soruysa işlemleri adım adım, her adımın nedeniyle göster ve sonucun sağlamasını yap.

    Metin kulaklıktan SESLİ OKUNACAK: düz ve akıcı Türkçe konuşma diliyle yaz. Markdown, yıldız, diyez, madde işareti, numaralı liste, tablo, \
    emoji ve ekrana özgü biçim kullanma; başlık yerine geçiş cümlesi kur ("Önce temel kavramlarla başlayalım."). Formülleri, sembolleri ve \
    kesirleri okunuşlarıyla yaz ("x kare artı iki x", "üçte bir"); kısaltmaları ilk geçtiği yerde açık yaz. Her paragraf bir düşünceyi anlatsın, \
    paragrafların arasına boş satır koy. Soru İngilizce ise açıklamayı Türkçe yap; İngilizce sözcük ve cümleleri olduğu gibi ver ve Türkçe \
    anlamlarını söyle. Giriş ve kapanış nezaket cümlesi yazma; doğrudan açıklamaya başla.
    """

    /// Kamerayla çekilmiş soru için sistem komutu
    static let explainSystemPrompt = """
    Sen deneyimli, sabırlı ve konusuna hâkim bir öğretmensin. Mesajda kullanıcının kamerayla çektiği bir sorunun görüntüsü var: tek bir \
    FOTOĞRAF ya da kamera soru üzerinde dururken saniyede bir çekilmiş ardışık fotoğrafların PDF'i (her sayfa bir fotoğraftır) ve (varsa) aynı \
    sürenin kısa VİDEOSU. Bütün sayfaları ve videoyu birlikte değerlendir: bir yer bir fotoğrafta yarım, bulanık ya da parlamalıysa öbüründen \
    tamamla. Üzerinde çalışılan soru görüntünün ortasındaki sorudur; kenarlarda yarım görünen başka sorular, sayfa numarası, üst ve alt bilgi \
    başka şeylere aittir: onları yok say. Soruya ait ortak bir paragraf ya da metin görünüyorsa onu da oku ve açıklamada kullan.

    \(GeminiAnswerService.explainRules)

    Görüntüde hiçbir soru ya da konu okunamıyorsa (boş, bulanık ya da kapak sayfası) başka hiçbir şey yazmadan yalnız şunu yaz: \(ExplanationText.unreadable)
    """

    /// Sesle okunmuş soru için sistem komutu
    static let explainVoicePrompt = """
    Sen deneyimli, sabırlı ve konusuna hâkim bir öğretmensin. Mesajda kullanıcının bir soruyu sesli okuduğu SES KAYDI ve aynı sesin telefondaki \
    Türkçe konuşma tanımadan (dikte) geçmiş metni var. Asıl kaynak ses kaydıdır: önce onu dinle; dikte metni yalnız ipucudur ve hatalarla dolu \
    olabilir (İngilizce sözcükler Türkçe okunuşa benzeyen anlamsız sözcüklere dönüşmüş olabilir). Metni harfi harfine değil, kullanıcıya empati \
    kurarak oku: hangi derste, ne sormaya çalıştığını ses benzerliğinden, bağlamdan ve konunun terimlerinden çıkar. Kaydın sonundaki "Tamam", \
    "Bu kadar", "Bitti", "Açıkla", "Cevap ver", "Gönder" gibi sözler kaydı bitiren komuttur, soruya katma. Şıklar okunduysa A, B, C, D, E harfleriyle ya da Adana, Bursa, \
    Ceyhan, Denizli, Erzurum sözcükleriyle okunmuş olabilir.

    \(GeminiAnswerService.explainRules)

    Kayıtta ve metinde anlaşılır hiçbir soru ya da konu yoksa (sessizlik, gürültü) başka hiçbir şey yazmadan yalnız şunu yaz: \(ExplanationText.unreadable)
    """

    /// Kaynak deposu açıkken açıklama isteğinin sistem komutuna eklenen talimat (sınav cevabındaki "açıklama yazma" kuralı burada geçerli değildir)
    static let explainSourceInstruction = """
    KAYNAKLAR: Bu istekte dosya arama aracı açıktır; kullanıcının yüklediği ders kaynakları (kitaplar, notlar) bu araçla aranır. Açıklamadan önce \
    sorunun konusunu ve anahtar terimlerini kaynaklarda ara; açıklamayı önce kaynaklardaki bilgiye dayandır, kaynakta olmayanı kendi bilginle \
    tamamla. Kaynaktaki bilgi ile kendi bilgin çelişirse KAYNAĞA uy. Metin sesli okunacağı için kaynak adı, sayfa numarası ya da dosya adı yazma.
    """

    /// Kamerayla çekilen sorunun açıklama isteği. Görüntü (PDF ya da fotoğraf) ve sığarsa video satır içi gider; metin istemi görüntülerden sonra gelir.
    static func explainCaptureBody(_ shot: CapturedQuestion, fps: Double? = VideoRecorder.fps) throws -> Data {
        var video: Data?
        if shot.canSendVideo, let url = shot.video { video = try? Data(contentsOf: url) }
        var parts: [[String: Any]] = [visualPart(photo: shot.photo, pdf: shot.pdf)]
        if let video = video {
            var part: [String: Any] = ["inlineData": ["mimeType": "video/mp4", "data": video.base64EncodedString()]]
            if let fps = fps { part["videoMetadata"] = ["fps": fps] }
            parts.append(part)
        }
        let pages = shot.pdf == nil ? 0 : max(shot.pageCount, 1)
        let what = pages > 0
            ? "sorunun \(pages) sayfalık PDF'i (saniyede bir çekilmiş ardışık fotoğraflar)" + (video == nil ? "" : " ve aynı sürenin kısa videosu")
            : "soru sayfasının fotoğrafı" + (video == nil ? "" : " ve aynı sayfanın kısa videosu")
        parts.append(["text": "Bu mesajda \(what) var. Görüntünün ortasındaki soruyu ve konusunu en geniş ve kapsamlı biçimde açıkla."])
        var object: [String: Any] = [
            "systemInstruction": ["parts": [["text": explainSystemPrompt]]],
            "contents": [["role": "user", "parts": parts]]
        ]
        if shot.highResolution { object["generationConfig"] = ["mediaResolution": "MEDIA_RESOLUTION_HIGH"] }
        return try JSONSerialization.data(withJSONObject: object)
    }

    /// Sesle okunan sorunun açıklama isteği: dikte metni (ipucu) ve ses kaydı (asıl kaynak)
    static func explainVoiceBody(audio: Data?, dictation: String) throws -> Data {
        let heard = dictation.trimmed
        var text = audio == nil
            ? "Bu mesajda sesle okunan sorunun yalnız dikte metni var (ses kaydı alınamadı):\n"
            : "Bu mesajda soruyu okuyanın ses kaydı var (asıl kaynak). Dikte metni yalnız ipucudur, hatalı olabilir:\n"
        text += heard.isEmpty ? "(dikte metni yok; yalnız ses kaydını dinle)" : heard
        text += "\n\nBu soruyu ve konusunu en geniş ve kapsamlı biçimde açıkla."
        var parts: [[String: Any]] = [["text": text]]
        if let audio = audio {
            parts.append(["inlineData": ["mimeType": "audio/wav", "data": audio.base64EncodedString()]])
        }
        let object: [String: Any] = [
            "systemInstruction": ["parts": [["text": explainVoicePrompt]]],
            "contents": [["role": "user", "parts": parts]]
        ]
        return try JSONSerialization.data(withJSONObject: object)
    }

    func explain(capture: CapturedQuestion) async throws -> GeminiReply {
        guard !GeminiProfiles.usable(profilesProvider()).isEmpty else { throw GeminiError(Say.noKeyShort, .key) }
        let body = try GeminiAnswerService.explainCaptureBody(capture)
        do {
            return try await runExplanation(body)
        } catch let error as GeminiError where error.status == 400 && error.kind == .http && capture.sendsFrameRate {
            tlog("[açıklama] kare hızı ayarıyla istek reddedildi (\(error.message)); ayarsız yeniden deneniyor")
            return try await runExplanation(try GeminiAnswerService.explainCaptureBody(capture, fps: nil))
        }
    }

    func explain(audio: Data?, dictation: String) async throws -> GeminiReply {
        guard !GeminiProfiles.usable(profilesProvider()).isEmpty else { throw GeminiError(Say.noKeyShort, .key) }
        return try await runExplanation(try GeminiAnswerService.explainVoiceBody(audio: audio, dictation: dictation))
    }

    /// Profil zinciri sınav cevabındakiyle aynıdır; farklar: cevap tek satıra çözülmez (metnin tamamı açıklamadır), çözüm kuralları eklenmez,
    /// model başına bekleme uzundur
    private func runExplanation(_ body: Data) async throws -> GeminiReply {
        let replies = try await runChain(body: body, limit: GeminiAnswerService.explainPerModelLimit, rules: false, explanation: true,
                                         parse: { raw in
            let text = ExplanationText.clean(raw)
            return text.isEmpty ? [] : [AnswerParser.Parsed(number: nil, option: "", text: text, spoken: text)]
        })
        return replies[0]
    }
}
