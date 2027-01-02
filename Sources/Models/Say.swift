import Foundation

/// Kulaklıktan söylenen ve ekranda yazan Türkçe metinlerin tek yeri
enum Say {
    /// Modül 1: donanım kontrolü sorunsuz bitince
    static let ready = "Ben hazırım, sistem kontrol edildi ve problem yok, şimdi ilk soruyu okumanı bekliyorum."
    /// Modül 4: kestirme çalışıp bağlantı düzelince
    static let recovered = "Bağlantı sorunu giderildi ve sistem yeniden hazır. Lütfen en son kaldığın soruyu tekrar oku."
    /// Kısa kesintide (birkaç saniye) uzun anons yerine
    static let recoveredShort = "Hazır. Son soruyu tekrar oku."

    // MARK: Soru gönderme, numara, ortak paragraf, kesinti sonrası devam

    /// "Cevapla" denince, soru Gemini'ye gittiği anda
    static let questionSent = "Soru başarıyla alınıp Gemini'ye gönderildi, cevap bekleniyor."
    /// Cevap uzun süre gelmezse arada
    static let stillWaiting = "Cevap bekleniyor."
    // Boşluk bilgisi: sessiz işler sürerken kullanıcı bağlantının koptuğunu sanmasın
    static let gapChecking = "Sistem kontrol ediliyor, lütfen bekleyin."
    static let gapRepairing = "Bağlantı onarılıyor, lütfen bekleyin."
    static let gapCameraSwitch = "Kameraya geçiliyor, lütfen bekleyin."
    static let gapInternetSwitch = "İnternete dönülüyor, lütfen bekleyin."
    static let gapCameraRepair = "Kamera bağlantısı onarılıyor, lütfen bekleyin."
    static let gapCameraConnect = "Kameraya bağlanılıyor, lütfen bekleyin."
    static let listeningNow = "Dinliyorum."
    static let geminiSlow = "Gemini üç dakikada cevap vermedi. Soruyu tekrar okuyun."
    /// Çekilen soru için: kamera sorusu ya da telefonda bekleyen çekimin yeniden gönderimi hemen ardından gelir
    static let geminiSlowCamera = "Gemini üç dakikada cevap vermedi."
    static let cameraSlowKept = "Gemini çekilen soruya yine cevap vermedi. Soru telefonda duruyor; internet düzelince sırayla gönderilecek."
    /// Soru Gemini'ye gittikten sonra kesinti olup düzelince (yarım kalmış olabilir)
    static let recoveredAfterSend = "Bağlantı yeniden onarıldı. Sorunuz yarım kaldıysa son soruyu tekrar okuyunuz."

    /// Yalnız "Cevapla" denmiş, soru metni yok (tanıyıcı soruyu duymamış ya da soru okunmamış)
    static let noQuestionHeard = "Soruyu duymadım. Lütfen soruyu okuyup Cevapla deyin."
    static let confirmEndAgain = "Cevap alamadım, ikinci defa soruyorum. Testi bitirmek için evet, devam etmek için hayır deyin."
    /// Sesli "testi bitir" komutu: önce onay istenir; "evet" denirse kısa bilgi verilir ve test biter
    static let confirmEnd = "Testi bitirmek istiyor musunuz? Bitirmek için evet, devam etmek için hayır deyin."
    /// Soru numarası ya da paragraf numaraları beklenirken "testi bitir" denince: bekleyen iş bitirmeyle gönderilmeden kalır, bu da söylenir
    static let confirmEndHeldQuestion = "Okuduğunuz soru henüz gönderilmedi; bitirirseniz gönderilmeyecek. Testi bitirmek istiyor musunuz? Bitirmek için evet, devam etmek için hayır deyin."
    static let confirmEndHeldPassage = "Ortak paragraf henüz kaydedilmedi; bitirirseniz kaydedilmeyecek. Testi bitirmek istiyor musunuz? Bitirmek için evet, devam etmek için hayır deyin."
    static let endCancelled = "Tamam, test devam ediyor. Soruyu okuyabilirsiniz."
    /// Kamera sorusu hemen ardından sorulacaksa "soruyu okuyabilirsiniz" denmez (çelişir)
    static let endCancelledCamera = "Tamam, test devam ediyor."
    /// Program açılırken önceki kayıt bulundu: hazır anonsu ve soru bir arada
    static func readyAskContinue(answers: Int, next: Int) -> String {
        return "Ben hazırım, sistem kontrol edildi ve problem yok. Önceki kayıtta \(answers) cevap var, sıradaki soru \(next). Önceki kayıttan devam mı, yeni sınav mı? Devam etmek için: önceki kayıttan devam et. Yeni sınav için: yeni sınavı sıfırdan başlat."
    }
    static let askChoiceAgain = "Cevap alamadım, ikinci defa soruyorum. Önceki kayıttan devam mı, yeni sınav mı? Devam etmek için: önceki kayıttan devam et. Yeni sınav için: yeni sınavı sıfırdan başlat."
    static func continuingPrevious(next: Int, camera: Bool = false) -> String {
        return "Önceki kayıttan devam ediliyor. Sıradaki soru \(next)." + (camera ? "" : " Soruyu okuyabilirsiniz.")
    }
    static let startingNew = "Yeni sınav başladı. İlk soruyu okuyabilirsiniz."
    static let startingNewCamera = "Yeni sınav başladı."
    /// Yeni sınav seçilince önceki sınavdan telefonda kalan çekimler gönderim sırasından çıkarılır (silinmez)
    static func leftoverShotsSetAside(count: Int) -> String {
        return "Önceki sınavdan kalan \(count) çekim yeni sınava karışmasın diye ayrıldı; telefonda duruyor."
    }
    // MARK: Cevapları okuma ("cevapları tekrarla", "testi bitir" onayından sonra)

