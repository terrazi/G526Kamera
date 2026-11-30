import Foundation
import CoreGraphics

/// Bir tarama karesinin SORUNU, tek tek ve adıyla (kullanıcı kararı 2026-11-30: "bozulmalarla hatalı çekimleri aynı uyarıda veriyor; hangisi mevcut
/// durumu anlatıyor anlaşılamıyor. Ekranda blok bozulmalar mı var, netlik problemi mi var, yoksa sorular kadraja girmiyor, yamuk mu çekiliyor; sağa sola
/// kaydırılarak nasıl kadraja alınabilir, bunu doğru şekilde anlatabilmeli").
///
/// Eskiden okunamayan her kare "bulanık" sayılıyor, sayfa uyarısı da "blok bozulmaları ve bulanıklık var" diye ikisini birlikte söylüyordu. Artık her
/// karenin sorunu ayrı ayrı sayılır; sayfa uyarısı en çok görülen sorunu ADIYLA söyler ve o soruna özgü ne yapılacağını ekler.
///
/// İki küme vardır: (1) kareyi kullanılmaz kılan KUSURLAR (blok bozulması, hareket bulanıklığı, netlik, çok yakın, parlama, kadrajda yazı yok);
/// (2) kare okunuyor ama kadraj düzeltilebilir: yazı bir kenarda kesiliyor, iki yandan taşıyor, sayfa eğik. Dikey taşma sayılmaz: tarama sayfayı
/// yukarıdan aşağıya gezer, üstteki ve alttaki sorular zaten kadrajın dışındadır (bkz. `GuidanceAdvisor.decide`).
///
/// Saf mantık: birim testle denenir. Ölçüler cihazda doğrulanmadı (eğim eşiği ve "çok yakın" doluluğu günlükten ayarlanır).
enum ShotIssue: String, CaseIterable, Equatable {
    /// Blok bozulması: kameranın yayını bozuldu, kare bloklara ayrıldı
    case damaged
    /// Hareket bulanıklığı: kamera hareket ederken yazı okunamadı
    case motion
    /// Netlik: kamera dururken de yazı net değil
    case focus
    /// Netlik, çok yakından: yazı kadrajı dolduruyor ve net değil
    case tooClose
    /// Sayfada ışık parlaması
    case glare
    /// Kadrajda yazı yok: kamera sayfaya bakmıyor
    case noText
    /// Yazı küçük: kamera sayfadan uzak (yalnız kare okunamadığında söylenir)
    case small
    /// Yazı sol kenarda kesiliyor (satırların başı kadrajın dışında)
    case cutLeft
    /// Yazı sağ kenarda kesiliyor
    case cutRight
    /// Yazı kadraja sığmıyor: iki yandan da taşıyor
    case overflow
    /// Sayfa eğik: satırlar sağa doğru yükseliyor (kamera saat yönünde dönük)
    case tiltRising
    /// Sayfa eğik: satırlar sağa doğru alçalıyor (kamera saat yönünün tersine dönük)
    case tiltFalling

    /// Kareyi kullanılmaz kılan kusur mu (değilse kare okunuyor, yalnız kadraj düzeltilebilir)
    var isFault: Bool {
        switch self {
        case .damaged, .motion, .focus, .tooClose, .glare, .noText, .small: return true
        case .cutLeft, .cutRight, .overflow, .tiltRising, .tiltFalling: return false
        }
    }

    /// Kısa ad (günlük ve "ayrıca …" eki için)
    var name: String {
        switch self {
        case .damaged: return "blok bozulması"
        case .motion: return "hareket bulanıklığı"
        case .focus: return "netlik sorunu"
        case .tooClose: return "kamera çok yakın"
        case .glare: return "ışık parlaması"
        case .noText: return "kadrajda yazı yok"
        case .small: return "yazı çok küçük"
        case .cutLeft: return "yazı solda kesik"
        case .cutRight: return "yazı sağda kesik"
        case .overflow: return "yazı kadraja sığmıyor"
        case .tiltRising, .tiltFalling: return "sayfa eğik"
        }
    }

    /// Durumun tek cümlelik anlatımı
    var what: String {
        switch self {
        case .damaged: return "Görüntüde blok bozulmaları var."
        case .motion: return "Kamera hareket ederken görüntü bulanık çıkıyor."
        case .focus: return "Kamera dururken de yazı net değil."
        case .tooClose: return "Yazı net değil; kamera sayfaya çok yakın."
        case .glare: return "Sayfada ışık parlaması var."
        case .noText: return "Kadrajda yazı görünmüyor."
        case .small: return "Yazı çok küçük görünüyor; kamera sayfadan uzak."
        case .cutLeft: return "Yazı sol kenarda kesiliyor."
        case .cutRight: return "Yazı sağ kenarda kesiliyor."
        case .overflow: return "Yazı kadraja sığmıyor, iki yandan taşıyor."
        case .tiltRising: return "Sayfa eğik görünüyor: satırlar sağa doğru yükseliyor."
        case .tiltFalling: return "Sayfa eğik görünüyor: satırlar sağa doğru alçalıyor."
        }
    }

