import SwiftUI

/// Kamera ayarları: her bölüm Ayarlar'da akordiyon başlığıdır (bkz. `AccordionSection`).
struct CameraSettingsSections: View {
    @EnvironmentObject private var camera: CameraSettings
    @EnvironmentObject private var tester: CameraTester
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Group {
            cameraSection
            videoSection
            photoSection
            guidanceSection
            powerSection
            testSection
            CaptureFolderSection()
        }
    }

    // MARK: Kamera

    private var cameraSection: some View {
        AccordionSection(id: "kamera", title: "Kamera") {
            TextField("Kamera adı (UID)", text: $camera.uid)
                .textInputAutocapitalization(.characters)
                .disableAutocorrection(true)
            TextField("Kamera IP (isteğe bağlı)", text: $camera.cameraIP)
                .keyboardType(.numbersAndPunctuation)
                .disableAutocorrection(true)
            SecureField("Kamera parolası", text: $camera.cameraPassword)
            Picker("Görüntü", selection: $camera.streamQuality) {
                Text("Yüksek 1920×1080").tag(1)
                Text("Düşük 640×360").tag(2)
            }
            Picker("Çekim akışı (deneme)", selection: $camera.streamOverride) {
                Text("Otomatik (şimdiki gibi)").tag(0)
                Text("Akış 1 – ana (1920×1080)").tag(1)
                Text("Akış 2 – alt (640×360)").tag(2)
                Text("Akış 3 – bilinmiyor, denenecek").tag(3)
            }
            HelpRow("Çekim akışı: “Otomatik” bırakırsanız hiçbir şey değişmez (toplu çekimde akış 1; eski tek soru çekiminde yukarıdaki Görüntü ayarı). 1, 2 ya da 3 seçerseniz HER çekim o akışla yapılır; “Görüntü” ayarı o zaman yok sayılır. Kameranın üç akışı var; akış 3'ün ne verdiği bilinmiyor. Hangi akışın gerçekte ne verdiği (boyut, saniyedeki kare, bitrate) her çekimin sonunda günlüğe “akış ölçümü” satırı olarak yazılır; Deneme çekimi ve Kamerayı dene satırlarında da görünür. Düşük çözünürlüklü akışlarda soru yazısı okunmayabilir: yalnız deneme içindir, deneme bitince “Otomatik”e dönün.")
            Picker("Kadraj yönü", selection: $camera.guidanceFrame) {
                Text("Yatay").tag(0)
                Text("Dikey (tam sayfa)").tag(1)
            }
            Picker("Görüntü yönü", selection: $camera.imageOrientation) {
                ForEach(CameraSettings.orientations(forFrame: camera.guidanceFrame), id: \.self) { o in
                    Text(o.title).tag(o)
                }
            }
            Toggle("Yazının yönünü kendiliğinden bul", isOn: $camera.autoOrientation)
            HelpRow("Kamera sayfaya alttan ya da yandan bakınca yazı yan ya da ters görünür. Açıkken yazı tanıma gerekirse yan ve ters yönleri de dener; yazı okunan yönde ölçülür, fotoğraflar PDF'e dik girer. Sesli yön cümleleri (sağa, sola, yukarı, aşağı) kameranın kendi duruşuna göre söylenir. Kapalıyken yalnız yukarıdaki Görüntü yönü geçerlidir. Cihazda doğrulanmadı.")
            HelpRow("Kadraj yönü: önizleme kutusu ve sesli yönlendirme bu seçime uyar. “Dikey”: kutu dikeydir (9:16) ve kamera görüntüsü 90° çevrilir, böylece kameranın gördüğünün tamamı kırpılmadan kutuya oturur. “Yatay”: kutu yataydır (16:9) ve görüntü olduğu gibi kullanılır (ters takılıysa 180°). Görüntü yönü: Dikey kadrajda “90° sağa” ya da “90° sola” (sayfa yan yatıyorsa öbürünü seçin), Yatay kadrajda “Normal” ya da “180°”. Seçtiğiniz yön önizlemeye, çekilen fotoğrafa, kaydedilen videoya ve sesli yönlendirmedeki sağ / sol / yukarı / aşağıya uygulanır. Fotoğraf kırpılmaz.")
            HelpRow("Kamera adı (UID) hazır yazılı gelir; başka bir kamera için silip yenisini yazabilirsiniz. IP boş bırakılırsa kamera kendiliğinden bulunur. Çekim sırasında telefon kameranın Wi-Fi ağına bağlıdır; çekim bitince program Wi-Fi'yi bırakıp hücresel veriyle Gemini'ye gönderir.")
        }
    }

    // MARK: Video

    private var videoSection: some View {
        AccordionSection(id: "video", title: "Video kaydı") {
            Stepper(value: $camera.pageVideoSeconds, in: VideoRecorder.pageSecondsRange) {
                Text("Çekim süresi: soru ya da paragraf başına \(camera.pageVideoSeconds) sn")
            }
            Toggle("Çekim sırasında sesli geri sayım", isOn: $camera.countdown)
            Toggle("Toplu çekim (bir oturumda birçok sayfa, süre sınırlı)", isOn: $camera.pageSeries)
            Group {
                Stepper(value: $camera.seriesSeconds, in: CameraSettings.seriesSecondsRange, step: CameraSettings.seriesSecondsStep) {
                    Text("Oturum süresi \(camera.seriesSeconds) sn (en çok \(camera.seriesSeconds * camera.sentPerSecond) kare)")
                }
                Stepper(value: $camera.sentPerSecond, in: CameraSettings.sentPerSecondRange) {
                    Text("Gemini'ye giden kare: saniyede \(camera.sentPerSecond)")
                }
                HelpRow("Gemini'ye giden kare (varsayılan saniyede 1; 1 ya da 2): serbest taramada çekim iki değerde de aynıdır, her yarım saniyenin en net karesi ölçülür. 1 seçiliyken her saniyenin iki adayından EN İYİSİ gönderilir; kamera o saniyede hızlı kaydıysa (iki kare sayfanın farklı yerini gösteriyorsa) ikisi de gönderilir ki arada şerit kaybolmasın (gerçek taramalarda saniyelerin yaklaşık beşte biri; 60 saniyede 70–75 fotoğraf, PDF yaklaşık %40 küçülür, yükleme kısalır). 2 seçiliyken ikisi de gönderilir (60 saniyede en çok 120 fotoğraf). Cevaplar eksik kalıyorsa 2'yi, yükleme uzun sürüyorsa 1'i seçin.")
            }
            Group {
                Toggle("Otomatik zamanlı başlatma", isOn: $camera.autoStart)
                if camera.autoStart {
                    Toggle("Kamera açılış saati kullan", isOn: $camera.autoOpenEnabled)
                    if camera.autoOpenEnabled {
                        DatePicker("Kamera açılış saati", selection: Binding(get: { camera.autoOpenTime }, set: { camera.autoOpenTime = $0 }),
                                   displayedComponents: .hourAndMinute)
                    }
                    Toggle("En geç başlama saati kullan", isOn: $camera.autoLatestEnabled)
                    if camera.autoLatestEnabled {
                        DatePicker("En geç başlama saati", selection: Binding(get: { camera.autoLatestTime }, set: { camera.autoLatestTime = $0 }),
                                   displayedComponents: .hourAndMinute)
                    }
                    Stepper(value: $camera.autoFirstNumber, in: AutoStart.firstNumberRange) {
                        Text("Başlangıç sorusu: \(camera.autoFirstNumber). soru")
                    }
                    if settings.sectionPlan.isEmpty {
                        Stepper(value: $camera.autoQuestionCount, in: AutoStart.questionCountRange, step: 5) {
                            Text(camera.autoQuestionCount > 0 ? "Sınavın soru sayısı: \(camera.autoQuestionCount)" : "Sınavın soru sayısı: belirtilmedi")
                        }
                    } else {
                        // Bölümlü sınav: soru sayısı Ayarlar > Sınav bölümleri'nden alınır (her bölüm 1'den numaralanır); buradaki sayı kullanılmaz
                        Text(AutoStart.sectionSummary(settings.sectionPlan))
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
                HelpRow("Soru sayısı, eksik sorular ve bölümler: sınavın soru sayısı girilmişse program sona gelindiğini bilir. Hiçbir soruyu okutmaya zorlamaz: bir taramada okunamayan soru olursa yalnız hatırlatır (“Eksik sorular: 7 ve 12”), sıradaki yeni soruyu ister ve siz istediğiniz soruyu istediğiniz sırayla gösterebilirsiniz; cevabı olmayan herhangi bir soru kamerada görülünce tarama başlar ve her cevap kendi numarasına kaydedilir. Eksik bir soruyu sonradan okutursanız “tamamlandı” der. Son soru cevaplandığında eksik kalan varsa eksikleri söyler ve okutmanız için 2 dakika verir; gösterdiğiniz soru taranır ve süre yeniden başlar, göstermezseniz süre dolunca kendiliğinden tamamlar (sesli komut gerekmez). Ayarlar > Sınav bölümleri açıksa soru sayısı oradan alınır ve her bölüm 1'den numaralanır: bölüm tamamlanınca program o bölümün cevaplarını okur, “İkinci bölüme başlıyorum” der ve yeni bölümün 1. sorusunun kameraya gösterilmesini bekler; son bölüm bitince sınav kapanır. Yeni bölüm duyurulmadan sonraki bölümün sayfalarını göstermeyin (numaralar aynı olduğu için önceki bölüme yazılır).")
                HelpRow("Otomatik zamanlı başlatma (varsayılan AÇIK; toplu çekim açıkken geçerlidir): “Başlat”a basınca program hazır bekler, kameraya bağlanmaz. Kamera açılış saatinde kamera açılır ve kulaklıktan “Kameranın başlaması için lütfen 1. soruyu okutunuz” denir (saat kullanılmıyorsa kamera hemen açılır). İlk tarama şu üç yoldan hangisi önce gelirse onunla başlar, ötekiler iptal olur: (1) kamera başlangıç sorusunu görür (satır başında numara, ardında soru metni, altında en az iki şık): “1. soru görüldü” denir, beşten geri sayılır; soru bu sırada kadrajda kalmalıdır, kaybolursa süre başlamaz; (2) en geç başlama saati gelir: “1. soru okutulmadı. Kayıt 15 saniye sonra kendiliğinden başlayacak” denir, on beşten geri sayılır; (3) “Başla” ya da “Başlat” dersiniz (saatlerden bağımsız, her an). Karede soru görünüp numarası 20 saniye okunamazsa program bunu söyleyip yine başlar. Bir kez tetiklendikten sonra taramalar sırayla sürer: her iki sayfalık taramanın cevapları okununca kamera kendiliğinden yeniden açılır, “Yeni iki sayfalık tarama için N. soruyu kameraya gösterin. Soru görülünce, en geç 45 saniye sonra başlar.” denir (N: cevabı alınmamış en küçük numara). İlk 10 saniye beklenir; sonra N. soru (ya da cevabı alınmamış daha ilerideki bir soru) kamerada görülünce “N. soru görüldü” denir, beşten geri sayılır ve tarama başlar. Soru görülmese de 45. saniyede geri sayımla başlanır; bu arada “Başla” derseniz beklemeden başlar. Program hiçbir adımda sesli komut istemez. Art arda 10 taramada (sınavın soru sayısı girilmişse 20 taramada) hiç soru bulunamazsa cevaplar baştan okunur ve sınav kapanır. Kapanan sınav bir sonraki “Başlat”ta kaldığı yerden sürer: durumu kısaca bildirilir ve tarama geri sayımla başlar. Baştan başlamak için ana ekrandaki “Yeni sınav başlat” düğmesini kullanın; soru sayısına ulaşılıp tamamlanan sınavdan sonra “Başlat” da yeni sınav açar. Sınavın soru sayısı girilmişse (5'er artar; 0: belirtilmedi) o sayıya ulaşılınca yeni tarama istenmez: bütün cevaplar baştan, yalnız soru numarası ve şehir kodlu şıkla (doğru cevabın metni okunmadan), aralarında 1 saniye boşlukla okunur ve sınav kapanır. Bölümlü sınavda bölüm sonlarında cevaplar baştan okunmaz (kulaklığın şarjı için): kaç cevap alındığı söylenir ve sonraki bölüme geçilir; okuma yalnız sınavın tamamı bitince yapılır. Saat gelene kadar program ekranda açık kalmalıdır. Kapatırsanız eski düzen geçerlidir: her tarama “Başla” komutuyla başlar. Cihazda denenmedi.")
            }
            HelpRow("Toplu çekim (varsayılan AÇIK): Kamera “Başla”dan SONRA açılır: açılışta kameraya bağlanılmaz, talimat beklenirken kamera kapalıdır ve internet açıktır; program “Kamera oturumu için talimatınızı bekliyorum. Başla deyince geri sayımla başlayacak; süreniz N saniye” der. “Başla” deyince “Kamera açılıyor” der, kameraya geçer (hücresel kapanır; uçak modu kulaklığı düşürür, aşağıdaki Bluetooth kestirmesi geri getirir), görüntü gelince “Hazır olun” der, beşten bire sayar, sonra “Başladı” der ve süre başlar; kameraya geçiş 20–35 sn sürebilir. Toplu çekimde sesli konumlandırma AÇIKSA çekim SERBEST TARAMADIR (varsayılan 60 sn, hedef 2 sayfa; 30–180 sn ayarlanır): program komut vermez, yalnız her 10 saniyede geçen süreyi söyler (“10 saniye”, “20 saniye”…). Kamerayı sayfaya yakın tutup yavaşça gezdirin; sayfanın tamamını sığdırmaya çalışmayın (uzaklaşınca yazı okunmaz). Tarama boyunca saniyede 2 kare alınır (her yarım saniyenin en net karesi; 60 sn'de en çok 120). Bozuk (bloklaşmış) ve bulanık kareler, aynı 10 saniyede sağlam kare varsa gönderilmez; yazısı okunan kare, kamera oynasa da bulanık sayılmaz. Kameradan 3 sn görüntü gelmezse program “Kameradan görüntü gelmiyor, bekleyin” der ve süreyi bekletir. Kareler çekildikleri zaman aralığının etiketiyle Gemini'ye gider; Gemini örtüşen kareleri birleştirir. Konumlandırma KAPALIYSA çekim sessizdir: sayfa sayısı ya da sayfa başına süre yoktur, sayfaları istediğiniz hızda gösterirsiniz, kamera her saniyenin en net karesini saklar. Bütün oturumun fotoğrafları TEK PDF olur ve tek seferde Gemini'ye gider (16 MB'ı aşarsa fotoğraflar biraz daha düşük kaliteyle yeniden sıkıştırılır; yükleme ve okuma birkaç dakika sürebilir). Süre dolunca kamera kapanır, kestirme hücreseli açar; Gemini görüntülerdeki BÜTÜN soru ve paragraf sorularını cevaplar, cevaplar soru numarası, şık sözcüğü ve doğru şıkkın metniyle sırayla okunur, her cevap arasında 2 sn boşluk olur. Sonra program yeniden talimat bekler; kamera bir sonraki “Başla”ya kadar kapalı kalır. “Başla” denmezse süre kendiliğinden başlamaz. “Kameraya geç” kestirmesi (uçak modu) kulaklığı düşürür; program hemen ardından “Bluetooth yenile” kestirmesini çalıştırıp kulaklığı geri getirir (Ayarlar > Kestirmeler'de dolu olmalıdır). Toplu çekimde video gönderilmez. Kapatırsanız her çekim tek bir sorudur (eski düzen).")
            Toggle("Videoyu da Gemini'ye gönder", isOn: $camera.videoToGemini)
            Toggle("Videoyu yüksek çözünürlükle oku", isOn: $camera.videoHighRes)
            TextField("Gemini'ye ek talimat (isteğe bağlı)", text: $camera.videoQuestion)
            HelpRow("Çekim süresi (varsayılan 10 sn, 2–15): kamera her soru ya da paragraf için bu kadar çeker. Her saniyenin en net karesi bir fotoğraf olur (10 sn = 10 fotoğraf); fotoğraflar tek PDF'e dizilir ve aynı sürenin küçük bir videosuyla birlikte Gemini'ye gider. Video H.264 / MP4, ses yok, saniyede 2 kare, yaklaşık 1,2 Mbit/sn: 10 sn ≈ 1,5 MB; her cihazda açılır. Çekim başlamadan önce program “10 saniye boyunca çekim yapabilirsiniz. Başlıyorum.” der, sonra çekim sessiz sürer (ekranı ya da kâğıdı bu sürede kameranın önünde gezdirin). “Çekim sırasında sesli geri sayım” açılırsa ayrıca 10, 9, 8 … 1 diye sayar; varsayılan KAPALI, çünkü sürekli konuşma kulaklık (Bluetooth) trafiği yaratır ve kamera bağlantısını bozabilir. Sesle konumlandırma açıksa çekimden önce konum beklenir; kapalıysa başlangıç cümlesi hemen söylenir. PDF ve video birlikte satır içi gider; toplamı 14 MB'ı aşarsa yalnız PDF gönderilir. “Videoyu da gönder” kapalıyken yalnız PDF gider. “Yüksek çözünürlük” küçük yazı için önerilir. Ek talimat, programın kendi talimatının sonuna eklenir (programın talimatı kadrajdaki yarım görünen komşu soruların yok sayılmasını da içerir). Değişiklik bir sonraki çekimden itibaren geçerlidir.")
        }
    }

    // MARK: Fotoğraf

    private var photoSection: some View {
        AccordionSection(id: "foto", title: "Fotoğraf") {
            Picker("İyileştirme", selection: $camera.enhancement) {
                Text("Kapalı").tag(0)
                Text("Hafif").tag(1)
                Text("Güçlü").tag(2)
            }
            .pickerStyle(.segmented)
            Toggle("Birkaç net kareyi birleştir", isOn: $camera.multiFrame)
            Toggle("Yalnız belge çek (belge değilse çekme)", isOn: $camera.documentOnly)
            Toggle("Belgeyi otomatik düzelt ve kırp (deneysel)", isOn: $camera.deskew)
            Picker("Tarih/saat yazısı", selection: $camera.timestampMode) {
                Text("Bulanıklaştır (okunmaz)").tag(TimestampMode.blur)
                Text("Kes (üst şeridi at)").tag(TimestampMode.crop)
                Text("Olduğu gibi bırak").tag(TimestampMode.keep)
            }
            Picker("Büyütme", selection: $camera.upscale) {
                Text("1×").tag(1.0)
                Text("1,5×").tag(1.5)
                Text("2×").tag(2.0)
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading) {
                Text("JPEG kalitesi: %\(Int((camera.jpegQuality * 100).rounded()))")
                Slider(value: $camera.jpegQuality, in: 0.7...1.0, step: 0.01)
            }
            Stepper(value: $camera.burstBefore, in: 0...1.5, step: 0.1) {
                Text(String(format: "Seri çekim: öncesi %.1f sn", camera.burstBefore))
            }
            Stepper(value: $camera.burstAfter, in: 0.2...2.0, step: 0.1) {
                Text(String(format: "Seri çekim: sonrası %.1f sn", camera.burstAfter))
            }
            HelpRow("“Yalnız belge çek” açıkken kadrajda kâğıt ve üzerinde yazı yoksa (el, yüz, boş masa, duvar, çizgili desen) fotoğraf çekilmez; program sayfa kadraja alınamadığını söyler ve soruyu sesle okumaya geçer. Belge hiç çekilmiyorsa ya da bu kontrol rahatsız ederse kapatın. Belge taraması için: İyileştirme Hafif, kalite %92 ve üzeri, Yüksek 1920×1080 görüntü önerilir. Büyütme ayrıntı eklemez, yalnızca yazıyı daha rahat okutur. Kamera tarih/saati görüntünün içine işler, silinemez: Bulanıklaştır yalnızca sağ üstteki tarih yazısının kutusunu okunmaz yapar, Kes ise üstteki şeridi atar (fotoğraf biraz kısalır).")
        }
    }

    // MARK: Sesli konumlandırma

    private var guidanceSection: some View {
        AccordionSection(id: "konumlandirma", title: "Sesli konumlandırma") {
            Toggle("Sesle konumlandır", isOn: $camera.guidanceEnabled)
            Toggle("Toplu çekimde süre anonsu ve sayfa denetimi (serbest tarama)", isOn: $camera.seriesGuidance)
            HelpRow("Açıkken (varsayılan) toplu çekim ve deneme çekimi SERBEST TARAMADIR: program yön ya da bölüm komutu vermez, kadraj aramaz; yalnız her 10 saniyede geçen süreyi söyler. Her 30 saniyenin (bir sayfalık tarama) sonunda o sayfanın görüntülerine bakar: iyiyse “Birinci sayfa tamam. Sonraki sayfaya geçin.” der; kötüyse nedenini ADIYLA ve çaresiyle söyler ve o sayfa için 30 saniye daha verir (sayfa başına bir kez). Nedenler ayrı ayrı söylenir: blok bozulması (“Görüntüde blok bozulmaları var. Kamerayı her yerde bir iki saniye sabit tutun.”), hareket bulanıklığı (“daha yavaş kaydırın”), netlik (“mesafeyi değiştirin” ya da “çok yakın, uzaklaştırın”), ışık parlaması, kadrajda yazı olmaması. Sayfa okunduysa ama kadraj düzeltilebiliyorsa o da söylenir: “Yazı sol kenarda kesiliyor. Kamerayı biraz sola kaydırın.”, “Yazı kadraja sığmıyor… uzaklaştırın.”, “Sayfa eğik görünüyor… kamerayı saat yönünün tersine biraz çevirin.” Otomatik başlatmada beklenen soru görülmüyorsa nedeni de söylenir (örneğin “Şıklar görünüyor ama sorunun başı kadrajın üstünde kalıyor. Kamerayı biraz yukarı kaydırın.”). Kötü görüntüler saklanmaz; yalnız iyi görüntüler PDF olur ve internet gelince Gemini'ye gider. Kapalıyken çekim tümüyle sessizdir ve program her yarım saniyenin en net karesini kendi seçer (eski düzen). Sesli komut: “toplu çekimde konumlandırmayı aç / kapat”.")
            Group {
                Toggle("Büyük PDF'i dosya olarak yükle (kareler sıkıştırılmaz)", isOn: $camera.largeUpload)
                HelpRow("Açıkken (varsayılan) toplu çekimin kareleri sıkıştırılmadan PDF olur (45 MB'a kadar; Gemini'nin PDF sınırı 50 MB'tır). 3 MB'ı aşan PDF önce Gemini'ye DOSYA olarak bir kez yüklenir, isteğe yalnız adresi girer: model yoğun olup sıradaki modele geçilse de dosya yeniden gönderilmez. Bu yolda modeller her zaman Ayarlar'daki sırayla (en güçlüsü önce) denenir ve her birine 150 sn verilir; süre yüklemeye gitmediği için güçlü model yetişebilir. Yükleme hücresel veriyle birkaç dakika sürebilir ve veri harcar (40 MB'a kadar). Yükleme başarısız olursa PDF eski yoldan, isteğin içinde gider. Kapalıyken eski düzen geçerlidir: PDF 16 MB'ı aşarsa kareler daha düşük kaliteyle yeniden sıkıştırılır. Cihazda denenmedi; sorun çıkarsa kapatın.")
                Toggle("Güçlü yazı okuma (serbest taramada)", isOn: $camera.accurateReading)
                HelpRow("Açıkken (varsayılan) serbest taramada telefon kareleri Apple'ın güçlü (yavaş) yazı okuma kipiyle okur: soru numaraları daha doğru çıkar. Sayfa denetiminde görülen sorular söylenir (“Görülen sorular: 10 ile 14 arası”); eksik numara yüzünden yeniden tarama istenmez. Soru bütünlüğü de bu okumadan çıkarılır: bir soru en az iki karede numarası, kökü ve şıklarıyla görülmüşse şıklarının hepsinin tarandığına bakılır; son şıkları hiçbir karede görülmeyen ya da her karede kadrajın kenarında kesik kalan soru, cevabı okunduktan sonra söylenir (“Taramada tam görünmeyen soru: 48. Cevabı kesin olmayabilir”). Şüphede hiçbir şey söylenmez. Telefon saniyede iki kareye yetişemezse o oturumda kendiliğinden hızlı okumaya dönülür (günlüğe yazılır); hızlı okumada ve bu ayar kapalıyken soru bütünlüğüne bakılmaz. Isınma ya da yavaşlama olursa kapatın.")
                Toggle("Hareket takibi (serbest taramada)", isOn: $camera.motionTracking)
                HelpRow("Açıkken (varsayılan) telefon ardışık kareleri birbirine hizalayıp kameranın ne hızla ve ne kadar kaydığını ölçer. Bu sürümde yalnız danışmandır: sayfa okunamadıysa ve kamera hızlı kaydırıldıysa bunu söyler (“kamera hızlı kaydırıldı, daha yavaş tarayın”); kamera 30 saniye boyunca aynı yerde kaldıysa “Kamera az kaydırıldı; sayfanın tamamı görünmemiş olabilir” der. Hiçbir kareyi elemez, hiçbir sayfayı kendi başına kötü saymaz; ölçümler günlüğe yazılır ve eşikler ilk çekimlere göre ayarlanacaktır. Cihazda denenmedi; yavaşlama olursa kapatın.")
                Toggle("Benzer ve bozuk kareleri azalt (serbest taramada)", isOn: $camera.thinFrames)
                HelpRow("Açıkken (varsayılan) taramanın sonunda iki tür kare Gemini'ye gönderilmez: (1) yarı bozuk (bloklaşmış) olup içeriği hemen önceki ya da sonraki temiz karede zaten bulunan kareler, (2) art arda gelen aynı içerikli karelerden en iyi ikisinin dışındakiler, (3) çok bulanık olup gösterdiği soru daha net karelerde de görülen kareler. Sınırlı bir ayıklamadır: yeni bir şık ya da soru numarası gösteren, yazısı az okunmuş ya da yakınında temiz karesi olmayan kareye dokunulmaz. PDF küçülür, yükleme kısalır. Cevaplar kötüleşirse kapatın; günlükte “kare azaltma” satırı kaç karenin gönderilmediğini yazar. Saniyede kaç karenin gideceği ayrı bir ayardır (“Gemini'ye giden kare”); bu azaltma ondan sonra uygulanır.")
            }
            Toggle("Uyarıları sesli söyle", isOn: $camera.guidanceVoice)
            Toggle("Kamera ve gönderim durumunu da söyle", isOn: $camera.statusNotices)
            Picker("Netlik isteği", selection: $camera.guidanceSharpness) {
                Text("Gevşek").tag(0)
                Text("Normal").tag(1)
                Text("Sıkı").tag(2)
            }
            Toggle("Parlama uyarısı", isOn: $camera.guidanceGlare)
            Toggle("Kadrajı tarif et", isOn: $camera.guidanceDescribe)
            Toggle("Sayfa kenarını da algıla", isOn: $camera.guidancePageEdges)
                .disabled(!camera.guidanceDescribe)
            HelpRow("Çekim her zaman kendiliğinden yapılır; bölüm sorulmaz, kadrajın ortasındaki bölüm hedeflenir. Video sırasında tarif verilmez (video, sayfa durulduktan sonra kısa süre kaydedilir). “Sesle konumlandır” kapalıysa program konumlandırma yapmadan bağlanır bağlanmaz çeker.")
            HelpRow("Program sayfayı ölçer ve “biraz sağa”, “yukarı”, “uzaklaş”, “yaklaş” gibi sesli yönlendirir; konum uygun olunca birkaç kareyi seri çekip en netini alır. Konumlandırma kısa tutulur: sorulan soru kadraja sığıyorsa hemen çekilir; kenarlarda yarım görünen komşu sorular sorun sayılmaz ve “soru bölünüyor” gibi uyarı verilmez (Gemini'ye de bu yarım soruların yok sayılması bildirilir). “Kadrajı tarif et” açıkken program kadrajda ne olduğunu da söyler (varsayılan kapalı). Yönlendirme sağa / sola / yukarı / aşağı için “azıcık, biraz, epey” der, doğru yöne gidip gitmediğinizi söyler ve konum düzelince “Tamam” der. Sayfada parlama (doymuş beyaz leke) görürse en çok iki kez uyarır, sonra yine de çeker. “Kamera ve gönderim durumunu da söyle” açıkken kamera koptu / geri geldi, gönderim başladı / bitti gibi haberler kısaca söylenir. Telefonda denenmemiş özellikler: sayfa kenarı algılama ve parlama kontrolü; rahatsız ederse kapatın.")
        }
    }

    // MARK: Pil ve ısınma

    private var powerSection: some View {
        AccordionSection(id: "pil", title: "Pil ve ısınma") {
            Toggle("Canlı önizlemeyi kapat", isOn: $camera.previewOff)
            Toggle("Son fotoğrafı ana ekranda gösterme", isOn: $camera.lastShotOff)
            HelpRow("Açıkken ana ekranda “Son fotoğraf” kartı çıkmaz ve son çekimin küçük resmi bellekte tutulmaz (başkası ekrana bakıyorsa sınav sorusu görünmesin diye). Çekim ve gönderim aynen çalışır; “Kamerayı dene” küçük resmi bundan etkilenmez.")
            HelpRow("Önizleme kapalıyken ekrana video çizilmez ve kareler seyreltilerek incelenir; fotoğraf çekme ve video kaydı aynen çalışır. Kamera kadrajını önce önizlemeyle ayarlayın. Ekran parlaklığını azaltmak için “Telefon sesi ve ekran” bölümündeki ayarı kullanın. Kamera yayını, Wi-Fi ve mikrofon yine çalıştığı için pil ve ısınma tamamen sıfırlanmaz.")
        }
    }

    // MARK: Kamerayı dene

    private var testSection: some View {
        AccordionSection(id: "deneme", title: "Kamerayı dene (sınavdan önce)") {
            Button(tester.stopping ? "Durduruluyor…" : (tester.running ? "Durdur" : "Kamerayı dene")) {
                if tester.running {
                    tester.stop()
                } else {
                    Task { await tester.run() }
                }
            }
            .disabled(tester.stopping)
            Button("Akış denemesi (1, 2, 3 ölç)") {
                Task { await tester.runStreamSurvey() }
            }
            .disabled(tester.running)
            // Ana ekrandaki "Deneme çekimi"nin satırları orada gösterilir; burada yalnız bu sınamanın satırları
            ForEach(Array((tester.showsTrial ? [] : tester.lines).enumerated()), id: \.offset) { _, line in
                Text(line).font(.footnote).fixedSize(horizontal: false, vertical: true)
            }
            if !tester.showsTrial, let data = tester.lastPhoto, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 180)
                    .accessibilityLabel("Deneme çekiminin fotoğrafı")
            }
            HelpRow("Sınavdaki adımları sırayla yürütür: “Kameraya geç” kestirmesi, kameraya bağlanıp bir çekim (hiçbir yere gönderilmez, silinir), “Hücresele geç” kestirmesi ve internetin gelmesi. Kamera ilk kez açılırken iOS “yerel ağ” izni sorar: sınavda bu kutuyla uğraşmamak için sınavdan önce bir kez deneyip “İzin ver”e basın. Kestirmelerin Wi-Fi ile hücreseli gerçekten değiştirip değiştirmediği ve kameranın ağına kendiliğinden bağlanıp bağlanmadığı da burada görülür. Kamerayı çalıştırın ve bir sayfayı kadraja tutun; sınama en çok bir buçuk dakika sürer. Çekilen deneme fotoğrafı altta küçük resim olarak görünür (kadraj ve netlik gözle denetlenir; fotoğraf hiçbir yere gönderilmez).")
            HelpRow("Akış denemesi: “Kameraya geç” kestirmesinden sonra kameranın 1, 2 ve 3 numaralı akışlarını sırayla açar ve her birini yaklaşık 8 sn ölçer: gerçek görüntü boyutu, saniyedeki kare sayısı ve bitrate. İlk bağlantıda kameranın yalnız okuma bilgi komutlarını da sorgular (pozlama bilgisi dahil) ve cevapları ekrana ile günlüğe yazar. Kameranın hiçbir ayarını değiştirmez, hiçbir şey kaydetmez ya da göndermez. Bir akış açılmazsa “görüntü gelmedi” yazar. Sonra “Hücresele geç” kestirmesiyle internete döner; yaklaşık 1–2 dakika sürer.")
        }
    }
}