    /// Okuma başlarken: bitirme isteğiyle geldiyse test henüz bitmemiştir, cevaplar okununca ne yapılacağı sorulacaktır
    static func reviewStart(_ count: Int, ending: Bool) -> String {
        return ending ? "\(count) cevap kaydedildi. Bitirmeden önce cevaplar sırayla okunuyor."
                      : "Cevaplar baştan sona okunuyor. Toplam \(count) cevap."
    }
    /// Okuma bitince: ne kadarının okunduğu
    static func reviewReport(count: Int, failed: Int) -> String {
        guard failed > 0 else { return "\(count) sorunun cevabı okundu. Başka cevap yok." }
        return "\(count) cevaptan \(max(count - failed, 0)) tanesi okundu, \(failed) cevap dosyası çalınamadı. Başka cevap yok."
    }
    static let reviewStopped = "Cevaplar okunamadı."
    /// Tekrarda okunan kısa cümle (kullanıcı kararı 2026-12-05: "tekrar ederken yalnız soru numarası ve şehir adıyla şık okunsun, doğru cevabın metni
    /// okunmasın"). `other` > 0: aynı numaralı başka bölüm kaydı
    static func reviewShort(number: Int, option: String, other: Int = 0) -> String {
        return (other > 0 ? "Başka bölüm \(other), soru \(number), " : "Soru \(number), ") + option + "."
    }
    /// Rapordan hemen sonra: üç seçenek, birbirine benzemeyen üç sözcükle
    static let reviewMenu = "Ne yapmak istersiniz? Teste kaldığınız yerden devam etmek için Devam, cevapları yeniden dinlemek için Tekrar, testi tamamlamak için Bitir deyin."
    static let reviewMenuAgain = "Cevap alamadım, ikinci defa soruyorum. Devam, Tekrar ya da Bitir deyin."
    /// İki hatırlatmaya da cevap gelmedi
    static let reviewNoAnswer = "Yanıt alınamadı."
    /// Okuma ya da menü sırasında kesinti oldu ve düzeldi
    static let reviewResume = "Kesinti bitti. Teste devam etmek için Devam, cevapları yeniden dinlemek için Tekrar, testi tamamlamak için Bitir deyin."
    static let reviewBackToQuestion = "Teste devam ediyoruz. Lütfen sonraki soruyu okuyun."
    static let reviewBackToCamera = "Teste devam ediyoruz."
    static let reviewBackToNumber = "Teste devam ediyoruz. Lütfen okuduğunuz sorunun numarasını söyleyin."
    static let reviewBackToTargets = "Teste devam ediyoruz. Ortak paragraf hangi sorulara ait? Soru numaralarını söyleyip Tamam deyin."
    /// Test sesle tamamlandı
    /// `missing`: 1'den en yüksek cevaplanan numaraya kadar cevabı olmayan sorular; varsa kapanışta söylenir (atlanan soru sınavda fark edilmeden kalmasın)
    static func testCompleted(_ answers: Int, missing: [Int] = []) -> String {
        let base = answers > 0 ? "Test tamamlandı. \(answers) cevap kaydedildi." : "Test tamamlandı."
        guard !missing.isEmpty else { return base }
        let shown = Array(missing.prefix(12))
        return base + " Cevabı olmayan sorular: \(QuestionComposer.listText(shown))" + (missing.count > shown.count ? " ve devamı." : ".")
    }
    /// Denetçi (en iyi model) öndeki modelin bütün cevaplarını doğruladı (kullanıcı kararı 2026-12-04)
    static func auditConfirmed(model: String, count: Int) -> String {
        return "\(model) \(count) cevabın hepsini doğruladı."
    }
    /// Denetçinin farklı verdiği bir cevap: "Soru 4: önceki Bursa, yeni Denizli."
    static func auditChange(number: Int, old: String, new: String) -> String {
        return "Soru \(number): önceki \(old), yeni \(new)."
    }
    /// Denetçi bazı sorularda farklı cevap verdi: farklar söylenir (çoksa yalnız sayısı), ardından düzeltilen cevaplar okunur
    static func auditDiffers(model: String, notes: [String]) -> String {
        let list = notes.count <= 5 ? " " + notes.joined(separator: " ") : ""
        return "\(model) \(notes.count) soruda farklı cevap verdi.\(list) Düzeltilen cevaplar okunuyor."
    }
    /// Aynı numaralı soru yeniden cevaplandı: eski cevap ezildi (numara yanlış okunmuş olabilir; kullanıcı fark etsin)
    static func answerReplaced(_ number: Int) -> String {
        return "\(number) numaralı sorunun önceki cevabı yenisiyle değiştirildi."
    }
    /// Başka bölüm kaydındaki aynı soru yeniden cevaplandı: o kaydın cevabı yenilendi
    static func otherAnswerReplaced(_ number: Int, slot: Int) -> String {
        return "\(number) numaralı sorunun başka bölüm \(slot) cevabı yenisiyle değiştirildi."
    }
    /// Duyulan söz komuta benziyor ama anlaşılamadı: program anladığını sanıp susmaz, açıkça söyler ve tekrar ister
    static let commandNotUnderstood = "Komutu anlayamadım. Lütfen komutu bir kez daha söyleyin."
    static let commandHelp = "Yine anlayamadım. Cevapları tekrarla, son cevabı tekrarla, soruyu iptal et, soruyu atla, son soruyu sil ya da testi bitir diyebilirsiniz."
    /// Soru metni geldi, uzun süre konuşulmadı ve "Cevapla" duyulmadı: kullanıcı söylediyse tanıyıcı kaçırmıştır
    static let noTriggerHeard = "Cevapla komutunu duyamadım. Soru bittiyse lütfen Cevapla deyin."
    /// Paragraf numaraları söylendi ama "Tamam" duyulmadı
    static func passageTargetsConfirm(_ numbers: [Int]) -> String {
        return "\(QuestionComposer.listText(numbers)) numaralı sorular için duydum. Doğruysa Tamam deyin; değilse numaraları yeniden söyleyin."
    }
    /// Cevap duyulduktan sonra, dinlemeye geçmeden: program sıradaki soruyu kendisi ister
    static let nextQuestion = "Lütfen sonraki soruyu okuyun."
    /// Cevapsız ya da anlaşılmayan soru yeniden sorulurken sıra sayısı söylenir: ikinci soruşta "ikinci defa soruyorum" (metinlerin kendisinde),
    /// üçüncü soruşta "üçüncü defa soruyorum". Üçüncüde de cevap gelmezse ilgili kipin güvenli varsayılanı uygulanır.
    static func reask(_ text: String, attempt: Int) -> String {
        return attempt >= 3 ? text.replacingOccurrences(of: "ikinci defa", with: "üçüncü defa") : text
    }
    static let askNumber = "Lütfen okuduğunuz sorunun numarasını söyleyin."
    /// Bölümün soru sayısı biliniyorken numara anlaşılamadı: aralık söylenir (yanlış girilmiş soru sayısı da buradan fark edilir)
    static func askNumberAgainInSection(_ questions: Int) -> String {
        return "Soru numarasını anlayamadım, ikinci defa soruyorum. Bu bölümde 1'den \(questions)'e kadar soru var. Lütfen sorunun numarasını söyleyin. Numarayı bilmiyorsanız sıradaki deyin, sıradaki numara verilir."
    }
    static let askNumberAgain = "Soru numarasını duyamadım, ikinci defa soruyorum. Lütfen sorunun numarasını söyleyin. Numarayı bilmiyorsanız sıradaki deyin, sıradaki numara verilir."
    static let recoveredAskNumber = "Bağlantı yeniden onarıldı. Lütfen okuduğunuz sorunun numarasını söyleyin."

    /// "Ortak paragraf" denince (başka bir şey söylenmeden duraklanırsa) kulaklıktan söylenir
    static let passagePrompt = "Lütfen ortak paragrafı okuyun, bitince Tamam deyin."
    static let passageTaken = "Paragraf metnini aldım. Bu paragraf hangi sorular için? Soru numaralarını söyleyip Tamam deyin."
    static let passageTargetsAgain = "Numaraları anlayamadım, ikinci defa soruyorum. Örneğin beş altı yedi deyip Tamam deyin."
    /// Numaralar üst üste anlaşılamadı: paragraf yalnız sıradaki soruya bağlanır (kaybolmasın, döngü bitsin)
    static func passageFallback(_ next: Int, cameraNext: Bool = false) -> String {
        return "Numaraları anlayamadım. Paragraf yalnız sıradaki soru, yani \(next). soru için kaydedildi."
            + (cameraNext ? "" : " Şimdi soruyu okuyabilirsiniz.")
    }
    static let recoveredAskTargets = "Bağlantı yeniden onarıldı. Paragraf metnini aldım. Hangi sorulara ait olduğunu söyleyip Tamam deyin."
    static let passageEmpty = "Paragraf metni boş kaldı. Ortak paragraf deyip paragrafı yeniden okuyun."
    /// `cameraNext`: sıradaki adım kamera sorusu (ayrıca söylenir); "soruları okuyabilirsiniz" denmez
    static func passageReady(_ numbers: [Int], cameraNext: Bool = false) -> String {
        return "Ortak paragraf \(QuestionComposer.listText(numbers)) numaralı sorular için kaydedildi."
            + (cameraNext ? "" : " Şimdi soruları okuyabilirsiniz.")
    }

    /// Yarım okuma kesilip bağlantı düzelince: en son okunan cümle tekrarlanır, kullanıcı oradan devam eder (söyledikleri birleştirilir)
    static func continuePartial(passage: Bool, number: Int?, sentence: String) -> String {
        var text = "Bağlantı yeniden onarıldı. "
        if passage {
            if sentence.isEmpty { return text + "Ortak paragraf kipindesiniz. Paragrafı okuyun, bitirince tamam deyin." }
            return text + "Ortak paragrafta en son şu cümleyi okudunuz: \(sentence). Buradan devam edebilirsiniz; bitirince tamam deyin."
        }
        if let number = number {
            text += "En son \(TurkishOrdinal.inQuestion(number)) şu cümleyi okudunuz: \(sentence). "
        } else {
            text += "En son şu cümleyi okudunuz: \(sentence). "
        }
        return text + "Buradan devam edebilirsiniz."
    }

    // MARK: Beklenmedik kapanma, sistem sağlığı, takılma

    /// Program beklenmedik kapanıp yeniden açılınca (sesli): ne oldu, yarım iş ne olacak
    static func resumed(cause: String, downSeconds: Int?, pending: PendingWork?, camera: Bool = false) -> String {
        var text = "Program beklenmedik biçimde kapanıp yeniden açıldı"
        if let seconds = downSeconds, seconds >= 3 { text += ", yaklaşık \(duration(seconds)) kapalı kaldı" }
        text += ". Olası neden: \(cause)."
        if let pending = pending {
            text += pending.spoken != nil
                ? " Son sorunun cevabını yeniden okuyorum."
                : " Son sorunuz Gemini'ye gitmişti, cevabı yeniden alıyorum."
        } else {
            text += camera ? " Sistem hazır." : " Sistem hazır. Soru yarım kaldıysa lütfen son soruyu baştan okuyun."
        }
        return text
    }

    /// Kapanmadan önceki ortak paragraf geri yüklendi (ses kaydı kayboldu, metin kaldı)
    /// `photo`: paragraf kamerayla çekilmişti; kapanmada videosu kayboldu, yalnız fotoğrafı korundu
    static func resumedPassage(_ numbers: [Int], photo: Bool = false) -> String {
        return "Ortak paragraf \(photo ? "fotoğraf olarak" : "yazı olarak") korundu: \(QuestionComposer.listText(numbers)) numaralı sorular için geçerli."
    }

    static func duration(_ seconds: Int) -> String {
        return seconds < 90 ? "\(seconds) saniye" : "\(seconds / 60) dakika"
    }