    /// Ne yapılacağı. `fast`: hareket takibi kameranın hızlı kaydırıldığını ölçtü (blok bozulmasının nedeni hızsa "daha yavaş", değilse "sabit tutun")
    func advice(fast: Bool = false) -> String {
        switch self {
        case .damaged: return fast ? "Kamerayı daha yavaş kaydırın." : "Kamerayı her yerde bir iki saniye sabit tutun."
        case .motion: return "Kamerayı daha yavaş kaydırın, her yerde kısa bir an durun."
        case .focus: return "Kamera ile sayfa arasındaki mesafeyi biraz değiştirip sabit tutun."
        case .tooClose: return "Kamerayı sayfadan biraz uzaklaştırın."
        case .glare: return "Kameranın ya da sayfanın açısını biraz değiştirin."
        case .noText: return "Kamerayı sayfaya doğrultun."
        case .small: return "Kamerayı sayfaya biraz yaklaştırın."
        case .cutLeft: return "Kamerayı biraz sola kaydırın."
        case .cutRight: return "Kamerayı biraz sağa kaydırın."
        case .overflow: return "Kamerayı sayfadan biraz uzaklaştırın."
        case .tiltRising: return "Kamerayı saat yönünün tersine biraz çevirin."
        case .tiltFalling: return "Kamerayı saat yönünde biraz çevirin."
        }
    }

    /// Tek başına söylenen uyarı: durum ve ne yapılacağı
    func sentence(fast: Bool = false) -> String {
        return what + " " + advice(fast: fast)
    }

    /// İkinci neden olarak söylenişi: "Ayrıca bazı karelerde …."
    var also: String {
        switch self {
        case .damaged: return "blok bozulması var"
        case .motion: return "hareket bulanıklığı var"
        case .focus: return "yazı net değil"
        case .tooClose: return "kamera çok yakın"
        case .glare: return "ışık parlaması var"
        case .noText: return "yazı görünmüyor"
        case .small: return "yazı çok küçük"
        case .cutLeft: return "yazı solda kesiliyor"
        case .cutRight: return "yazı sağda kesiliyor"
        case .overflow: return "yazı kadraja sığmıyor"
        case .tiltRising, .tiltFalling: return "sayfa eğik"
        }
    }

    /// Asıl neden, varsa ikinci neden ve asıl nedene özgü öneri: "Görüntüde blok bozulmaları var. Ayrıca bazı karelerde yazı net değil. Kamerayı her
    /// yerde bir iki saniye sabit tutun." İki neden tek sözcükte birleştirilmez: hangisinin baskın olduğu duyulur.
    static func faultText(_ first: ShotIssue, second: ShotIssue? = nil, fast: Bool = false) -> String {
        var text = first.what
        if let second = second { text += " Ayrıca bazı karelerde \(second.also)." }
        return text + " " + first.advice(fast: fast)
    }

    // MARK: Karenin hükmü

    /// Satırların ortanca eğimi bu açıyı (derece) aşarsa sayfa eğik sayılır
    static let tiltLimit = 15.0
    /// Net olmayan yazı kadrajın bu oranını dolduruyorsa neden "çok yakın"dır (bkz. `FramingCoach`: aynı eşik)
    static let closeFill = 0.7

    /// Bir karenin sorunu; yoksa nil.
    /// - `damaged`: kare bloklaşmış. `unreadable`: karede yazı okunamadı (ritmin "bulanık" hükmü). `still`: kamera o anda durgundu.
    /// - `advice`: piksel ölçüsünden gelen kadraj önerisi (bkz. `GuidanceAdvisor`); ölçülemediyse nil. `tilt`: satırların ortanca eğimi (derece).
    static func judge(damaged: Bool, unreadable: Bool, still: Bool, advice: GuidanceDecision?, tilt: Double?) -> ShotIssue? {
        if damaged { return .damaged }
        if unreadable {
            // Yazı okunamadı: neden? Kamera bir şeye bakmıyorsa hareket de etse "yazı yok"tur
            if let decision = advice, decision.advice == .noText { return .noText }
            if !still { return .motion }
            guard let decision = advice else { return .focus }
            switch decision.advice {
            case .glare: return .glare
            case .closer: return .small
            case .farther: return .tooClose
            case .blurry: return decision.fill >= closeFill ? .tooClose : .focus
            case .moveLeft: return .cutLeft
            case .moveRight: return .cutRight
            case .noText: return .noText
            case .moveUp, .moveDown, .ok: return .focus
            }
        }
        // Kare okunuyor: yalnız gerçek kenar kesiği, kadraja sığmama ve eğiklik söylenir (okunan yazıda küçüklük, parlama ve netlik aranmaz)
        if let decision = advice {
            switch decision.advice {
            case .farther: return .overflow
            case .moveLeft: return .cutLeft
            case .moveRight: return .cutRight
            default: break
            }
        }
        if let tilt = tilt, abs(tilt) >= tiltLimit { return tilt > 0 ? .tiltRising : .tiltFalling }
        return nil
    }

