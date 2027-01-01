import AVFoundation

/// Ses yolunun anlık görüntüsü: şu an sesin gittiği ve geldiği portlar
struct RouteSnapshot: Equatable {
    var outputs: [AVAudioSession.Port]
    var inputs: [AVAudioSession.Port]
}

/// Ses yolunun değerlendirmesi. Güvenli = çıkış yalnız Bluetooth kulaklık. Giriş kulaklığın kendi mikrofonudur ve ARANMAZ: mikrofon çalışmasa da
/// oturum sürer; kulaklık yoksa ses telefona düşeceği için güvenliği çıkış belirler.
struct RouteVerdict: Equatable {
    var headphonesOK: Bool
    /// Sorun varsa tek cümlelik ipucu ("" = sorun yok)
    var hint: String

    var isSafe: Bool { return headphonesOK }

    /// Ekranda ve duraklatma nedeninde görünen kısa metin
    var summary: String {
        return headphonesOK ? "" : "Bluetooth kulaklık yok"
    }
}

/// KURAL 1 ("ses telefondan sızmaz") için saf mantık: portlara bakıp güvenli mi diye karar verir.
enum AudioRouting {
    // MARK: Kopma günlüğü

    static func reasonName(_ reason: AVAudioSession.RouteChangeReason) -> String {
        switch reason {
        case .newDeviceAvailable: return "yeni aygıt bağlandı"
        case .oldDeviceUnavailable: return "aygıt ayrıldı (kulaklık koptu, kapandı ya da uzaklaştı)"
        case .categoryChange: return "ses kategorisi değişti"
        case .override: return "yol elle değiştirildi"
        case .wakeFromSleep: return "uykudan uyanma"
        case .noSuitableRouteForCategory: return "kategoriye uygun yol yok"
        case .routeConfigurationChange: return "yol ayarı değişti"
        case .unknown: return "bilinmiyor"
        default: return "bilinmiyor (\(reason.rawValue))"
        }
    }

    /// Ses yolu değişimi bildiriminin ayrıntısı: neden ve önceki yol ("neden: aygıt ayrıldı…; önceki çıkış: AirPods [BluetoothHFP]; önceki giriş: …")
    static func changeDetail(_ userInfo: [AnyHashable: Any]?) -> String {
        var parts: [String] = []
        if let raw = userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt, let reason = AVAudioSession.RouteChangeReason(rawValue: raw) {
            parts.append("neden: \(reasonName(reason))")
        }
        if let previous = userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription {
            let outputs = previous.outputs.map { "\($0.portName) [\($0.portType.rawValue)]" }.joined(separator: ", ")
            let inputs = previous.inputs.map { "\($0.portName) [\($0.portType.rawValue)]" }.joined(separator: ", ")
            parts.append("önceki çıkış: \(outputs.isEmpty ? "yok" : outputs)")
            parts.append("önceki giriş: \(inputs.isEmpty ? "yok" : inputs)")
        }
        return parts.joined(separator: "; ")
    }