    static let restartLoop = "Program kısa sürede art arda beklenmedik biçimde kapandı; açılış döngüsüne girmemek için otomatik başlatma durduruldu. Hazır olunca Başlat'a basın."
    static let memoryLow = "Telefonun belleği azaldı. Yük azaltıldı: yardımcı İngilizce tanıma kapatıldı. Test sürüyor."
    static let hot = "Telefon ısındı ve yavaşlayabilir. Mümkünse serin tutun. Test sürüyor."
    static let veryHot = "Telefon çok ısındı ve kapanabilir. Mümkünse hemen serin bir yere alın."
    static let lowPowerMode = "Telefon düşük güç modunda. Arka plandaki işler kısıtlanır; Ayarlar'dan düşük güç modunu kapatın."
    static func lowDisk(_ megabytes: Int) -> String {
        return "Telefonda yalnız \(megabytes) megabayt boş yer kaldı. Ses kayıtları yazılamayabilir."
    }
    /// Çıkış ses seviyesi çok düşük: cevaplar duyulmaz. iOS uygulamanın sesi kendiliğinden açmasına izin vermez; kullanıcı tuşla açar.
    static func lowVolume(_ percent: Int) -> String {
        return "Telefonun ses seviyesi yüzde \(percent), çok düşük. Cevapları duyamayabilirsiniz; telefonun ses artırma tuşuna basın."
    }
    static let stuckRestarting = "Bir adım beklenenden uzun sürdü; sistem yeniden kuruluyor."

    static let soundTest = "Ses denemesi. Beni kulaklığınızdan duyuyorsanız ses yolu çalışıyor."
    static func lowBattery(_ percent: Int) -> String {
        return "Telefonun şarjı yüzde \(percent). Telefonu şarja takın."
    }

    static let noEnglishDictation = "Telefonda çevrimdışı İngilizce dikte yüklü değil; İngilizce sorular yalnız ses kaydından çözülür. Ayarlar, Genel, Klavye, Dikte bölümünden İngilizce'yi de ekleyip internetteyken bir kez indirin."
    /// Onarım başlarken kulaklıktan söylenen kısa bilgiler
    static let networkLost = "İnternet bağlantısı yok. Test duraklatıldı, bağlantı onarılıyor."
    /// Telefonda SIM kart yokken internet yoksa: hücresel/sıfırlama Kestirmeleri çalıştırılmaz, neden açıkça söylenir
    static let noSimNoInternet = "İnternet yok ve telefonda SIM kart yok, hücresel veri kullanılamaz. Telefonu internet olan bir Wi-Fi ağına bağlayın."
    /// Çevrimdışı çekim kipinde açılış: sınav durmaz, çekimler telefonda birikir
    static let offlineCaptureStart = "Telefonda SIM kart yok ve internet yok. Sorular kamerayla çekilip telefonda saklanacak, internet gelince sırayla gönderilecek."
    /// Çekimden sonra (SIM yok): ne olduğu, kaç soru beklediği ve ne olacağı söylenir; kullanıcı boşlukta kalmaz
    static func cameraSavedOfflineContinue(waiting: Int) -> String {
        return "Soru çekildi ve telefonda saklandı. Telefonda şu an \(waiting) bekleyen soru var; internet gelince eskiden yeniye sırayla gönderilecek. Sıradaki soruya geçebilirsiniz."
    }
    /// Çekim bitti, SIM yok: internete geçilmez (hücresel yok), yalnız internet var mı diye bakılır
    static let cameraCapturedOffline = "Soru için video ve fotoğraf çekimi başarıyla yapıldı. Kamera kapatıldı. Telefonda SIM kart yok, internet kontrol ediliyor."
    /// Toplu gönderimde sıradaki bekleyen çekim gönderilirken
    static func cameraDrainSending(index: Int, total: Int) -> String {
        if total <= 1 { return "Bekleyen soru Gemini'ye gönderiliyor, cevabı bekleyin." }
        return "Bekleyen \(total) sorudan \(ordinal(index)) Gemini'ye gönderiliyor, cevabı bekleyin."
    }
    /// Çevrimdışıyken dinlerken "Dinliyorum" yerine: internet yok, kaç soru bekliyor
    static func listeningOffline(waiting: Int) -> String {
        if waiting <= 0 { return "Dinliyorum. Şu an internet yok; çekilen sorular telefonda saklanacak, internet gelince gönderilecek." }
        return "Dinliyorum. Şu an internet yok; telefonda \(waiting) soru bekliyor, internet gelince sırayla gönderilecek."
    }
    static func cameraFailedOfflineContinue(_ failure: CameraFailure) -> String {
        return "\(failure.message) İnternet de yok; soruyu yeniden çekmeyi deneyebilirsiniz."
    }
    static let hardwareRepairing = "Kulaklık ya da mikrofon sorunu var. Test duraklatıldı, onarılıyor."
    /// Konuşma tanıma düştü; kulaklık ve mikrofon sağlam. Kullanıcı neyin onarıldığını bilsin, sessizlik kesinti gibi görünmesin.
    static let recognizerRestarting = "Konuşma tanıma durdu, yeniden kuruluyor. Kulaklık ve mikrofon sağlam."
    static let recognizerAgain = "Konuşma tanıma yine düştü, yeniden kuruluyor."
    static let recognizerStuck = "Konuşma tanıma açılamıyor. On beş saniyede bir yeniden deniyorum. Düzelmezse telefonu yeniden başlatın."
    static let dictationOff = "Konuşma tanıma kapalı. Ayarlar, Genel, Klavye bölümünde Dikteyi Etkinleştir seçeneğini açın."
    static func recordingFailed(_ number: Int) -> String {
        return "Soru \(number) cevabının ses kaydı klasöre yazılamadı. Telefonda yer kalmamış ya da kayıt klasörüne erişim gitmiş olabilir. Cevap okundu."
    }
    static let transcriptFailed = "Cevaplar yazı dosyasına eklenemedi. Telefonda yer kalmamış ya da kayıt klasörüne erişim gitmiş olabilir."
    static let answerFailed = "Cevap alınamadı. Soruyu yeniden oku."
    /// Kulaklık sağlam, mikrofon tarafı onarılıyor (Kestirme çalışmaz)
    static let micRepairing = "Mikrofon sorunu var. Test duraklatıldı, mikrofon yeniden kuruluyor."
    /// Cevap diğer modeller yanıt vermeyince ÜCRETLİ modelden geldi (para harcandı); söylenen tek cümle budur
    static let paidModelUsed = "Ücretli modelden cevaplandı."
    /// Ücretli bir model kota / hız sınırına takıldı (kullanıcı isteği 2026-12-03: sesli söylensin): sınırın türü ve ne zaman açılacağı
    static func quotaHit(model: String, kind: GeminiSupport.QuotaKind) -> String {
        let when: String
        switch kind {
        case .daily: when = "Günlük sınır doldu; Türkiye saatiyle sabah 10 ile 11 arasında açılır."
        case .minute: when = "Dakikalık sınır; bir iki dakika içinde açılır."
        case .spend: when = "Harcama hız sınırı; en geç on dakikada açılır."
        case .unknown: when = "Ne zaman açılacağı belli değil."
        }
        return "\(model) kota sınırına takıldı. \(when) Bu model beş dakika sona alındı; önce öteki modeller denenecek."
    }
    static let noKeyShort = "Gemini API anahtarı girilmemiş. Ayarlardan yapıştırın."
    /// Gemini kaynak deposuyla gelen isteği geri çevirdi (depo silinmiş ya da model dosya aramayı desteklemiyor): cevap kaynaksız alındı
    static let sourceRejected = "Gemini kaynak deposunu kabul etmedi; cevap kaynaksız verildi. Test bitince Ayarlar, Gemini bölümünden dosyaları senkronize edin."
    static let noOnDevice = "Bu telefonda çevrimdışı Türkçe dikte yüklü değil. Ayarlar, Genel, Klavye, Dikte bölümünden Türkçe'yi ekleyip internetteyken bir kez indirin."
    static let permissionDenied = "Mikrofon ve konuşma tanıma izni gerekli. Ayarlar, Sesli Kontrol-Mikrofonlu bölümünden izin verin."
    static let notConfigured = "Kestirme adları boş; kendi kendini onarma kapalı. Ayarlardan kestirmelerin adını yazın."
    static let nothingToReplay = "Tekrarlanacak cevap yok."
    /// "Anlamadım / bir daha söyle" denince söylenecek hiçbir anons ve cevap yoksa
    static let nothingToRepeat = "Tekrar edilecek bir şey yok."
    /// Belirli bir sorunun cevabı istendi ("5. sorunun cevabını tekrarla") ama o numara için kayıt yok
    static func noAnswerFor(_ number: Int) -> String { return "\(number) numaralı soru için kayıtlı cevap yok." }