    // MARK: Sayfanın hükmü

    /// İkinci neden, birincinin en az bu oranı kadar görüldüyse "ayrıca" diye eklenir; azsa hiç söylenmez (tek ve net bir neden duyulsun)
    static let secondShare = 0.6
    /// Kadraj ipucu için: okunan karelerin en az bu oranında ve en az bu kadar karede görülmeli
    static let hintShare = 0.5
    static let hintMinFrames = 4

    /// Sayıma göre en çok görülen kusur ve (ona yakın sayıda görüldüyse) ikincisi. Eşitlikte `allCases` sırası önceliktir.
    static func mainFaults(_ counts: [ShotIssue: Int]) -> (first: ShotIssue, second: ShotIssue?)? {
        var ranked: [(issue: ShotIssue, count: Int, order: Int)] = []
        for (order, issue) in allCases.enumerated() where issue.isFault {
            let count = counts[issue] ?? 0
            if count > 0 { ranked.append((issue: issue, count: count, order: order)) }
        }
        ranked.sort { $0.count != $1.count ? $0.count > $1.count : $0.order < $1.order }
        guard let first = ranked.first else { return nil }
        let need = Double(first.count) * secondShare
        let second = ranked.dropFirst().first(where: { Double($0.count) >= need })
        return (first.issue, second?.issue)
    }

    /// Okunan (`valid`) karelerde baskın kadraj ipucu: karelerin en az yarısında görülen, en sık olanı. İki yöne eğiklik birbirini götürür.
    static func mainHint(_ counts: [ShotIssue: Int], valid: Int) -> ShotIssue? {
        guard valid >= hintMinFrames else { return nil }
        let need = max(hintMinFrames, Int((Double(valid) * hintShare).rounded(.up)))
        var best: ShotIssue?
        var bestCount = 0
        for issue in allCases where !issue.isFault {
            let count = counts[issue] ?? 0
            if count >= need && count > bestCount {
                best = issue
                bestCount = count
            }
        }
        return best
    }

    /// Günlük için döküm: "blok bozulması 6, netlik sorunu 2, yazı solda kesik 5"
    static func logText(_ counts: [ShotIssue: Int]) -> String {
        var parts: [String] = []
        for issue in allCases {
            let n = counts[issue] ?? 0
            if n == 0 { continue }
            var label = issue.name
            if issue == .tiltRising { label += " (sağa yükselen)" }
            if issue == .tiltFalling { label += " (sağa alçalan)" }
            parts.append(label + " " + String(n))
        }
        return parts.isEmpty ? "yok" : parts.joined(separator: ", ")
    }
}

/// Yazı satırlarının eğimi (Vision köşe noktalarından). Saf mantık.
enum TextTilt {
    /// Eğimi ölçülecek satır en az bu kadar geniş olmalı (kadraj eninin oranı): kısa satırda (şık harfi, numara) açı güvenilmez
    static let minWidth = 0.15
    /// Hüküm için en az bu kadar satır gerekir
    static let minLines = 4

    /// Bir satırın eğimi (derece): artı = satır sağa doğru yükseliyor. Noktalar Vision ölçüsündedir (0–1, başlangıç sol alt); `aspect`: görüntünün
    /// en / boy oranı (ölçü birimleri eşitlensin diye)
    static func angle(topLeft: CGPoint, topRight: CGPoint, aspect: Double) -> Double {
        let dx = Double(topRight.x - topLeft.x) * aspect
        let dy = Double(topRight.y - topLeft.y)
        guard dx != 0 || dy != 0 else { return 0 }
        return atan2(dy, dx) * 180 / Double.pi
    }

    /// Satırların ortanca eğimi; yeterli geniş satır yoksa nil
    static func median(_ lines: [(angle: Double, width: Double)]) -> Double? {
        let angles = lines.filter { $0.width >= minWidth }.map { $0.angle }.sorted()
        guard angles.count >= minLines else { return nil }
        let middle = angles.count / 2
        return angles.count % 2 == 1 ? angles[middle] : (angles[middle - 1] + angles[middle]) / 2
    }
}