    /// Ses kesintisi bildiriminin ayrıntısı: neden kodu ve kesinti bitince sesin sürdürülüp sürdürülemeyeceği
    static func interruptionDetail(_ userInfo: [AnyHashable: Any]?) -> String {
        var parts: [String] = []
        if let raw = userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt { parts.append("neden kodu \(raw)") }
        if let raw = userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt {
            parts.append(AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume) ? "ses sürdürülebilir" : "ses kendiliğinden sürmez")
        }
        return parts.joined(separator: "; ")
    }

    /// Sesin gidebileceği tek yer: Bluetooth kulaklık. Telefonun hoparlörü/ahizesi ve kablolu çıkış güvenli sayılmaz.
    static let headphonePorts: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
    /// Lightning girişine takılı (kablosuz yaka mikrofonunun alıcısı), USB ya da kablolu harici mikrofon: yalnız geniş açıklama bölümünde,
    /// Ayarlar'da açıksa soruyu sesle sormak için kullanılır (bkz. `AudioRouteProviding.setExternalMicMode`)
    static let externalMicPorts: Set<AVAudioSession.Port> = [.usbAudio, .headsetMic, .lineIn]

    static func verdict(_ snapshot: RouteSnapshot) -> RouteVerdict {
        let outputs = snapshot.outputs
        let headphonesOK = !outputs.isEmpty && outputs.allSatisfy { headphonePorts.contains($0) }
        return RouteVerdict(headphonesOK: headphonesOK, hint: hint(outputs: outputs, headphonesOK: headphonesOK))
    }

    /// Port adının Türkçe kısa karşılığı ("Sesi dene" ve günlük için)
    static func portName(_ port: AVAudioSession.Port) -> String {
        switch port {
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: return "Bluetooth kulaklık"
        case .usbAudio: return "Lightning/USB mikrofon"
        case .headsetMic: return "kablolu kulaklık mikrofonu"
        case .lineIn: return "hat girişi"
        case .lineOut: return "hat çıkışı"
        case .builtInMic: return "telefonun kendi mikrofonu"
        case .builtInSpeaker: return "telefon hoparlörü"
        case .builtInReceiver: return "telefon ahizesi"
        default: return port.rawValue
        }
    }

    /// Giriş portunun adı: Bluetooth kulaklık girişte kendi mikrofonudur ("Giriş: kulaklık mikrofonu")
    static func inputName(_ port: AVAudioSession.Port) -> String {
        switch port {
        case .bluetoothHFP, .bluetoothLE: return "kulaklık mikrofonu"
        default: return portName(port)
        }
    }

    /// "Çıkış: Bluetooth kulaklık. Giriş: kulaklık mikrofonu."
    static func describe(_ snapshot: RouteSnapshot) -> String {
        func list(_ ports: [AVAudioSession.Port], _ name: (AVAudioSession.Port) -> String) -> String {
            return ports.isEmpty ? "yok" : ports.map(name).joined(separator: ", ")
        }
        return "Çıkış: \(list(snapshot.outputs, portName)). Giriş: \(list(snapshot.inputs, inputName))."
    }

    /// Ham port adları ("BluetoothA2DPOutput", "USBAudio"…): Türkçe karşılıklar farklı portları aynı adla gösterebilir; günlükte kesin ne
    /// görüldüğü bununla anlaşılır (kulaklık çalışıyor ama program sorun görüyorsa hangi portun neden güvenli sayılmadığı)
    static func describeRaw(_ snapshot: RouteSnapshot) -> String {
        func list(_ ports: [AVAudioSession.Port]) -> String {
            return ports.isEmpty ? "yok" : ports.map { $0.rawValue }.joined(separator: ", ")
        }
        return "ham çıkış: \(list(snapshot.outputs)); ham giriş: \(list(snapshot.inputs))"
    }

    private static func hint(outputs: [AVAudioSession.Port], headphonesOK: Bool) -> String {
        if headphonesOK { return "" }
        if outputs.contains(where: { $0 == .usbAudio || $0 == .lineOut }) {
            return "Ses Lightning'e takılı bir aygıta gidiyor. Ekrandaki ses çıkışı düğmesinden Bluetooth kulaklığı seçin."
        }
        if outputs.contains(where: { $0 == .builtInSpeaker || $0 == .builtInReceiver }) {
            return "Ses şu an telefona gidiyor; telefondan ses verilmez. Kulaklık bağlıysa ses çıkışı düğmesinden onu seçin."
        }
        return "Bluetooth kulaklık bulunamadı."
    }
}

/// Ses oturumunu ve izlenen ses yolunu veren katman (gerçeği AudioSessionGuard, testlerde sahtesi)
@MainActor
protocol AudioRouteProviding: AnyObject {
    /// Yol her değiştiğinde çağrılır
    var onChange: (@MainActor (RouteSnapshot) -> Void)? { get set }
    /// Ses kesintisi (arama, alarm, Siri) başlayınca true, bitince false ile çağrılır
    var onInterruption: (@MainActor (Bool) -> Void)? { get set }
    /// iOS'un ses servisi (mediaserviced) kayboldu ya da sıfırlandı: ses oturumu, motor ve çalan her şey baştan kurulmalıdır
    var onMediaServicesReset: (@MainActor () -> Void)? { get set }
    func configure() throws
    func snapshot() -> RouteSnapshot
    /// Girişi Bluetooth kulaklığın kendi mikrofonuna sabitler (Lightning'e takılı bir mikrofon alıcısı olsa da kullanılmaz)
    func preferHeadsetInput()
    /// Harici mikrofon kipi (geniş açıklamada sesle sorma; kullanıcı isteği 2027-01-01). Açılınca ses oturumu Bluetooth'un yalnız çıkış profiline
    /// (A2DP) alınır ve giriş Lightning girişine takılı mikrofona sabitlenir; kapanınca sınavdaki düzene (görüşme profili, kulaklık mikrofonu) döner.
    func setExternalMicMode(_ on: Bool)
    /// Lightning / USB / kablolu harici mikrofon takılı mı
    func hasExternalMic() -> Bool
}