    // MARK: Sesli iptal komutları
    /// "Soruyu iptal et": okunan soru silindi; ardından kamera sorusu geliyorsa "baştan okuyun" denmez
    static let questionCancelled = "Okunan soru silindi. Lütfen soruyu baştan okuyun."
    static let questionCancelledCamera = "Okunan soru silindi."
    static let nothingToCancelQuestion = "Silinecek soru yok."
    /// "Soruyu atla" / "yeni soru": yarım kalan ya da yanlış anlaşılan soru bırakıldı; sıradaki soru okunur (kamera sorusu geliyorsa "okuyun" denmez)
    static let questionSkipped = "Soru atlandı. Sıradaki soruyu okuyabilirsiniz."
    static let questionSkippedCamera = "Soru atlandı."
    static let nothingToSkipQuestion = "Atlanacak soru yok. Sıradaki soruyu okuyabilirsiniz."
    /// "Son soruyu sil": silmeden önce onay istenir; silinen numara söylenir. Cevap gelmezse ya da anlaşılmazsa üçüncü soruşta vazgeçilir (hiçbir şey silinmez)
    static let nothingToDeleteLast = "Silinecek kayıtlı soru yok."
    /// `section`: bölümlü sınavda hangi bölümün kaydı olduğu da söylenir (aynı numaralı soru her bölümde bulunur); 0: bölümsüz sınav
    static func confirmDeleteLast(_ number: Int, section: Int = 0) -> String {
        return "\(questionPhrase(number, section: section)) kaydı silinecek: cevabı ve ses kaydı kalmayacak. Emin misiniz? Silmek için evet, vazgeçmek için hayır deyin."
    }
    static func confirmDeleteLastAgain(_ number: Int, section: Int = 0) -> String {
        return "Cevap alamadım, ikinci defa soruyorum. \(questionPhrase(number, section: section)) kaydı silinsin mi? Evet ya da hayır deyin."
    }

    // MARK: İstenen soruyu silme ve soru numarası düzeltme (bölüm ve numara söylenir, ikisi tekrarlanıp onay alınır)
    /// "Birinci bölümdeki " / "Birinci bölümdeki" cümle başı; bölümsüz sınavda boş
    static func sectionWhere(_ section: Int) -> String {
        return section > 0 ? "\(ordinal(section)) bölümdeki " : ""
    }
    /// "Soru 7" (bölümsüz sınav) ya da "Birinci bölümdeki soru 7": hangi bölümün kaydı olduğu da söylenir (aynı numaralı soru her bölümde bulunur)
    static func questionPhrase(_ number: Int, section: Int) -> String {
        return section > 0 ? "\(ordinalCapital(section)) bölümdeki soru \(number)" : "Soru \(number)"
    }
    static let nothingToEdit = "Kayıtlı soru yok."
    static func askWhichSection(current: Int) -> String {
        return "Hangi bölümdeki soru? Şu an \(ordinal(current)) bölümdesiniz. Bu bölüm için bu bölüm deyin ya da bölüm numarasını söyleyin."
    }
    static func askDeleteNumber(section: Int) -> String {
        return "Lütfen silinecek \(sectionWhere(section))sorunun numarasını söyleyin."
    }
    static func askRenumberFrom(section: Int) -> String {
        return "Lütfen düzeltilecek \(sectionWhere(section))sorunun numarasını söyleyin."
    }
    static func askRenumberTo(from: Int) -> String {
        return "Soru \(from). Lütfen bu soruya verdiğiniz yeni numarayı söyleyin."
    }
    /// Numara ya da bölüm anlaşılmadı / söylenmedi: ikinci ve üçüncü soruşta "ikinci / üçüncü defa soruyorum" denir; üçüncüde de olmazsa işlem bırakılır
    static func editAgain(_ prompt: String, lead: String) -> String {
        return "\(lead), ikinci defa soruyorum. " + prompt
    }
    static func noSuchRecord(_ number: Int, section: Int) -> String {
        return "\(questionPhrase(number, section: section)) kayıtlı değil."
    }
    static func noRecordsInSection(_ section: Int) -> String {
        return "\(ordinalCapital(section)) bölümde kayıtlı soru yok."
    }
    static func sameNumber(_ number: Int) -> String {
        return "Yeni numara eski numarayla aynı: \(number)."
    }
    static let editGivenUp = "Numara alınamadı, işlem iptal edildi. Hiçbir kayıt değiştirilmedi."
    static let editCancelled = "Tamam, işlem iptal edildi. Hiçbir kayıt değiştirilmedi."
    /// İstenen sorunun kaydı silindi. `reread`: sıradaki numara silinen soruya döndü (soru yeniden okunur)
    static func chosenQuestionDeleted(_ number: Int, section: Int, reread: Bool, cameraNext: Bool) -> String {
        return "\(questionPhrase(number, section: section)) kaydı silindi." + (cameraNext ? "" : (reread ? " Soruyu yeniden okuyabilirsiniz." : " Lütfen sonraki soruyu okuyun."))
    }
    /// Numara düzeltme: iki numara tekrarlanır ve onay istenir. `overwrite`: yeni numaralı kayıt zaten var, değişince silinecek
    static func confirmRenumber(from: Int, to: Int, section: Int, overwrite: Bool) -> String {
        let warning = overwrite ? " Dikkat: şu an kayıtlı olan soru \(to) silinecek, yerine bu soru geçecek." : ""
        return "\(questionPhrase(from, section: section)), soru \(to) olarak değiştirilecek.\(warning) Onaylıyor musunuz? Evet ya da hayır deyin."
    }
    static func confirmRenumberAgain(from: Int, to: Int, section: Int) -> String {
        return "Cevap alamadım, ikinci defa soruyorum. \(questionPhrase(from, section: section)), soru \(to) olarak değiştirilsin mi? Evet ya da hayır deyin."
    }
    static func questionRenumbered(from: Int, to: Int, section: Int, cameraNext: Bool) -> String {
        let place = section > 0 ? "\(ordinalCapital(section)) bölümde " : ""
        return "\(place)\(from) olan soru numarası \(to) olarak değiştirildi." + (cameraNext ? "" : " Lütfen sonraki soruyu okuyun.")
    }
    static let renumberFailed = "Dosyalar yeniden adlandırılamadı; numara değiştirilemedi."
    static func renumberCancelled(cameraNext: Bool) -> String {
        return "Tamam, numara değiştirilmedi." + (cameraNext ? "" : " Soruyu okuyabilirsiniz.")
    }
    static func lastQuestionDeleted(_ number: Int, cameraNext: Bool) -> String {
        return "Soru \(number) kaydı silindi." + (cameraNext ? "" : " Soruyu yeniden okuyabilirsiniz.")
    }
    static let deleteCancelled = "Tamam, kayıt silinmedi. Soruyu okuyabilirsiniz."
    static let deleteCancelledCamera = "Tamam, kayıt silinmedi."
    /// "Paragrafı iptal et": okunan ya da numaraları beklenen paragraf vazgeçildi / kayıtlı ortak paragraf silindi / silinecek paragraf yok.
    /// `cameraNext`: bu soru için kamera yeniden sorulacak ("soruyu okuyun" denmez)
    static func passageCancelled(cameraNext: Bool) -> String {
        return "Ortak paragraf iptal edildi." + (cameraNext ? "" : " Lütfen sonraki soruyu okuyun.")
    }
    static func storedPassageCancelled(cameraNext: Bool) -> String {
        return "Kayıtlı ortak paragraf silindi." + (cameraNext ? "" : " Lütfen sonraki soruyu okuyun.")
    }
    static func noPassageToCancel(cameraNext: Bool) -> String {
        return "Silinecek ortak paragraf yok." + (cameraNext ? "" : " Lütfen sonraki soruyu okuyun.")
    }
    static let noHeadphonesForReplay = "Bluetooth kulaklık bağlı değil; tekrar için kulaklığı bağlayın."

