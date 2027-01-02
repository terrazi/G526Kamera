import SwiftUI

/// Ayarlar: bölümler akordiyon gibidir; başlığa dokununca içeriği açılır, aynı anda tek bölüm açık kalır.
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var camera: CameraSettings
    @EnvironmentObject private var model: SettingsViewModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var accordion: AccordionState

    /// `initiallyOpen`: hangi bölümün açık başlayacağı (ekran görüntüleri için); normalde hepsi kapalı açılır
    init(initiallyOpen: String? = nil) {
        _accordion = StateObject(wrappedValue: AccordionState(open: initiallyOpen))
    }

    var body: some View {
        NavigationView {
            Form {
                startSection
                geminiSection
                explanationSection
                geminiProfilesSection
                sectionsSection
                folderSection
                CleanupSection()
                readingSection
                replaySection
                voiceScreenSection
                shortcutsSection
                Group {
                    CameraSettingsSections()
                    Section {
                        NavigationLink(destination: DiagnosticsView()) { Text("Tanı ve günlük") }
                        Text(BuildInfo.version).font(.footnote).foregroundColor(.secondary)
                    }
                }
            }
            .environmentObject(accordion)
            .navigationTitle("Ayarlar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Bitti") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: Başlama saati

    private var startSection: some View {
        AccordionSection(id: "baslama", title: "Başlama saati") {
            Toggle("Zamanlı başlatma", isOn: $settings.startEnabled)
            DatePicker("Saat", selection: $settings.startTime, displayedComponents: .hourAndMinute)
                .disabled(!settings.startEnabled)
            Picker("Zamanlama gelince açılacak bölüm", selection: $settings.scheduledSection) {
                ForEach(ScheduledSection.allCases, id: \.self) { section in
                    Text(section.title).tag(section)
                }
            }
            HelpRow("Zamanlama gelince açılacak bölüm: “Sınav” (varsayılan) çoktan seçmeli sınavı başlatır. “Yaka mikrofonuyla açıklama” seçiliyse saat gelince (Kestirmeler'in açtığı seslikontrol://basla, uygulama içi saat ya da bildirim) program kendiliğinden Lightning girişine takılı kablosuz mikrofondan soruyu beklemeye geçer; Geniş açıklama'daki “yaka mikrofonuyla da sorabileyim” anahtarı kapalı olsa da çalışır. Soruyu okuyup “tamam”, “tamamlandı”, “bu kadar”, “bitti”, “cevap ver” ya da “açıkla” deyin: soru Gemini'ye gider, açıklama okunur, “Yeni soru bekleniyor. Dört, üç, iki, bir” denip yeni soru beklenir. Sorular bitince “hepsi bitti”, “hepsi tamamlandı” ya da “hepsi bu kadardı” deyin.")
            HelpRow("iOS bir uygulamanın kendi kendine uyanmasına izin vermez. Asıl yol: Kestirmeler > Otomasyon > Günün Saati > “URL’yi aç”: seslikontrol://basla (Hemen çalıştır). Uygulama açıksa bu saat de başlatır; ayrıca saat gelince sessiz bir bildirim çıkar, dokununca başlar. Telefon açık ve kilitsiz olmalı.")
            HelpRow("Kapanırsa yeniden açılma: Kestirmeler > Otomasyon > Uygulama > Sesli Kontrol-Mikrofonlu > Kapatıldı > Panoyu Al, Eğer pano “SESLIKONTROL-” içeriyorsa kestirmeyi durdur, değilse URL’yi aç: seslikontrol://yeniden (Hemen çalıştır). Uygulama oturum sürerken kapanırsa açılınca kaldığı yerden sürer. Not: yukarı kaydırarak kapatınca yeniden açılma evde denendi ve çalıştı; iOS bunu belgelemediği için her sürümde garanti değildir. Açılmazsa elle açtığınızda oturum kaldığı yerden sürer; günlükteki “pano işareti” satırı otomasyonu neyin engellediğini gösterir. Kapanma yalnız “Programı kapat” düğmesiyle serbesttir: uygulama panoya “SESLIKONTROL-” işaretini yalnız o düğmede ve onarım için Kestirmeler’e bilerek geçerken yazar, otomasyon o zaman açmaz. Oturum yokken ve “Testi Bitir”den sonra da dahil başka her kapanma ya da uygulamadan çıkış otomasyonla geri açılır (yeni oturum başlamaz). Başka uygulama kullanmak için önce ana ekrandaki “Programı kapat” düğmesine 3 saniye basılı tutun.")
            Toggle("Pano işaretini kullan (eski otomasyon)", isOn: $settings.clipboardMarker)
            HelpRow("Panoya dokunmayan yeni otomasyon (önerilir): Kestirmeler > Otomasyon > Uygulama > Sesli Kontrol-Mikrofonlu > Kapatıldı > Hemen çalıştır. Eylemler: (1) “Sesli Kontrol-Mikrofonlu” uygulamasının “Yeniden açılsın mı” eylemi; (2) Eğer: sonuç doğruysa (Evet) > URL’yi aç: seslikontrol://yeniden. Bu otomasyonu kurduktan ve çalıştığını gördükten sonra bu anahtarı KAPATIN: program panoya artık hiçbir şey yazmaz, kopyaladığınız metin yerinde kalır. Anahtar açıkken eski düzen sürer (program panoya “SESLIKONTROL-…” işareti yazar, eski otomasyon panoya bakar).")
            Toggle("Kapanma engeli (yalnız “Programı kapat” ile kapanır)", isOn: $settings.closeGuard)
            HelpRow("Kapanma engeli: açıkken (varsayılan) program yalnız ana ekrandaki “Programı kapat” düğmesiyle kapanır; kaydırarak ya da başka yolla kapanırsa yukarıdaki otomasyon onu geri açar. Kapalıyken program panoya “SESLIKONTROL-KAPALI” işaretini hep yerinde tutar (açılışta, ayarı kapatınca, uygulamadan her çıkışta), otomasyon hiçbir kapanmada geri açmaz: kapanma serbest olur. Bedeli: kapalıyken uygulamadan çıkarken panodaki başka bir metin işaretle değişir (kopyaladığınız günlük hariç, o korunur). Otomasyonu hiç kurmadıysanız bu ayar bir şey değiştirmez.")
        }
    }

    // MARK: Gemini

    private var geminiSection: some View {
        AccordionSection(id: "gemini", title: "Gemini") {
            Toggle("Cevabı Gemini sesiyle oku", isOn: $settings.geminiVoice)
            HelpRow("Gemini sesi açıkken cevap internet varken üretilip kaydedilir, tekrar internetsiz çalışır; olmazsa telefonun sesi kullanılır.")
            Toggle("Çözüm kurallarını gönder", isOn: $settings.solveRules)
            HelpRow("Çözüm kuralları: açıkken (varsayılan) program her istekte Gemini'ye ayrıntılı çözüm kuralları da gönderir (genel dikkat, sayısal, Türkçe ve sözel, İngilizce, açıköğretim alan dersleri). Cevap biçimini değiştirmez ve cevabı geciktirmez. Kapalıyken istek önceki sürümdeki gibi gider.")
            Group {
                Toggle("Yüksek düşünme düzeyi (cevap gecikebilir)", isOn: $settings.deepThinking)
                HelpRow("Yüksek düşünme düzeyi: varsayılan KAPALI. Açıkken sayfa taramasında Gemini'den en yüksek düşünme düzeyi istenir ve model başına bekleme 240 saniyeye çıkar. Kamera taramasında tek istekte onlarca kare gittiği için Gemini bu sürede cevaplayamayabilir; denemede cevap gelmediği görüldü. Cevap gelmezse kapatın.")
                Toggle("En iyi model denetçi olsun (çift ücret)", isOn: $settings.auditBestModel)
                HelpRow("Model düzeni: tarama önce EN SON CEVAP VEREN modele gider (cevap vermeyen modeller boşa beklenmez); o cevap vermezse sıradaki modele geçilir. “En iyi model denetçi olsun” açıkken (varsayılan) tarama aynı anda listenin üst sırasındaki en iyi modele de gider: hızlı modelin cevabı beklemeden okunur, en iyi modelin cevabı sonradan gelirse karşılaştırılır; aynıysa “doğruladı” denir, farklı cevaplar söylenir ve düzeltilip yeniden okunur. Denetçi yeni tarama gönderilene kadar (en çok 6 dakika) beklenir. Açıkken her tarama iki kez ücretlenir; bir model kota sınırına takılırsa denetçi 5 dakika kapanır. PDF bir kez yüklenir.")
            }
            Toggle("Soruları verilen kaynaklara göre cevapla", isOn: $settings.useSources)
            if settings.useSources {
                ForEach(model.sourceLines, id: \.self) { line in
                    Text(line).font(.footnote).foregroundColor(.secondary)
                }
                Button(model.sourceBusy ? "Senkronize ediliyor…" : "Dosyaları senkronize et") { model.syncSources() }
                    .disabled(model.sourceBusy)
                if !model.sourceProgress.isEmpty {
                    Text(model.sourceProgress).font(.footnote)
                }
                ForEach(model.sourceReport, id: \.self) { line in
                    Text(line).font(.footnote)
                }
            }
            HelpRow("Soruları verilen kaynaklara göre cevapla: kapalıyken (varsayılan) program eskisi gibi çalışır. Açıkken kayıt klasörünüzün içinde “\(SourceRules.folderName)” adlı bir klasör açılır; ders kitaplarınızı (PDF, Word .docx ya da metin; dosya başına en çok 100 MB, sayfa sınırı yok) Dosyalar uygulamasından bu klasöre koyun, sonra “Dosyaları senkronize et”e basın. Program klasörün son hâlini Gemini'deki kaynak deponuza işler: yeni ya da değişen dosya yüklenir, klasörden sildiğiniz dosya depodan da silinir, depoda eksilen dosya yeniden yüklenir; değişmemiş dosya yeniden gönderilmez. Bitince rapor yazar (kaç dosya, ne kadar boyut). Kitapları değiştirmek için eskileri klasörden silip yenilerini koyun ve yeniden senkronize edin. Bölümlü sınavda her bölümün kaynağını ayrı tutabilirsiniz: klasörün içinde “\(SourceRules.sectionFolderName(1))”, “\(SourceRules.sectionFolderName(2))”… klasörleri açılır; bir dersin kitaplarını kendi bölümünün klasörüne koyun. Her bölüm klasörü ayrı bir depoya yüklenir ve o bölümün soruları yalnız o bölümün kaynaklarıyla (ve doğrudan “\(SourceRules.folderName)” klasöründe duran, bütün bölümler için ortak dosyalarla) sorulur; başka bölümün kaynağı araya girmez. Program kendiliğinden hiçbir dosya yüklemez ya da silmez: klasörü değiştirdiyseniz düğmeye basmanız gerekir; basmadıysanız yukarıdaki satırda “klasör değişmiş, senkronize edin” yazar ve test başlarken uyarılırsınız. Seçenek açıkken her soruda Gemini'den önce bu kaynaklarda arama yapıp cevabı onlara dayandırması istenir; kaynakta bilgi yoksa Gemini kendi bilgisiyle cevaplar. Depo kalıcıdır, her testte yeniden yüklemek gerekmez. Test sürerken senkron yapılmaz: kaynakları testten önce (evde Wi-Fi ile olabilir) senkronize edin ve “kaynak hazır” yazdığını görün. Her ayrı API anahtarının kendi deposu vardır: kaynaklar kullanılan her anahtara ayrı yüklenir. Yalnız o sınavın kitaplarını koymak aramayı daha isabetli yapar.")
        }
        .onAppear { model.refreshSources() }
    }

    private func profileName(_ i: Int) -> Binding<String> {
        return Binding(get: { settings.geminiProfiles[i].name }, set: { settings.geminiProfiles[i].name = $0 })
    }

    private func profileModel(_ i: Int) -> Binding<String> {
        return Binding(get: { settings.geminiProfiles[i].model }, set: { settings.geminiProfiles[i].model = $0 })
    }

    private func profileFree(_ i: Int) -> Binding<Bool> {
        return Binding(get: { settings.geminiProfiles[i].free }, set: { settings.geminiProfiles[i].free = $0 })
    }

    private func profileKey(_ i: Int) -> Binding<String> {
        return Binding(get: { settings.geminiKeys[i] }, set: { settings.geminiKeys[i] = $0 })
    }

    private func sharedKey(free: Bool) -> Binding<String> {
        return Binding(get: { settings.sharedKey(free: free) }, set: { settings.setSharedKey($0, free: free) })
    }

    /// Ortak anahtar alanı: yazılan / yapıştırılan anahtar o türdeki profillerin hepsine gider (kullanıcı isteği 2026-12-04)
    private func sharedKeyRow(free: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(free ? "Ücretsiz anahtar (ücretsiz profillerin hepsine yazılır)" : "Ücretli anahtar (ücretli profillerin hepsine yazılır)")
                .font(.footnote).foregroundColor(.secondary)
            TextField(free ? "Ücretsiz API anahtarı" : "Ücretli API anahtarı", text: sharedKey(free: free))
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            Button("Yapıştır") { model.pasteSharedKey(free: free) }
                .buttonStyle(.borderless)
            if let result = model.sharedKeyResults[free] {
                Text(result.text).font(.caption).foregroundColor(result.ok ? .green : .red)
            }
        }
        .padding(.vertical, 4)
    }

    private var geminiProfilesSection: some View {
        AccordionSection(id: "profiller", title: "Gemini modelleri ve API anahtarları") {
            Group {
                sharedKeyRow(free: false)
                sharedKeyRow(free: true)
                HelpRow("İki anahtar yeter: ücretli anahtarı üstteki, ücretsiz anahtarı alttaki alana yapıştırın; program onları o türdeki profillerin hepsine kendisi yazar (ilk üç profil ücretli, son üç profil ücretsiz anahtarla çalışır). Bir profilde başka bir anahtar kullanmak isterseniz aşağıda o profilin kendi alanına yazın.")
            }
            ForEach(0..<GeminiProfiles.slotCount, id: \.self) { i in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("\(i + 1). profil").font(.footnote).foregroundColor(.secondary)
                        Spacer()
                        // Sıra okları: üstteki profil önce sorulur; anahtarı ve modeliyle birlikte taşınır
                        let busy = model.testingKeySlot != 0 || model.listingModelsSlot != 0
                        Button { model.moveProfile(slot: i + 1, by: -1) } label: { Image(systemName: "arrow.up").padding(8) }
                            .disabled(!GeminiProfiles.canMove(i, by: -1) || busy)
                            .accessibilityLabel("\(i + 1). profili yukarı taşı")
                        Button { model.moveProfile(slot: i + 1, by: 1) } label: { Image(systemName: "arrow.down").padding(8) }
                            .disabled(!GeminiProfiles.canMove(i, by: 1) || busy)
                            .accessibilityLabel("\(i + 1). profili aşağı taşı")
                    }
                    .buttonStyle(.borderless)
                    TextField("Ad (ör. \(GeminiProfiles.defaultNames[i]))", text: profileName(i))
                        .disableAutocorrection(true)
                    TextField("Model (ör. \(GeminiProfiles.defaultModels[i]))", text: profileModel(i))
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                    // anahtar açık görünür: doğru yapıştırıldığı gözle kontrol edilebilsin
                    TextField("API anahtarı", text: profileKey(i))
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                    if let problem = GeminiKey.keyShapeProblem(settings.geminiKeys[i]) {
                        Text(problem).font(.caption).foregroundColor(.red)
                    } else if !settings.geminiKeys[i].trimmed.isEmpty {
                        Text("\(settings.geminiKeys[i].trimmed.count) karakter").font(.caption).foregroundColor(.secondary)
                    }
                    HStack(spacing: 24) {
                        Button("Yapıştır") { model.pasteKey(slot: i + 1) }
                        if !settings.geminiKeys[i].trimmed.isEmpty {
                            Button(model.testingKeySlot == i + 1 ? "Deneniyor…" : "Anahtarı dene") {
                                Task { await model.testKey(slot: i + 1) }
                            }
                            .disabled(model.testingKeySlot != 0)
                        }
                    }
                    .buttonStyle(.borderless)
                    if !settings.geminiKeys[i].trimmed.isEmpty {
                        HStack(spacing: 24) {
                            Button(model.listingModelsSlot == i + 1 ? "Listeleniyor…" : "Modelleri listele") {
                                Task { await model.listModels(slot: i + 1) }
                            }
                            .disabled(model.listingModelsSlot != 0)
                            if let list = model.modelLists[i + 1], !list.isEmpty {
                                Menu("Model seç (\(list.count))") {
                                    ForEach(list, id: \.self) { name in
                                        Button(name) { model.chooseModel(name, slot: i + 1) }
                                    }
                                }
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                    if let result = model.keyResults[i + 1] {
                        Text(result.text).font(.caption).foregroundColor(result.ok ? .green : .red)
                    }
                    Toggle(GeminiProfiles.keyKindLabel(free: settings.geminiProfiles[i].free), isOn: profileFree(i))
                }
                .padding(.vertical, 4)
            }
            HelpRow("Soru önce 1. profilin anahtarı ve modeliyle sorulur. Kotası dolarsa, sunucu hata verirse, 25 sn cevap vermezse ya da anahtar/model sorunluysa aynı soru kendiliğinden sıradaki profillere (2., 3. … 6.) gider; hiçbiri cevap vermezse sıra baştan aynı sırayla yeniden denenir. Yalnız anahtarı ve modeli dolu profiller kullanılır; boş bırakılan atlanır. Her profilin yanındaki yukarı / aşağı oklarıyla sırayı değiştirin (profil anahtarı ve modeliyle birlikte taşınır); en üsttekine önce sorulur. Cevabı geç ya da yanlış gelen modeli aşağı alın. Anahtarı aistudio.google.com'dan alın; ücretli ya da ücretsiz olmak modelin değil anahtarın özelliğidir (faturalandırma bağlı projenin anahtarı ücretlidir), kutuyu buna göre işaretleyin. Anahtarlar yalnız bu telefonun Keychain'inde saklanır. Dikkat: ücretsiz katmanda Google gönderdiğiniz içeriği ürünlerini geliştirmek için kullanabilir.")
        }
    }

    // MARK: Ses ve ekran

    private var voiceScreenSection: some View {
        AccordionSection(id: "ses", title: "Telefon sesi ve ekran") {
            Picker("Telefon sesi", selection: $settings.phoneVoiceID) {
                Text("Otomatik").tag("")
                ForEach(SpeechVoiceChooser.sortedTurkish(SpeechVoiceChooser.installed()), id: \.id) { voice in
                    Text(voice.title).tag(voice.id)
                }
            }
            Text("Şu an: " + SpeechVoiceChooser.currentDescription(preferredID: settings.phoneVoiceID))
                .font(.footnote)
                .foregroundColor(.secondary)
            Stepper("Cevap okuma hızı: " + AnswerRate.label(settings.answerRatePercent), value: $settings.answerRatePercent,
                    in: AnswerRate.range, step: AnswerRate.step)
            HelpRow("Cevap okuma hızı: Gemini'den gelen cevaplar (sınav cevabı, “Cevapları tekrarla”, sınav sonundaki kısa okuma) ve geniş açıklama bu hızla okunur. %100 olağan hızdır (önceki sürümler); %10'a kadar aşırı yavaş, %200'e kadar hızlı seçilebilir. Programın kendi duyuruları (“Kameraya geçiliyor”, “Hazırım”…) olağan hızda kalır. Gemini sesiyle üretilen cevaplar en çok yarı hıza yavaşlatılabilir: %50'nin altında cevaplar telefonun sesiyle okunur. Hız değişince daha önce telefonun sesiyle kaydedilmiş cevaplar kaydedildikleri hızla çalar.")
            Toggle("Uyarıları sesli söyle", isOn: $settings.spokenWarnings)
            HelpRow("Ses yalnız Bluetooth kulaklıktan verilir ve kulaklığın kendi mikrofonundan alınır; kulaklık ve mikrofonu tarama dahil hep açık kalır. Telefonun hoparlörü de kendi mikrofonu da kullanılmaz; kulaklık koparsa program susar ve kulaklığı bekler. Mikrofon açıkken kulaklık görüşme kipinde çalışır: ses telefon görüşmesi gibi biraz boğuk gelir. Mikrofon zorunlu değildir: çalışmazsa bir kez uyarılır, tarama yine kendiliğinden başlar.")
            Toggle("Anında tespit (mikrofon ve internet nabzı)", isOn: $settings.instantDetection)
            HelpRow("Anında tespit: dinlerken mikrofonun ses verip vermediğine yarım saniyede bir, internete 5 saniyede bir (ağ yolu değişince hemen) bakılır. Mikrofon bir saniyeden uzun ses vermezse, ses servisi çökerse ya da internet iki nabızdır yoksa, bildirim beklenmeden onarım başlar; yazdığınız yarım soru korunur. Ana ekranda “Canlı” satırı kulaklık, mikrofon ve interneti gösterir. Sorun çıkarsa kapatabilirsiniz; eski davranışa (yalnız iOS bildirimleri) döner. Kapatırsanız takılma gözcüsü, sistem (bellek, ısı, disk) denetimi ve “yaşıyorum” nabzı da durur.")
            Toggle("Ekranı kıs", isOn: $settings.dimScreen)
            if settings.dimScreen, !model.dimStatus.isEmpty {
                Text(model.dimStatus)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            HelpRow("Uyarıları sesli söyle: ekrana yazılan her uyarı (internet koptu, mikrofon yok, Kestirmeler sorunu gideremedi, şarj azaldı, ücretli modelden cevaplandı…) kulaklıktan da kısaca söylenir. Yalnız Bluetooth kulaklıktan çalar; kulaklık yoksa hiçbir şey çalınmaz. Soru okunurken ya da cevap verilirken araya girmez, sıradaki sessiz ana kalır. “Otomatik”, telefonda kurulu en kaliteli Türkçe sesi seçer. Daha doğal bir ses için iPhone Ayarlar > Erişilebilirlik > Konuşulan İçerik > Sesler > Türkçe bölümünden “Gelişmiş” ya da “Premium” bir ses indirin, sonra bu ekrana dönün. Bu ses kısa anonslarda (“Ben hazırım…”), Gemini sesi kapalıyken ve Gemini sesi çalışmazken cevaplarda kullanılır; seçtiğiniz sesi ana ekrandaki “Sesi dene” ile kulaklıktan dinleyebilirsiniz (ses telefon hoparlöründen çıkmaz). Ekranı kıs: ayar açıkken test başlasın başlamasın ekran kısılır; kısma hafiftir, ekran tamamen kararmaz, yazılar seçilebilir kalır. Pil daha yavaş biter; ekran açık kalır (Kestirmeler için gerekir). iOS parlaklık atamasını bazen yok saydığı ya da otomatik parlaklık geri yükselttiği için ekranın üstüne dokunuşları geçiren hafif bir örtü de konur ve parlaklık birkaç saniyede bir denetlenir. Kırmızı bir uyarı çıkınca, ekrana bakıp görebilmeniz için parlaklık kullanıcı ayarına geri verilir (kırmızı uyarı sürdükçe ekran kısılmaz; neden kısılmadığı bu ayarın altında yazar); uygulamadan çıkınca da geri verilir.")
        }
    }

    // MARK: Geniş açıklama

    private var explanationSection: some View {
        AccordionSection(id: "aciklama", title: "Geniş açıklama") {
            Stepper("Açıklama kaç kez okunsun: \(settings.explanationRepeats)", value: $settings.explanationRepeats,
                    in: AppSettings.explanationRepeatsRange)
            Stepper("Okuma hızı: " + AnswerRate.label(settings.answerRatePercent), value: $settings.answerRatePercent,
                    in: AnswerRate.range, step: AnswerRate.step)
            Stepper("Cümleler arası bekleme: " + ExplanationText.pauseLabel(settings.sentencePause), value: $settings.sentencePause,
                    in: AppSettings.sentencePauseRange, step: AppSettings.sentencePauseStep)
            Stepper("“Cevap bekleniyor” uyarısı: " + (settings.explanationWaitNotice == 0 ? "kapalı" : "\(settings.explanationWaitNotice) sn'de bir"),
                    value: $settings.explanationWaitNotice, in: AppSettings.waitNoticeRange, step: AppSettings.waitNoticeStep)
            Toggle("Soruyu yaka mikrofonuyla da sorabileyim", isOn: $settings.explainByVoice)
            HelpRow("Okuma hızı ve cümleler arası bekleme: okuma hızı %10 (aşırı yavaş) ile %200 arasında seçilir, %100 olağan hızdır (Telefon sesi ve ekran bölümündeki aynı ayardır). Cümleler arası bekleme “yok” iken açıklama paragraf paragraf akar; 0,5 ile 10 saniye arasında bir süre seçilirse açıklama cümle cümle okunur ve her cümleden sonra o kadar beklenir (düşünmek ya da not almak için). “Durdur” beklemeyi de hemen keser.")
            HelpRow("Geniş açıklama: ana ekrandaki “Kamerayla çek ve açıkla” düğmesiyle soru (çoktan seçmeli olması gerekmez: açık uçlu soru, konu başlığı, kavram da olur) kamerayla çekilir ve Gemini'den sorunun ve konusunun EN GENİŞ VE KAPSAMLI açıklaması istenir: temel kavramlar, arka plan, adım adım çözüm, örnekler, sık yapılan yanlışlar, şıkların tek tek değerlendirilmesi ve özet. Uzunluk sınırı yoktur; açıklama birkaç dakika sürebilir. Açıklama Bluetooth kulaklıktan, paragraf paragraf, yukarıda seçilen sayıda okunur (telefondan ses verilmez); “Durdur” hemen susturur, “Açıklamayı yeniden oku” bir kez daha okur. Açıklama ayrıca kayıt klasöründeki Aciklamalar klasörüne tarih-saat adlı metin dosyası olarak yazılır, yanına sorunun görüntüsü (ya da ses kaydı) konur. Yalnız sınav dururken çalışır; çoktan seçmeli sınav bundan etkilenmez.")
            HelpRow("Yaka mikrofonuyla sorma: işaretliyken ana ekranda “Yaka mikrofonuyla sor ve açıkla” düğmesi de görünür. iPhone'un Lightning girişine takılı kablosuz mikrofonun (alıcı takılı, verici açık) sesi kullanılır. Oturum süreklidir: soruyu okuyun, bitince “tamam”, “tamamlandı”, “bu kadar”, “bitti”, “cevap ver” ya da “açıkla” deyip bir an susun (ya da “Bitti, açıkla”ya basın; bir soru en çok 3 dakika). Sesiniz ve telefonun anladığı metin Gemini'ye gider; beklerken yukarıdaki aralıkla “Cevap bekleniyor” denir. Açıklama okununca “Yeni soru bekleniyor. Dört, üç, iki, bir” denir ve yeni soru dinlenir. Sorular bitince “hepsi bitti”, “hepsi tamamlandı” ya da “hepsi bu kadardı” deyin ya da “Durdur”a basın. 10 dakika hiç ses gelmezse program bağlantıları (mikrofon, kulaklık, internet) yeniler ve “Yeniden bağlanıldı, soruları okumaya devam edin ya da tamamlandığını belirtin” der; yine 10 dakika ses gelmezse bir daha yeniler, sonra 5 dakikada bir. Bu sırada ses Bluetooth kulaklığın yalnız dinleme profiliyle çalar; oturum bitince program sınavdaki düzene (kulaklığın mikrofonu) döner. Ses kulaklık yerine mikrofon alıcısına giderse ana ekrandaki ses çıkışı düğmesinden kulaklığı seçin. Kapalıyken (varsayılan) düğme görünmez; Lightning mikrofon yalnız zamanlamada “Yaka mikrofonuyla açıklama” seçiliyse kullanılır.")
        }
    }

    // MARK: Okuma komutları ve kesinti

    private var readingSection: some View {
        AccordionSection(id: "okuma", title: "Okuma komutları ve kesinti") {
            Toggle("Testi bitirince cevapları oku", isOn: $settings.readAnswersAtEnd)
            Toggle("Gemini beklerken bilgi ver", isOn: $settings.spokenProgress)
            Toggle("Boşluklarda kısa bilgi ver", isOn: $settings.gapNarration)
            if settings.gapNarration {
                Stepper("Meşgulken bilgi aralığı: \(settings.gapNarrationSeconds) sn", value: $settings.gapNarrationSeconds,
                        in: AppSettings.gapNarrationRange)
            }
            Toggle("Kesintiden sonra akıllı devam", isOn: $settings.smartResume)
            HelpRow("Testi bitirince cevapları oku: işaretliyken sınavın tamamı bitince (soru sayısına ulaşılınca) cevaplar kendiliğinden, yalnız soru numarası ve şehir kodlu şıkla (“Soru 5, Bursa”), aralarında 1 saniye beklenerek okunur ve sınav kapanır; işaret kapalıyken hiçbir cevap okunmadan sınav kapanır (kulaklığın şarjı azken kapatın). Bölümlü sınavda bölüm sonlarında cevaplar hiçbir durumda baştan okunmaz. Sesli komutla da aynıdır: “Testi bitir” deyip “evet” dediğinizde program kaydedilen cevapları numara sırasıyla, aralarında Tekrar boşluğu kadar bekleyerek kulaklıktan okur; sonunda kaç sorunun cevabının okunduğunu söyler ve “Devam, Tekrar ya da Bitir” diye sorar. Test sürerken “Cevapları tekrarla” demek de aynı işi yapar. Kapalıysa onaydan sonra test doğrudan biter, cevapları ana ekrandaki tekrar düğmesiyle dinlersiniz.")
            HelpRow("Gemini beklerken bilgi ver: tarama Gemini'ye gönderilince kulaklıktan “Soru başarıyla alınıp Gemini'ye gönderildi, cevap bekleniyor” denir; cevap uzarsa 15 saniyede bir “Cevap bekleniyor” denir. Gemini 3 dakikada cevap vermezse bekleme bırakılır, durum söylenir ve soruyu yeniden okumanız istenir. Kapalıyken bu anonslar ve 3 dakikalık sınır yoktur.")
            HelpRow("Boşluklarda kısa bilgi ver: program sessiz bir işle meşgulken (sistem kontrolü, kameraya ya da internete geçiş, bağlantı onarımı) ayardaki aralıkla “Kameraya geçiliyor, lütfen bekleyin” gibi kısa bir cümle söyler; bağlantı koptu mu diye tedirgin olmazsınız. Soru okumadan uzun süre bekleyince de (aralığın üç katı, bir soruda en çok üç kez) “Dinliyorum” der. Kapalıyken bu cümleler söylenmez.")
            HelpRow("Kesintiden sonra akıllı devam: soru Gemini'ye gittikten sonra bağlantı kopup onarılırsa “Bağlantı yeniden onarıldı. Sorunuz yarım kaldıysa son soruyu tekrar okuyunuz” denir. Okurken kesilirse program soru numarasını ve en son okuduğunuz cümleyi söyler (“En son üçüncü soruda şu cümleyi okudunuz: … Buradan devam edebilirsiniz”); devam ettiğiniz metin öncekiyle birleştirilir. Uygulama tümüyle kapanıp yeniden açılırsa yarım metin korunamaz, soru baştan okunur.")
            HelpRow("Ortak paragraf: birkaç soru aynı paragrafa dayanıyorsa önce “Ortak paragraf” deyip paragrafı okuyun, bitirince “Tamam” deyin. Program “Paragraf metnini aldım, hangi sorular için?” diye sorar; “beş altı yedi” ya da “beşten yediye kadar” deyip “Tamam” deyin. Sonra soruları sırayla okuyun: paragraf, ait olduğu her soruyla birlikte Gemini'ye gider; hepsi cevaplanınca paragraf bırakılır. Paragraf okurken kesinti olursa program son cümleyi söyler, oradan devam edersiniz.")
            HelpRow("Sesli komutlar (kulaklığın mikrofonundan, tek başına söylenir; hiçbiri zorunlu değildir, tarama kendiliğinden yürür): “Başla” taramayı hemen başlatır. “Beşinci sorunun cevabını tekrarla” yalnız o cevabı okur. “Cevapları tekrarla” hepsini okur, “Son cevabı tekrarla” sonuncuyu. “Testi bitir” önce onay ister: “bitirmek istiyorum” ya da “evet” deyin. Programın söylediğini duymadıysanız ya da anlamadıysanız her an “anlamadım”, “duyamadım”, “bir daha söyle”, “yeniden söyle” ya da “tekrar söyle” deyin: program son sözünü (soru, menü, cevap) aynen yeniden söyler. Program sizi anlamazsa da aynı şekilde “anlayamadım” der ve tekrarınızı ister. Bilgi ve düzeltme komutları (her biri yaptığını ya da yapamadığını kısaca söyler): “Yardım” komutları sayar, “Ne duydun” o ana kadar anlaşılan soru metnini okur, “Son cümleyi sil” soru metninin son sözünü siler (ses kaydı silinmez), “Durum” cevap sayısı, sıradaki numara, kulaklık, internet ve pili söyler, “Cevapsız soruları söyle” atlanan numaraları sayar. Raporlar (hepsi her kipte söylenebilir, internet raporu internete gerçekten çıkıldığını yoklar): “İnternet raporu”, “Mikrofon durumu”, “Kulaklık durumu”, “Ses durumu” (ses seviyesi ve sesin gittiği yer), “Kamera durumu” (kamera ve görüntü ayarları), “Şarj durumu”, “Isınma durumu”, “Ram durumu” (kalan bellek ve boş depolama) ve hepsi için “Genel rapor”. Ses ve kamera ayarları: “Sesi aç”, “Sesi kıs”, “Sesi yüzde elli yap” (en az yüzde 15; iOS sesi uygulamaya bırakmazsa program “değiştirilemedi” der ve ses tuşlarını söyler), “Görüntü kalitesini yüksek / düşük yap”, “Videoyu gönder / gönderme”, “Video süresini beş saniye yap”, “Kadrajı dikey / yatay yap”, “Görüntüyü sağa / sola / ters çevir”, “Konumlandırmayı aç / kapat” (hem tek soru hem toplu çekim), “Toplu çekimde konumlandırmayı aç / kapat” ya da “Konumlandırma desteğini aç / kapat” (yalnız toplu çekim), “İyileştirmeyi kapat / hafif yap / güçlü yap”, “Önizlemeyi aç / kapat”. Kamera çekim yaparken ayar değişmez.")
        }
    }

    // MARK: Sınav bölümleri

    private func sectionOn(_ index: Int) -> Binding<Bool> {
        return Binding(get: { settings.sectionsOn.indices.contains(index) ? settings.sectionsOn[index] : false },
                       set: { settings.setSection(index, on: $0) })
    }

    /// Soru sayısı yazılırken boş bırakılabilsin diye metin olarak bağlanır (0: girilmemiş)
    private func sectionQuestions(_ index: Int) -> Binding<String> {
        return Binding(get: {
            let value = settings.sectionQuestions.indices.contains(index) ? settings.sectionQuestions[index] : 0
            return value == 0 ? "" : String(value)
        }, set: { text in
            settings.setSectionQuestions(index, Int(text.filter { $0.isNumber }.prefix(3)) ?? 0)
        })
    }

    private var sectionsSection: some View {
        AccordionSection(id: "bolumler", title: "Sınav bölümleri") {
            ForEach(0..<AppSettings.sectionSlots, id: \.self) { index in
                HStack {
                    Toggle("\(index + 1). bölüm", isOn: sectionOn(index))
                    if settings.sectionsOn.indices.contains(index), settings.sectionsOn[index] {
                        TextField("Soru sayısı", text: sectionQuestions(index))
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 110)
                            .accessibilityLabel("\(index + 1). bölümün soru sayısı")
                    }
                }
            }
            HelpRow("Sınavda sayısal, sözel gibi ayrı bölümler varsa burada açın ve her birinin soru sayısını yazın (en çok 100). Etkin bölümler sırayla çalışır: sınav başlarken program “1. bölüme başlıyorum” der. Her bölümün cevapları ayrı klasöre (bolum_1, bolum_2…) kaydedilir; böylece iki bölümün 5. sorusu birbirini ezmez. Bölümü bitirince “Bölümü tamamla” deyin: program o bölümün cevaplarını okur, cevapsız soruları söyler ve “Yeni bir bölüm ile devam etmek ister misiniz, yoksa testi tamamlayalım mı?” diye sorar. “Evet” derseniz “2. bölüme başlıyorum” der ve numara 1'den başlar. Soru sayısı, cevapsız soruların tam listelenmesi için kullanılır (ör. 40 soruluk bölümde 31'den sonrası hiç okunmadıysa onlar da cevapsız sayılır) ve numara doğruluğunu korur: bölümün soru sayısından büyük numara kabul edilmez, program numarayı yeniden sorar. Sayıyı boş bırakırsanız sınır 100'dür; hiçbir sınavda 100'ün üstünde numara kabul edilmez. Hiçbir bölüm açık değilse sınav tek parçadır. Bölüm ayarı yeni başlayan sınava uygulanır; sürmekte olan sınav değişmez.")
        }
    }

    // MARK: Kayıt klasörü

    private var folderSection: some View {
        AccordionSection(id: "klasor", title: "Kayıt klasörü") {
            HStack {
                Text("Durum")
                Spacer()
                Text(model.folderStatus)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.trailing)
            }
            Button("Klasör seç") { model.chooseFolder() }
            Button("Deneme dosyası yaz") { model.writeFolderTest() }
            if !model.folderMessage.isEmpty {
                Text(model.folderMessage).font(.footnote)
            }
            HelpRow("Dosyalar uygulamasında “Bu iPhone” altında “\(FolderStore.suggestedName)” adlı yeni bir klasör açıp seçin. Her sınav oturumu kendi klasörünü alır; adı o anın yıl, ay, gün, saat, dakika ve saniyesidir (ör. 20261115223912). Cevap sesleri (soru_1, soru_2…) ve cevaplar.txt bu klasöre, bölümlü sınavda bölüm klasörlerine (bolum_1, bolum_2…) kaydedilir; uygulama silinse de kalır. Klasör seçmezseniz cevaplar uygulamanın kendi klasörüne gider ve uygulama silinirse onlar da gider; bu durumda ana ekranda kırmızı uyarı çıkar. Test sürerken klasör değiştirilemez.")
        }
        .onAppear { model.refreshFolderStatus() }
    }

    // MARK: Kestirmeler

    private var shortcutsSection: some View {
        AccordionSection(id: "kestirmeler", title: "Kestirmeler (kendi kendini onarma)") {
            Toggle("Bağlantılar hep açık kalsın (kamera Wi-Fi'si, hücresel, Bluetooth)", isOn: $camera.stayOnWifi)
            HelpRow("Açıkken (varsayılan) hiçbir bağlantı kapatılmaz: telefon kameranın Wi-Fi ağında kalır, hücresel veri ve Bluetooth kulaklık da hep açıktır; internet hücreselden gelir. Taramadan önce ve sonra HİÇBİR kestirme çalışmaz. Kestirmeler yalnız kopan bağlantıyı yeniden kurmak içindir: kamera koparsa “Kamera bağlantısını onar”, internet koparsa “Hücresel aç”, kulaklık koparsa “Bluetooth yenile” üç kez denenir; olmazsa “Sistemi sıfırla” (uçak modu) çalışır. Bağlanana kadar önce 30 saniye, beş denemeden sonra 60 saniye arayla, en çok 3 saat denenir. Sınavdan önce telefonu kameranın Wi-Fi ağına bir kez elle bağlayın. Kapalıyken eski düzen geçerlidir: her taramada “Kameraya geç” hücreseli kapatıp kameraya geçer, tarama bitince “Hücresele geç” internete döner.")
            HelpRow("Kestirmelerin içinde olması gerekenler (bağlantılar hep açıkken). Kamera bağlantısını onar: Wi-Fi kapat, 3 saniye bekle, Wi-Fi aç. Hücresel aç: Hücresel Veri kapat, 2 saniye bekle, Hücresel Veri aç; Wi-Fi'ye DOKUNMAZ. Bluetooth yenile: Bluetooth kapat, 3 saniye bekle, Bluetooth aç. Sistemi sıfırla: Uçak Modu aç, 5 saniye bekle, Uçak Modu kapat, 5 saniye bekle, Wi-Fi aç, Bluetooth aç, Hücresel Veri aç. Çıkışı kulaklığa al: Çalma Hedefini kulaklık yap. “Kameraya Geç” ve ayrı bir “Hücresele Geç” kestirmesine bu düzende gerek yoktur; Kestirmeler uygulamasından silebilirsiniz.")
            Toggle("Kamera açılırken soru mu paragraf mı diye sor", isOn: $settings.askCaptureKind)
            Stepper("Kamera kapalıysa kontrol aralığı: \(settings.cameraCheckMinutes) dakika", value: $settings.cameraCheckMinutes, in: AppSettings.cameraCheckMinutesRange)
            HelpRow("Otomatik taramada kameraya bağlanana kadar (en çok 3 saat) yeniden denenir; denemeler durduysa (kamera kapalı, şarjı bitti, menzil dışı) program kamerayı bu aralıkla yeniden kontrol eder ve döndüyse haber verir. “Bağlantılar hep açık kalsın” kapalıysa kontrol telefonu birkaç saniye kameranın Wi-Fi'sine geçirir ve interneti keser; açıkken telefon zaten kameranın ağındadır ve kamera doğrudan yoklanır. Aralığı uzatırsanız kamera daha seyrek yoklanır, kısaltırsanız daha çabuk geri alınır (1 ile 60 dakika arası). Değişiklik bir sonraki kontrolden itibaren geçerlidir.")
            Toggle("Başlatınca kameraya hemen bağlan", isOn: $camera.connectAtStart)
            HelpRow("Açıkken “Başlat”a basınca program önce kameranın Wi-Fi ağına geçer (“Kameraya geç” kestirmesi hücreseli kapatır, Wi-Fi'yi açar), kameraya bağlanır ve görüntü ana ekranda akar; kamera şarjı düşükse sesli uyarı verilir. Sonra ilk hücresel bağlantı kurulmadan kamera bağlantısı kapanır ve “Hücresele geç” ile internete geçilir. Her soruda bundan sonra eski düzen sürer: kameraya geç, çek, kamerayı kapat, hücreseli aç. Kameraya bağlanılamazsa birkaç onarım denenir; olmazsa sorular sesle okunur ve kamera yeniden kontrol edilir. “Toplu çekim” açıkken bu ayara bakılmaz: program her zaman direkt kameraya geçer, internete dönmeden “Başla”yı bekler (bkz. Kamera ayarları › Video kaydı).")
            if !camera.stayOnWifi {
                // Geçiş kestirmeleri yalnız eski düzende kullanılır ("Bağlantılar hep açık" kapalıyken)
                namedShortcutRow("Hücresele geç", placeholder: "Hücresel Veri", id: "internet", text: $settings.internetShortcut)
                namedShortcutRow("Kameraya geç", placeholder: "Kameraya Geç", id: "camera", text: $camera.cameraShortcutName)
            }
            shortcutRow("Kamera bağlantısını onar", placeholder: "Kamera Bağlantısını Onar", step: .wifi, text: $settings.wifiShortcut)
            HelpRow("“Bağlantılar hep açık kalsın” KAPALIYKEN kamera ile çekimde program sırayla şunları yapar: “Kameraya geç” kestirmesi hücresel veriyi keser ve kameranın Wi-Fi ağına bağlar; çekim bitince kamera kapanır ve “Hücresele geç” kestirmesi Wi-Fi'yi bırakıp hücresel veriyi açar. Kameraya bağlanılamazsa “Kamera bağlantısını onar” kestirmesi çalışır ve çekim bir kez daha denenir (yazılmamışsa “Kameraya geç” yeniden çalışır). İnternet onarımı (hücresel aç, sistemi sıfırla) Wi-Fi'ye dokunmaz. “Kameraya geç” ya da “Hücresele geç” boşsa tarama başlatılmaz; adları yazın.")
            shortcutRow("Hücresel aç", placeholder: "Hücresel_Ac", step: .cellular, text: $settings.cellularShortcut)
            shortcutRow("Bluetooth yenile", placeholder: "Bluetooth_Yenile", step: .bluetooth, text: $settings.bluetoothShortcut)
            shortcutRow("Sistemi sıfırla", placeholder: "Sistemi_Sifirla", step: .reset, text: $settings.resetShortcut)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Çıkışı kulaklığa al")
                    TextField("Kulakliga_Al (isteğe bağlı)", text: $settings.outputShortcut)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .multilineTextAlignment(.trailing)
                    Button(model.testingOutputShortcut ? "…" : "Dene") { Task { await model.testOutputShortcut() } }
                        .buttonStyle(.borderless)
                        .disabled(model.testingOutputShortcut)
                }
                if !model.outputShortcutResult.isEmpty {
                    Text(model.outputShortcutResult).font(.footnote).foregroundColor(.secondary)
                }
            }
            HelpRow("“Çıkışı kulaklığa al” isteğe bağlıdır: Kestirmeler'de tek eylemli bir kestirme yapın, “Oynatma Hedefini Ayarla” eylemini ekleyip hedef olarak Bluetooth kulaklığınızı (listede “Bluetooth music” gibi görünür) seçin. Açılışta kulaklık yolda değilse ya da test sürerken kulaklık yoldan çıkarsa uygulama birkaç saniye içinde önce bunu çalıştırır; Bluetooth'u kapatıp açmaz, kulaklığı koparmaz. Çözmezse eskisi gibi “Bluetooth yenile” ve “Sistemi sıfırla” devreye girer. iOS bir uygulamanın Bluetooth ayarlarına girip bağlantıyı kesmesine ya da yeniden bağlamasına izin vermez; bunu yalnız Kestirmeler yapabilir.")
            HelpRow("Kestirmeler uygulamasında yaptığınız kestirmelerin adları. İnternet koparsa sırayla hücresel, sıfırlama; Bluetooth kulaklık yoldan çıkarsa önce Bluetooth yenileme, olmazsa sıfırlama çalışır. Kulaklık yerindeyken yalnız dinleme sorunluysa (mikrofon sustu, dinleme açılamadı) hiçbir Kestirme çalışmaz: dinleme ve ses oturumu yeniden kurulur; tarama mikrofon olmadan da kendiliğinden sürer. Ad boşsa o adım atlanır.")
        }
    }

    /// Sürüm 4 geçiş kestirmeleri (kameraya geç / hücresele geç): adı yaz, "Dene" ile çalıştır
    private func namedShortcutRow(_ title: String, placeholder: String, id: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                TextField(placeholder, text: text)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .multilineTextAlignment(.trailing)
                Button(model.runningNamedShortcut == id ? "…" : "Dene") { Task { await model.testNamedShortcut(text.wrappedValue, id: id) } }
                    .buttonStyle(.borderless)
                    .disabled(model.runningNamedShortcut != nil)
            }
            if let result = model.namedShortcutResults[id] {
                Text(result).font(.footnote).foregroundColor(.secondary)
            }
        }
    }

    private func shortcutRow(_ title: String, placeholder: String, step: RecoveryStep, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                TextField(placeholder, text: text)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .multilineTextAlignment(.trailing)
                Button(model.runningShortcut == step ? "…" : "Dene") { Task { await model.testShortcut(step) } }
                    .buttonStyle(.borderless)
                    .disabled(model.runningShortcut != nil)
            }
            if let result = model.shortcutResults[step] {
                Text(result).font(.footnote).foregroundColor(.secondary)
            }
        }
    }

    // MARK: Tekrar

    private var replaySection: some View {
        AccordionSection(id: "tekrar", title: "Cevapları tekrarla") {
            HStack {
                Text("Cevaplar arası boşluk")
                Spacer()
                Text("\(Int(settings.replayGap)) sn").foregroundColor(.secondary)
            }
            Slider(value: $settings.replayGap, in: AppSettings.replayGapRange, step: 1)
            HelpRow("Test bitince “Cevapları Tekrarla” her cevabı çalar, bittikten sonra bu süre kadar bekleyip sıradakini çalar.")
        }
    }
}