extension AudioRouteProviding {
    func setExternalMicMode(_ on: Bool) {}
    func hasExternalMic() -> Bool { return false }
}

/// Modül 2 (Kalkan): AVAudioSession .playAndRecord, seçenek yalnız [.allowBluetooth] (Bluetooth'un görüşme profili, HFP): çıkış da giriş de
/// kulaklıktır (kullanıcı kararı 2026-11-19: yaka mikrofonu iptal; kulaklık mikrofonuyla birlikte hep açık kalır). A2DP birlikte verilmez (iOS ikisi
/// varken HFP'yi seçer; tek seçenek yolun ne olacağını belirsiz bırakmaz). `.defaultToSpeaker` HİÇBİR yerde yoktur; çıkış
/// `overrideOutputAudioPort` ile de hoparlöre çevrilmez.
@MainActor
final class AudioSessionGuard: AudioRouteProviding {
    static let category: AVAudioSession.Category = .playAndRecord
    static let options: AVAudioSession.CategoryOptions = [.allowBluetooth]

    var onChange: (@MainActor (RouteSnapshot) -> Void)?
    var onInterruption: (@MainActor (Bool) -> Void)?
    var onMediaServicesReset: (@MainActor () -> Void)?

    private let session: AVAudioSession
    /// Kulaklık mikrofonu yola girmediği için tercihin art arda kaç kez yeniden verildiği (sınırsız yol bildirimi döngüsü olmasın)
    private var reassertCount = 0
    /// Son okumada giriş yoldan değil tercihten varsayıldı mı (günlüğe yalnız değişince yazılır)
    private var assumedInput = false
    private var observer: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var headsetLine = LinkTimeline(name: "Kulaklık")
    private var mediaObservers: [NSObjectProtocol] = []
    /// Harici mikrofon kipi açık mı (bkz. `setExternalMicMode`)
    private var externalMode = false