    // MARK: Bilgi ve düzeltme komutları ("yardım", "ne duydun", "son cümleyi sil", "durum", "cevapsız soruları söyle")
    /// Her komut yaptığını ya da yapamadığını kısaca söyler
    static let helpCommands = "Komutlar: Başla, taramayı hemen başlatır. Testi bitir. Cevapları tekrarla. Son cevabı tekrarla. Soruyu iptal et. Soruyu atla. Son soruyu sil. Paragrafı iptal et. Ortak paragraf. Son cümleyi sil. Ne duydun. Durum. Cevapsız soruları söyle. Raporlar için internet, mikrofon, kulaklık, ses, kamera, şarj, ısı ya da ram durumu deyin; hepsi için genel rapor deyin. Sesi aç ya da sesi kıs deyin. Kamera ayarları için görüntü kalitesini yüksek yap ya da kadrajı dikey yap deyin. Çekimde sesle yardım için konumlandırmayı aç ya da kapat deyin; yalnız toplu çekim için konumlandırma desteğini aç ya da kapat. Başla demeden önce kadraj kontrolü deyin. Duyamadığınız her şeyi bir daha söyle diyerek tekrarlatabilirsiniz."
    /// "Ne duydun": soru metni yoksa
    static let nothingHeard = "Henüz bir şey duymadım."
    /// "Ne duydun" soru dinlenmediği bir anda söylendi (evet/hayır, numara, menü…)
    static let noQuestionText = "Şu anda dinlenen bir soru metni yok."
    /// Duyulan metin: uzunsa yalnız son sözcükler okunur
    static func heard(_ text: String, limit: Int = 30) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard words.count > limit else { return "Duyduğum: " + words.joined(separator: " ") + "." }
        return "Metin uzun. Duyduğum son \(limit) sözcük: " + words.suffix(limit).joined(separator: " ") + "."
    }
    /// "Son cümleyi sil": silinecek bir şey yok
    static let nothingToDelete = "Silinecek cümle yok."
    /// Silinen sözün başı okunur (ilk sekiz sözcük); soru metninden bir şey kaldıysa devam edilir, kalmadıysa baştan okunur
    static func lastSentenceDeleted(_ removed: [String], remaining: Bool) -> String {
        let shown = removed.prefix(8).joined(separator: " ") + (removed.count > 8 ? " ve devamı" : "")
        return "Son cümle silindi: \(shown). " + (remaining ? "Soruyu okumaya devam edebilirsiniz." : "Soru metni boş kaldı, baştan okuyabilirsiniz.")
    }
    /// "Durum": yalnız bilinen bilgiler söylenir (kulaklık, internet, pil bilinmiyorsa atlanır)
    static func status(answers: Int, next: Int, headphones: Bool?, internet: NetPulse, battery: Int?, charging: Bool) -> String {
        var parts: [String] = [answers == 0 ? "Henüz cevaplanan soru yok." : "\(answers) soru cevaplandı.", "Sıradaki soru numarası \(next)."]
        if let headphones = headphones { parts.append(headphones ? "Kulaklık bağlı." : "Kulaklıkta sorun var.") }
        switch internet {
        case .up: parts.append("İnternet var.")
        case .down: parts.append("İnternet yok.")
        case .suspect: parts.append("İnternet kararsız.")
        case .unknown: break
        }
        if let battery = battery { parts.append("Pil yüzde \(battery)" + (charging ? ", şarjda." : ".")) }
        return parts.joined(separator: " ")
    }
    /// "Cevapsız soruları söyle": 1'den en yüksek cevaplanan numaraya kadar cevabı olmayanlar
    static func missingAnswers(_ numbers: [Int], highest: Int) -> String {
        if highest == 0 { return "Henüz cevaplanan soru yok." }
        guard !numbers.isEmpty else { return "Cevapsız soru yok. \(highest) numaraya kadar hepsi cevaplandı." }
        let shown = Array(numbers.prefix(12))
        return "Cevabı olmayan sorular: \(QuestionComposer.listText(shown))" + (numbers.count > shown.count ? " ve devamı." : ".")
    }

    /// Gemini hata verince kulaklıktan söylenen kısa cümle
    static func geminiFailure(_ error: GeminiError) -> String {
        switch error.kind {
        case .quota: return "Gemini kotası doldu. Soruyu biraz sonra tekrar oku."
        case .key: return "Gemini API anahtarı reddedildi. Ayarlardan anahtarı kontrol et."
        case .cap: return "Gemini harcama sınırı doldu."
        case .blocked: return "Gemini bu soruyu güvenlik nedeniyle engelledi. Soruyu tekrar oku."
        case .tooBig: return "Soru çok uzun geldi. Daha kısa oku."
        case .model: return "Gemini modeli bulunamadı."
        case .empty: return "Gemini boş cevap verdi. Soruyu tekrar oku."
        default: return "Gemini cevap veremedi. Soruyu tekrar oku."
        }
    }

    // MARK: Sürüm 4: kamera
    static let askCamera = "Bu soruyu kamera ile çekip göndermek ister misiniz? Evet ya da hayır deyin."
    static let askCameraAfterRecovery = "Bağlantı yeniden onarıldı. Bu soruyu kamera ile çekip göndermek ister misiniz? Evet ya da hayır deyin."
    static let askCameraAgain = "Anlayamadım, ikinci defa soruyorum. Bu soruyu kamera ile çekip göndermek ister misiniz? Evet ya da hayır deyin."
    // Görüntülü sınav (programın tek türü): sıradaki soru için kamera hazırdır; "hayır" sesle okumaya geçirmez
    static let askCameraOnly = "Sıradaki soru için kamera hazır. Başlamak için başla deyin."
    static let askCameraOnlyAfterRecovery = "Bağlantı yeniden onarıldı. " + askCameraOnly
    static let askCameraOnlyAgain = "Anlayamadım, ikinci defa soruyorum. " + askCameraOnly
    static func askCameraOnlyRepeat(_ attempt: Int) -> String {
        let ordinal = attempt >= 3 ? "üçüncü" : "ikinci"
        return "Cevap vermediniz, \(ordinal) defa soruyorum. " + askCameraOnly
    }
    /// Görüntülü sınavda "hayır" denirse
    static let cameraOnlyStays = "Görüntülü sınavdasınız."
    static let readyCamera = "Ben hazırım, sistem kontrol edildi ve problem yok."
    /// Kamera sorusu açık ama kamera adı ya da kestirme adları yazılmamış: sessizce V3'e dönülmez, kullanıcıya söylenir
    /// Görüntülü sınavda (programın tek türü) kamera ayarları eksik: sesle okuma yoktur, tarama yapılamaz
    static let readyCameraMissingScan = "Ben hazırım, sistem kontrol edildi. Kamera ayarları eksik: kamera adı ya da kestirme adları yazılmamış. Tarama yapılamaz; ayarlardan tamamlayıp yeniden başlatın."
    static let readyCameraMissing = "Ben hazırım, sistem kontrol edildi. Kamera ayarları eksik olduğu için sorular sesle okunacak."
    static let cameraDeclined = "Tamam. Soruyu okuyun, bitince Cevapla deyin."
    /// Kamera sorusu cevapsız kaldıkça sıra sayısıyla yeniden sorulur (2. ve 3. soruş); üçüncüde de cevap gelmezse kameraya kendiliğinden geçilir
    static func askCameraRepeat(_ attempt: Int) -> String {
        let ordinal = attempt >= 3 ? "üçüncü" : "ikinci"
        return "Cevap vermediniz, \(ordinal) defa soruyorum. Bu soruyu kamera ile çekip göndermek ister misiniz? Evet ya da hayır deyin."
    }
    /// "Evet" denince (ya da üçüncü soruşta cevap gelmeyince): çekilecek şeyin soru mu paragraf mı olduğu sorulur
    static let askCaptureKind = "Soru mu, ortak paragraf mı çekeceksiniz? Birinci seçenek soru, ikinci seçenek paragraf."
    static let askCaptureKindAfterRecovery = "Bağlantı yeniden onarıldı. " + askCaptureKind
    static let askCaptureKindAgain = "Anlayamadım, ikinci defa soruyorum. " + askCaptureKind
    static func askCaptureKindRepeat(_ attempt: Int) -> String {
        let ordinal = attempt >= 3 ? "üçüncü" : "ikinci"
        return "Cevap vermediniz, \(ordinal) defa soruyorum. " + askCaptureKind
    }
    static let captureKindDefault = "Cevap vermediniz. Soru olarak çekiyorum."
    static let cameraAutoStart = "Cevap vermediniz. Üç defa sordum, kamera ile devam ediyorum."
    static let cameraConnecting = "Kameraya geçiliyor. Birkaç saniye bekleyin."
    /// Oturum başında kameraya bağlanıldı (görüntü ana ekranda); hemen ardından internete geçilir
    static let cameraStartOK = "Kamera bağlandı. Şimdi internete geçiliyor."
    /// Oturum başında kameraya ulaşılamadı: sorular sesle okunur, kamera yoklanır
    static func readyCameraDown(minutes: Int = 5) -> String {
        return "Ben hazırım, sistem kontrol edildi. Kameraya ulaşılamadı; sorular sesle okunacak. Kamerayı \(minutes) dakikada bir kontrol edeceğim, düzelirse haber vereceğim."
    }
    static let cameraShortcutsMissing = "Kamera için kestirme adları yazılmamış. Ayarlardan yazın. Şimdilik soruyu okuyun, bitince Cevapla deyin."
    static let cameraRepairing = "Kameraya bağlanılamadı. Bağlantı onarılıyor."
    /// İki denemeden sonra: uçak modu aç/kapa (bağlantı sıfırlama kestirmesi) çalışmadan önce
    static let cameraResetting = "Kameraya hâlâ bağlanılamadı. Telefonun bağlantıları sıfırlanıyor, lütfen bekleyin."
    static let cameraResetDone = "Bağlantılar sıfırlandı. Kameraya yeniden bağlanılıyor."
    /// Çekim başarılı: kullanıcı neyin tamamlandığını ve sıradaki adımı duyar
    static let cameraCaptured = "Soru için video ve fotoğraf çekimi başarıyla yapıldı. Kamera kapatıldı, internete geçiliyor."
    static let cameraSending = "İnternet geldi. Soru Gemini'ye gönderiliyor, cevabı bekleyin."
    static let cameraSendingWithPassage = "İnternet geldi. Soru, ortak paragrafın görüntüleriyle birlikte Gemini'ye gönderiliyor, cevabı bekleyin."
    static let questionSentWithPassage = "Soru, ortak paragrafın görüntüleriyle birlikte Gemini'ye gönderildi, cevap bekleniyor."
    static let cameraEntryText = "Kamera ile çekilen soru"
    static let cameraSavedOffline = "Soru çekildi ama internet gelmedi. Telefonda saklandı; bağlantı onarılıyor, düzelince gönderilecek."
    static let recoveredPendingShot = "Bağlantı yeniden onarıldı."
    static let cameraSlowParked = "Gemini çekilen soruya birkaç kez cevap vermedi. Soru telefondaki klasörde duruyor; bu testte artık denenmeyecek, sonraki testte yeniden gönderilecek."
    static let cameraPendingParked = "Önceki çekilen soru birkaç kez gönderilemedi. Telefondaki klasörde duruyor; bu testte artık denenmeyecek, sonraki testte yeniden gönderilecek."
    static let cameraPendingKept = "Önceki çekilen soru yine gönderilemedi. Telefonda duruyor; internet düzelince sırayla gönderilecek."
    /// Telefonda bekleyen çekimlerin gönderimi başlarken (bir toplu gönderimde bir kez söylenir)
    static let cameraPendingSending = "İnternet bağlantısı tekrar kuruldu, dosya gönderimi yapılıyor, lütfen biraz bekleyiniz."
    /// Bekleyenlerin hepsi sırayla gönderilip cevapları alındıktan sonra: canlı sorulara dönülür
    static let cameraPendingDone = "Bekleyen tüm dosyalar Gemini'ye gönderildi ve cevapları alındı. Canlı sorulara devam edebilirsiniz."

    // MARK: Sürüm 4: sayfa bazlı toplu çekim (bir oturumda birkaç sayfa, çekim boyunca ses ve titreşim yok)
    /// Hazır bekleme (kamera bağlı, telefon kameranın Wi-Fi'sinde, hücresel kapalı): talimat beklenir, "Başla" deyince süre hemen başlar
    static func askCameraSeries(seconds: Int) -> String {
        return "Kamera oturumu için talimatınızı bekliyorum. Başla deyince geri sayımla başlayacak; süreniz \(seconds) saniye."
    }
    /// "Başla" denince, kamera açılmadan önce (kamera "Başla"dan sonra açılır; kameraya geçişte kulaklık kısa süre düşebilir)
    static let seriesConnecting = "Kamera açılıyor."
    /// Kamera açıldı, süre henüz başlamadı: kullanıcı sayfayı hazırlasın; ardından beşten bire sayılır ve "Başladı." denir (kullanıcı kararı 2026-11-18)
    static let seriesGetReady = "Hazır olun."
    static func seriesCountdownNumber(_ n: Int) -> String {
        let words = ["", "Bir", "İki", "Üç", "Dört", "Beş", "Altı", "Yedi", "Sekiz", "Dokuz", "On"]
        return n >= 1 && n < words.count ? words[n] : String(n)
    }
    /// Açılışta kameraya bağlanıldıktan sonra tek anonsta: hazırım + talimat (soru sonra ayrıca sorulmaz)
    static let seriesReadyLead = "Ben hazırım, kamera bağlandı."
    static func readySeries(seconds: Int) -> String {
        return seriesReadyLead + " " + askCameraSeries(seconds: seconds)
    }
    // MARK: Otomatik zamanlı başlatma (kullanıcı kararı 2026-11-19; bkz. `AutoStart`)

    /// "Başlat"tan sonra, kamera açılış saati beklenirken (kamera kapalı, internet açık)
    static func autoWaiting(clock: String) -> String {
        return "Kamera açılış saati \(clock)."
    }
    /// Kamera açıldı: taramanın başlaması için beklenen soru istenir. `number` nil: hangi sorunun sırada olduğu bilinmiyor
    static func autoShow(number: Int?) -> String {
        guard let number = number else { return "Kameranın başlaması için lütfen sıradaki soruyu okutunuz." }
        return "Kameranın başlaması için lütfen \(number). soruyu okutunuz."
    }
    /// Sonraki taramalar (kullanıcı kararı 2026-11-19): iki sayfalık taramalar arasında 15 sn boşluk; son 5 saniyede beşten bire sayılır. `next`: cevabı
    /// alınmamış en küçük soru numarası (kullanıcı hangi sayfayı hazırlayacağını bilsin)
    /// Kullanıcı kararı 2026-11-26: eksik kalan soru İSTENMEZ; sıradaki yeni soru söylenir ve kullanıcı istediği soruyu gösterebilir. `missing`
    /// verilirse (eksik listesi değiştiğinde) eksikler yalnız hatırlatılır
    static func autoGap(seconds: Int, next: Int, missing: [Int] = []) -> String {
        let ask = "Yeni iki sayfalık tarama için \(next). soruyu ya da istediğiniz bir soruyu kameraya gösterin. Soru görülünce, en geç \(seconds + Int(AutoStart.sequentialMaxWait)) saniye sonra başlar."
        return missing.isEmpty ? ask : autoMissing(missing) + " İsterseniz sonra okutabilirsiniz. " + ask
    }
    /// Eksik soruların hatırlatılması: "Eksik soru: 7." / "Eksik sorular: 7 ve 12."
    static func autoMissing(_ numbers: [Int]) -> String {
        return (numbers.count == 1 ? "Eksik soru: " : "Eksik sorular: ") + compactList(numbers) + "."
    }
    /// Önceden eksik olan soruların cevabı bu taramada geldi (sayfanın cevapları okunduktan sonra söylenir)
    static func autoCompleted(_ done: [Int], remaining: [Int]) -> String {
        let lead = done.count == 1 ? "Eksik olan \(done[0]). soru tamamlandı." : "Eksik sorulardan \(compactList(done)) tamamlandı."
        if remaining.isEmpty { return lead + " Eksik soru kalmadı." }
        return lead + (remaining.count == 1 ? " Kalan eksik soru: " : " Kalan eksik sorular: ") + compactList(remaining) + "."
    }
    /// Son aşama: son soru cevaplandı, aradan eksik kalan var. Eksikler söylenir ve okutulmaları için süre verilir; sesli komut beklenmez
    static func autoClosing(missing: [Int], seconds: Int, section: Bool) -> String {
        let time = seconds % 60 == 0 ? "\(seconds / 60) dakikanız" : "\(seconds) saniyeniz"
        let what = section ? "bölüm" : "sınav"
        return autoMissing(missing) + " Tamamlamak için \(time) var; soruyu kameraya gösterin. Göstermezseniz \(what) kendiliğinden tamamlanır."
    }
    /// Eksikler için verilen süre doldu
    static func autoWindowOver(section: Bool) -> String {
        return section ? "Süre doldu. Bölüm tamamlanıyor." : "Süre doldu. Sınav tamamlanıyor."
    }
    /// Beklenen soru görüldü: ardından beşten bire sayılır ve "Başladı." denir
    /// Önceki tarama cevapsız kaldı (kullanıcı kararı 2026-12-03): yeni tarama için süre verilir; evrak gösterilmezse cevapsız tarama yeniden gönderilir
    static func autoGapResend(seconds: Int) -> String {
        return "Önceki tarama cevapsız kaldı. Yeni tarama için \(seconds) saniye içinde evrakı kameraya gösterin; göstermezseniz önceki tarama Gemini'ye yeniden gönderilecek."
    }
    static let autoResending = "Evrak gösterilmedi. Önceki tarama Gemini'ye yeniden gönderiliyor."
    static let autoResendNoInternet = "Önceki tarama yeniden gönderilemedi: internet yok."
    static func autoSeen(number: Int) -> String {
        return "\(number). soru görüldü."
    }
    /// Geri sayım sürerken soru kadrajdan çıktı: süre başlamaz, soru yeniden beklenir
    static func autoLost(number: Int?) -> String {
        guard let number = number else { return "Soru görünmüyor. Lütfen yeniden okutunuz." }
        return "\(number). soru görünmüyor. Lütfen yeniden okutunuz."
    }
    /// En geç başlama saati (ya da sonraki taramalarda bekleme süresi) doldu: ardından on beşten bire sayılır
    static func autoDeadline(number: Int?, seconds: Int) -> String {
        let lead = number.map { "\($0). soru okutulmadı." } ?? "Soru okutulmadı."
        return lead + " Kayıt \(seconds) saniye sonra kendiliğinden başlayacak."
    }
    /// Karede soru görünüyor ama numarası okunamadı: ardından beşten bire sayılır
    static func autoUnread(number: Int?) -> String {
        guard let number = number else { return "Sorunun numarası okunamadı, yine de başlıyorum." }
        return "\(number). soru okunamadı, yine de başlıyorum."
    }
    /// "Başlat"ta yarıda kalmış sınav bulundu (kullanıcı kararı 2026-11-19): durumu kısaca bildirilir, kaldığı yerden devam edileceği söylenir; ardından
    /// tarama geri sayımla başlar (`autoGap`). `total`: ayarlardaki soru sayısı (0: belirtilmedi), `last`: cevabı alınmış en büyük soru numarası
    static func autoResumeReport(answered: Int, total: Int, last: Int?) -> String {
        var text = "Önceki sınav yarıda kalmış. "
        text += total > 0 ? "\(total) sorudan \(answered) soru cevaplandı" : "\(answered) soru cevaplandı"
        if let last = last { text += "; son cevaplanan \(last). soru" }
        return text + ". Kaldığı yerden devam ediyorum."
    }
    /// Art arda taramalarda hiç soru bulunamadı: sınav kendiliğinden kapanır (sesli komut istenmez)
    static func autoEmptyStop(scans: Int) -> String {
        return "Art arda \(scans) taramada soru bulunamadı. Sınav kapatılıyor."
    }
    /// Otomatik zamanlı başlatmada çekim olmadı: sesle okumaya geçilmez, tarama yeniden denenir
    static let autoRetry = "Tarama yeniden denenecek."
    /// Kamera çekimi olmayınca eklenen sesle okuma yönergesi (otomatik zamanlı başlatmada söylenmez)
    static let readInstead = " Şimdilik soruyu okuyun, bitince Cevapla deyin."
    /// Geri sayım sözcüğü (1–20): "On beş", "On dört" … "Bir"
    static func countWord(_ n: Int) -> String {
        let ones = ["", "Bir", "İki", "Üç", "Dört", "Beş", "Altı", "Yedi", "Sekiz", "Dokuz"]
        switch n {
        case 1...9: return ones[n]
        case 10: return "On"
        case 11...19: return "On " + ones[n - 10].lowercased(with: Locale(identifier: "tr_TR"))
        case 20: return "Yirmi"
        default: return String(n)
        }
    }
    /// Bağlantı 3 saattir kurulamadı (kullanıcı kararı 2026-11-19): yeniden denemeler durur
    static let outageGaveUp = "Bağlantı üç saattir kurulamadı; yeniden denemeler durduruldu. Aygıtları kontrol edip programı yeniden başlatın."

    /// Hazır beklerken "hayır" ya da "vazgeç" denirse: oturum başlamaz, beklemeye devam edilir
    static let seriesWaiting = "Tamam. Hazır olduğunuzda başla deyin."
    /// Kamera önceden bağlıyken "Başla" denince: süre bu cümle bitince başlar
    static let seriesGo = "Başladı."
    /// "Başla" denince hazır bekleyen kamera bağlantısı kopmuş çıktı: süre başlamaz, kamera yeniden hazırlanır
    static let seriesLinkLost = "Kamera bağlantısı kopmuş, süre başlamadı. Yeniden bağlanıyorum."
    static func askCameraSeriesAfterRecovery(seconds: Int) -> String {
        return "Bağlantı yeniden onarıldı. " + askCameraSeries(seconds: seconds)
    }
    static func askCameraSeriesAgain(seconds: Int) -> String {
        return "Anlayamadım, ikinci defa soruyorum. " + askCameraSeries(seconds: seconds)
    }
    static func askCameraSeriesRepeat(_ attempt: Int, seconds: Int) -> String {
        let ordinal = attempt >= 3 ? "üçüncü" : "ikinci"
        return "Cevap vermediniz, \(ordinal) defa soruyorum. " + askCameraSeries(seconds: seconds)
    }
    /// Oturum başlamadan, kestirme kulaklığı kapatmadan ÖNCE bir kez söylenir; çekim boyunca hiçbir şey söylenmez
    static func seriesStarting(seconds: Int, rhythm: Bool = false) -> String {
        if rhythm {
            return "Kamera oturumu başlıyor: \(seconds) saniye. Sayfaları yakından ve yavaşça tarayın; komut vermeyeceğim, yalnız her on saniyede süreyi söyleyeceğim. Süre dolunca haber vereceğim."
        }
        return "Kamera oturumu başlıyor: \(seconds) saniye. Çekim sessiz sürer, kulaklık kapanacak. Sayfaları sırayla kameraya gösterin. Süre dolunca haber vereceğim."
    }
    /// Oturum bitti, internet ve kulaklık geldi; görüntüler tek istekle gönderilir. `taken`: seçilen net görüntü sayısı (bulanık ve boş kareler elenir),
    /// `planned`: tam biten oturumda `taken`'a eşit, görüntü akışı kesildiyse oturumun süresi. `readable`: false ise telefon hiçbir karede yazı okuyamadı;
    /// en net kareler yine de gider (çekim çöpe atılmaz)
    static func seriesDone(taken: Int, planned: Int, readable: Bool = true) -> String {
        if taken < planned { return "Çekim yarıda kesildi. Alınabilen \(taken) net görüntü Gemini'ye gönderiliyor." }
        if !readable { return "Çekim bitti. Yazı net okunamadı; en net \(taken) görüntü yine de Gemini'ye gönderiliyor." }
        return "Çekim bitti. \(taken) net görüntü seçildi, Gemini'ye gönderiliyor."
    }
    /// Tarama gönderilmeyecek kadar kötü (kullanıcı kararı 2026-12-04; bkz. `CaptureDiagnosis.unsendable`): Gemini'ye gitmez, yeniden tarama istenir
    static func seriesUnsendable(blurry: Bool) -> String {
        return "Tarama gönderilmedi: hiçbir soru görülmedi ve karelerin neredeyse hiçbirinde yazı okunamadı. "
            + (blurry ? "Görüntü bulanık; kamera sayfaya çok yakın ya da odak dışı olabilir. " : "Sayfa kadrajda olmayabilir. ")
            + "Kamerayı sayfaya doğrultup yeniden tarayın."
    }
    /// Beklenen soruların hepsi şıklarıyla görüldüğü için tarama süre dolmadan bitti (kullanıcı kararı 2026-12-04)
    static let seriesAllSeen = "Bütün sorular görüldü."
    /// Art arda `Timing.maxRejectedScans` tarama geri çevrildikten sonra yine kötü görünen tarama gönderilir (kural yanılıyorsa kullanıcı kilitlenmesin)
    static let seriesSentAnyway = "Tarama yine kötü görünüyor; bu kez gönderiliyor."
    /// Oturum bitti ama internet gelmedi
    static let seriesSavedOffline = "Çekim bitti ama internet gelmedi. Görüntüler telefonda saklandı; internet gelince gönderilecek."
    /// Toplu çekimin PDF'i gönderilirken (bekleyen birkaç tane varsa hangisi olduğu söylenir)
    static func pageSending(index: Int, total: Int) -> String {
        if total <= 1 { return "PDF Gemini'ye gönderiliyor, cevapları bekleyin. Birkaç dakika sürebilir." }
        return "\(total) PDF'ten \(ordinal(max(index, 1))) Gemini'ye gönderiliyor, cevapları bekleyin. Birkaç dakika sürebilir."
    }
    /// PDF'te Gemini hiç soru bulamadı (görüntüler boş, okunamıyor ya da soru yok)
    static let pageNoQuestion = "Görüntülerde soru bulunamadı."

    // MARK: Sürüm 4: kamerayla ortak paragraf
    static let askPassageCamera = "Ortak paragraf. Paragrafı kamera ile çekmek ister misiniz? Evet ya da hayır deyin."
    static let askPassageCameraAgain = "Cevap alamadım, ikinci defa soruyorum. Ortak paragrafı kamera ile çekmek ister misiniz? Evet ya da hayır deyin."
    static let askPassageCameraAfterRecovery = "Bağlantı yeniden onarıldı. Ortak paragrafı kamera ile çekmek ister misiniz? Evet ya da hayır deyin."
    /// "Hayır": paragraf V3'teki gibi sesle okunur
    static let passageCameraDeclined = "Tamam. Lütfen ortak paragrafı okuyun, bitince Tamam deyin."
    static let passageCameraDefaultVoice = "Cevap alamadım. Ortak paragrafı okuyarak devam ediyoruz. Lütfen paragrafı okuyun, bitince Tamam deyin."
    static let passageShortcutsMissing = "Kamera için kestirme adları yazılmamış. Ayarlardan yazın. Şimdilik ortak paragrafı okuyun, bitince Tamam deyin."
    static let passageCameraConnecting = "Ortak paragraf için kameraya geçiliyor. Birkaç saniye bekleyin."
    static let passageCaptured = "Paragraf için video ve fotoğraf çekimi başarıyla yapıldı. Kamera kapatıldı, internete geçiliyor."
    /// İnternet geldi, paragraf alındı: hangi sorulara ait olduğu sorulur (V3'teki paragraf adımı)
    static let passageTakenCamera = "İnternet geldi. Paragrafın video ve fotoğrafı alındı. Bu paragraf hangi sorular için? Soru numaralarını söyleyip Tamam deyin."
    static let passageSavedOffline = "Paragraf çekildi ama internet gelmedi. Görüntüler telefonda saklandı; bağlantı onarılıyor, düzelince hangi sorulara ait olduğunu soracağım."
    static let recoveredAskTargetsCamera = "Bağlantı yeniden onarıldı. Paragrafın video ve fotoğrafı alındı. Hangi sorulara ait olduğunu söyleyip Tamam deyin."
    /// Kamera paragrafı çekemedi: neden ve sesle devam yolu (V3'teki gibi okunur)
    static func passageCameraFailed(_ failure: CameraFailure, down: Bool = false, minutes: Int = 5) -> String {
        return "\(failure.message)" + (down ? " " + cameraWatching(minutes: minutes) : "") + " Şimdilik ortak paragrafı okuyun, bitince Tamam deyin."
    }

    /// Kamera çekimi olmadı (internet geldi): neden ve sesle devam yolu
    static func cameraFailed(_ failure: CameraFailure, down: Bool = false, minutes: Int = 5) -> String {
        return "\(failure.message)" + (down ? " " + cameraWatching(minutes: minutes) : "") + readInstead
    }

    // MARK: Kameraya ulaşılamıyor: sesle devam, 5 dakikada bir yoklama
    /// Kameraya 5 denemede de ulaşılamadı: kamera sistemden çıkar, sesle devam edilir
    /// `minutes`: Ayarlar'daki kontrol aralığı
    static func cameraWatching(minutes: Int = 5) -> String {
        return "Kameraya beş denemede ulaşılamadı; sesle devam ediyoruz. Kamerayı \(minutes) dakikada bir kontrol edeceğim, düzelirse haber vereceğim."
    }
    static let cameraChecking = "Kamera kontrol ediliyor, lütfen bekleyin."
    static let cameraStillDown = "Kamera hâlâ kapalı, sesle devam ediyoruz."
    /// Kamera döndü: ne kadar süre ulaşılamadığı söylenir ("7 dakika 12 saniye"); sonraki sorudan başlayarak kamera sorusu yeniden sorulur
    static func cameraBack(seconds: Int) -> String {
        let minutes = seconds / 60
        let rest = seconds % 60
        var parts: [String] = []
        if minutes > 0 { parts.append("\(minutes) dakika") }
        if rest > 0 || minutes == 0 { parts.append("\(rest) saniye") }
        return "Kameraya \(parts.joined(separator: " ")) boyunca ulaşılamıyordu. Şu an itibarıyla düzeldi ve kamera kullanılabiliyor."
    }

    /// Kamera çekimi olmadı ve internet de gelmedi: neden; bağlantı onarılır
    static func cameraFailedOffline(_ failure: CameraFailure) -> String {
        return "\(failure.message) İnternet de gelmedi, bağlantı onarılıyor."
    }


    // MARK: Sınav bölümleri

    /// "birinci", "ikinci"… (rakam okunuşuna bırakılmaz); sözcüğü olmayan sıralar için "7."
    static func ordinal(_ n: Int) -> String {
        return TurkishOrdinal.word(n) ?? "\(n)."
    }

    /// "Birinci" (cümle başı)
    static func ordinalCapital(_ n: Int) -> String {
        let word = ordinal(n)
        return word.prefix(1).uppercased(with: Locale(identifier: "tr_TR")) + word.dropFirst()
    }

    /// Cevapsız numaralar kısa söylenir: ardışık dört ya da daha fazlası aralık olur ("5, 12 ve 31 ile 40 arası")
    static func compactList(_ numbers: [Int], limit: Int = 10) -> String {
        let sorted = Array(Set(numbers)).sorted()
        var parts: [String] = []
        var index = 0
        while index < sorted.count {
            var end = index
            while end + 1 < sorted.count, sorted[end + 1] == sorted[end] + 1 { end += 1 }
            if end - index >= 3 {
                parts.append("\(sorted[index]) ile \(sorted[end]) arası")
            } else {
                parts.append(contentsOf: sorted[index...end].map { String($0) })
            }
            index = end + 1
        }
        let shown = Array(parts.prefix(limit))
        var text: String
        if shown.count <= 1 {
            text = shown.first ?? ""
        } else {
            text = shown.dropLast().joined(separator: ", ") + " ve " + (shown.last ?? "")
        }
        if parts.count > shown.count { text += " ve devamı" }
        return text
    }

    /// Sınav başlarken / yeni bölüme geçilirken
    static func sectionStart(_ section: Int, questions: Int) -> String {
        return "\(ordinalCapital(section)) bölüme başlıyorum." + (questions > 0 ? " Bu bölümde \(questions) soru var." : "")
    }

    /// Önceki kayıttan devam edilirken ve "durum" denince: hangi bölümde olunduğu
    static func sectionHere(_ section: Int, questions: Int) -> String {
        return "Şu an \(ordinal(section)) bölümdesiniz." + (questions > 0 ? " Bu bölümde \(questions) soru var." : "")
    }

    static func readyAskContinueSection(section: Int, answers: Int, next: Int) -> String {
        return "Ben hazırım, sistem kontrol edildi ve problem yok. Önceki kayıtta \(ordinal(section)) bölümde \(answers) cevap var, sıradaki soru \(next). Önceki kayıttan devam mı, yeni sınav mı? Devam etmek için: önceki kayıttan devam et. Yeni sınav için: yeni sınavı sıfırdan başlat."
    }

    /// "Bölümü tamamla" ama sınavda bölüm yok
    static let noSections = "Bu sınavda bölüm tanımlı değil. Bölümleri Ayarlar ekranından açabilirsiniz."

    // "Bölümü tamamla" onayı (testi bitirme onayının bölüm biçimi)
    static let confirmSectionEnd = "Bölümü tamamlamak istiyor musunuz? Tamamlamak için evet, devam etmek için hayır deyin."
    static let confirmSectionEndAgain = "Cevap alamadım, ikinci defa soruyorum. Bölümü tamamlamak için evet, devam etmek için hayır deyin."
    static let confirmSectionHeldQuestion = "Okuduğunuz soru henüz gönderilmedi; tamamlarsanız gönderilmeyecek. Bölümü tamamlamak istiyor musunuz? Tamamlamak için evet, devam etmek için hayır deyin."
    static let confirmSectionHeldPassage = "Ortak paragraf henüz kaydedilmedi; tamamlarsanız kaydedilmeyecek. Bölümü tamamlamak istiyor musunuz? Tamamlamak için evet, devam etmek için hayır deyin."
    static let sectionEndCancelled = "Tamam, bölüm devam ediyor. Soruyu okuyabilirsiniz."
    static let sectionEndCancelledCamera = "Tamam, bölüm devam ediyor."

    /// Bölüm tamamlanırken cevapların okunması ve menü (Devam / Tekrar / Bitir)
    static func reviewStartSection(_ count: Int) -> String {
        return "\(count) cevap kaydedildi. Bölümü tamamlamadan önce cevaplar sırayla okunuyor."
    }
    static let reviewMenuSection = "Ne yapmak istersiniz? Bölümde kaldığınız yerden devam etmek için Devam, cevapları yeniden dinlemek için Tekrar, bölümü tamamlamak için Bitir deyin."

    /// Bölüm tamamlandı: kaç cevap kaydedildi ve (soru sayısı biliniyorsa) hangi sorular cevapsız
    static func sectionCompleted(_ section: Int, answers: Int, missing: [Int]) -> String {
        var text = "\(ordinalCapital(section)) bölüm tamamlandı."
        if answers > 0 { text += " \(answers) cevap kaydedildi." }
        if !missing.isEmpty { text += " Cevabı olmayan sorular: \(compactList(missing))." }
        return text
    }

    /// "Yeni bir bölüm ile devam etmek ister misiniz, yoksa testi tamamlayalım mı?"
    static func askNextSection(_ next: Int) -> String {
        return "Yeni bir bölüm ile devam etmek ister misiniz, yoksa testi tamamlayalım mı? \(ordinalCapital(next)) bölüme geçmek için evet, testi tamamlamak için hayır deyin."
    }
    static func askNextSectionAgain(_ next: Int) -> String {
        return "Cevap alamadım, ikinci defa soruyorum. \(ordinalCapital(next)) bölüme geçmek için evet, testi tamamlamak için hayır deyin."
    }
    static let nextSectionDefault = "Cevap alamadım. Yeni bölüme geçiyorum."
    static let allSectionsDone = "Bütün bölümler tamamlandı."

    /// Test bölümlü sınavda tamamlandı: bölüm başına cevap sayıları; bitirilen bölümde cevapsız soru varsa onlar
    static func testCompletedSections(_ counts: [Int], current: Int, missing: [Int]) -> String {
        let total = counts.reduce(0, +)
        guard total > 0 else { return "Test tamamlandı." }
        var parts: [String] = []
        for (index, count) in counts.enumerated() where count > 0 {
            parts.append("\(ordinal(index + 1)) bölümde \(count)")
        }
        var text = "Test tamamlandı. " + parts.joined(separator: ", ") + " cevap kaydedildi."
        if !missing.isEmpty { text += " \(ordinalCapital(current)) bölümde cevabı olmayan sorular: \(compactList(missing))." }
        return text
    }


    static func askNextSectionAfterRecovery(_ next: Int) -> String {
        return "Kesinti bitti. \(ordinalCapital(next)) bölüme geçmek için evet, testi tamamlamak için hayır deyin."
    }
    static let sectionFolderFailed = "Yeni bölümün klasörü açılamadı. Test tamamlanıyor."

    /// "Cevapsız soruları söyle" (bölümün soru sayısı biliniyorken)
    static func sectionMissing(_ numbers: [Int], questions: Int) -> String {
        guard !numbers.isEmpty else { return "Cevapsız soru yok. \(questions) sorunun hepsi cevaplandı." }
        return "Cevabı olmayan sorular: \(compactList(numbers))."
    }

}