    init(session: AVAudioSession = .sharedInstance()) {
        self.session = session
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            // Kopma günlüğü: yolun NEDEN değiştiği ve önceki yol (yeni yol `routeChanged` içinde yazılır)
            let detail = AudioRouting.changeDetail(note.userInfo)
            Task { @MainActor in
                if !detail.isEmpty { tlog("[bağlantı] ses yolu değişti: \(detail)") }
                self?.routeDidChange()
            }
        }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                      object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let began = type == .began
            let detail = AudioRouting.interruptionDetail(note.userInfo)
            Task { @MainActor in
                tlog("[bağlantı] ses kesintisi \(began ? "BAŞLADI" : "bitti")\(detail.isEmpty ? "" : " (\(detail))")")
                self?.onInterruption?(began)
            }
        }
        // Ses servisi çökünce bundan önce hiçbir yol ya da kesinti bildirimi gelmeyebilir; ayrıca dinlenir
        for name in [AVAudioSession.mediaServicesWereLostNotification, AVAudioSession.mediaServicesWereResetNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                let lost = name == AVAudioSession.mediaServicesWereLostNotification
                Task { @MainActor in self?.mediaServicesEvent(lost: lost) }
            }
            mediaObservers.append(observer)
        }
    }

    deinit {
        if let observer = observer { NotificationCenter.default.removeObserver(observer) }
        if let observer = interruptionObserver { NotificationCenter.default.removeObserver(observer) }
        for observer in mediaObservers { NotificationCenter.default.removeObserver(observer) }
    }

    func configure() throws {
        reassertCount = 0
        externalMode = false
        try session.setCategory(AudioSessionGuard.category, mode: .default, options: AudioSessionGuard.options)
        try session.setActive(true)
    }

    /// Geniş açıklamada sesle sorma. Eski yaka mikrofonu düzeninin aynısı (2026-11-19'a kadar): seçenek yalnız [.allowBluetoothA2DP]; görüşme
    /// profili (HFP) kulaklığın mikrofonunu da girişe alır ve Lightning mikrofonla birlikte kullanılamaz (ses iPhone'a düşüyordu). A2DP yalnız
    /// çıkıştır ve harici mikrofon girişiyle birlikte çalışır. Kapanınca `configure()` düzenine dönülür.
    func setExternalMicMode(_ on: Bool) {
        reassertCount = 0
        if on {
            do {
                try session.setCategory(AudioSessionGuard.category, mode: .default, options: [.allowBluetoothA2DP])
                try session.setActive(true)
            } catch {
                tlog("[ses yolu] harici mikrofon kipine geçilemedi: \(error.localizedDescription)")
            }
            externalMode = true
            preferExternalInput()
        } else {
            guard externalMode else { return }
            do {
                try configure()
            } catch {
                tlog("[ses yolu] kulaklık düzenine dönülemedi: \(error.localizedDescription)")
            }
            preferHeadsetInput()
        }
        let inputs = session.currentRoute.inputs.map { $0.portName }.joined(separator: ", ")
        tlog("[ses yolu] harici mikrofon kipi \(on ? "AÇIK" : "kapalı"); giriş: \(inputs.isEmpty ? "henüz yok" : inputs)")
    }

    func hasExternalMic() -> Bool {
        return (session.availableInputs ?? []).contains { AudioRouting.externalMicPorts.contains($0.portType) }
    }

    /// Giriş harici mikrofona sabitlenir. Tercih verilmişse ve mikrofon yoldaysa dokunmaz; yolda değilse en çok 3 kez yeniden verir.
    private func preferExternalInput() {
        guard let external = (session.availableInputs ?? []).first(where: { AudioRouting.externalMicPorts.contains($0.portType) }) else { return }
        if session.preferredInput?.uid == external.uid {
            if session.currentRoute.inputs.contains(where: { $0.uid == external.uid }) {
                reassertCount = 0
                return
            }
            guard reassertCount < 3 else { return }
            reassertCount += 1
            try? session.setPreferredInput(nil)
            try? session.setPreferredInput(external)
            return
        }
        try? session.setPreferredInput(external)
    }

    /// iOS, çıkışı Bluetooth'a alınca girişi çoğu kez hemen listelemez (giriş, ses motoru çalışınca yola girer). Yol girişi boş
    /// bildiriyorsa ve tercih edilen kulaklık mikrofonu bağlıysa o giriş sayılır (günlükte ve raporda "giriş yok" yazmasın).
    func snapshot() -> RouteSnapshot {
        let route = session.currentRoute
        var inputs = route.inputs.map { $0.portType }
        var assumed = false
        if inputs.isEmpty, let preferred = session.preferredInput, preferred.portType == .bluetoothHFP,
           (session.availableInputs ?? []).contains(where: { $0.uid == preferred.uid }) {
            inputs = [preferred.portType]
            assumed = true
        }
        if assumed != assumedInput {
            assumedInput = assumed
            tlog(assumed ? "[ses yolu] giriş yolda listelenmiyor; tercih edilen kulaklık mikrofonu varsayıldı" : "[ses yolu] giriş yolda görünüyor")
        }
        return RouteSnapshot(outputs: route.outputs.map { $0.portType }, inputs: inputs)
    }

    /// Giriş Bluetooth kulaklığın kendi mikrofonuna sabitlenir (Lightning'e takılı bir mikrofon alıcısı olsa da kullanılmaz). Tercih verilmişse ve
    /// mikrofon yoldaysa dokunmaz; yolda değilse en çok 3 kez yeniden verir (sınırsız yol bildirimi döngüsü olmasın).
    func preferHeadsetInput() {
        guard let headset = (session.availableInputs ?? []).first(where: { $0.portType == .bluetoothHFP }) else { return }
        if session.preferredInput?.uid == headset.uid {
            if session.currentRoute.inputs.contains(where: { $0.uid == headset.uid }) {
                reassertCount = 0
                return
            }
            guard reassertCount < 3 else { return }
            reassertCount += 1
            try? session.setPreferredInput(nil)
            try? session.setPreferredInput(headset)
            return
        }
        try? session.setPreferredInput(headset)
    }

    private func routeDidChange() {
        if externalMode { preferExternalInput() } else { preferHeadsetInput() }
        let current = snapshot()
        // Kopma günlüğü: kulaklığın ne zaman koptuğu, ne kadar bağlı kaldığı ve ne kadar sonra döndüğü
        let verdict = AudioRouting.verdict(current)
        if let line = headsetLine.update(up: verdict.headphonesOK, at: ProcessInfo.processInfo.systemUptime, detail: AudioRouting.describeRaw(current)) {
            tlog("[bağlantı] \(line)\(verdict.headphonesOK ? "" : " [şimdi: \(AudioRouting.describeRaw(current))]")")
        }
        onChange?(current)
    }

    private func mediaServicesEvent(lost: Bool) {
        tlog("[ses yolu] ses servisi \(lost ? "kayboldu" : "sıfırlandı")")
        onMediaServicesReset?()
    }
}
