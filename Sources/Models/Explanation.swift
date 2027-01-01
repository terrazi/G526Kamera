import Foundation

/// Geniş açıklama bölümü (kullanıcı isteği 2027-01-01): çoktan seçmeli cevap değil, sorunun ve konusunun birkaç dakikalık, en geniş ve
/// kapsamlı açıklaması. Soru kamerayla çekilir ya da (Ayarlar > Geniş açıklama'da açıksa) iPhone'un Lightning girişine takılı kablosuz yaka
/// mikrofonundan sesle okunur. Açıklama kulaklıktan Ayarlar'da seçilen sayıda okunur ve kayıt klasörünün `Aciklamalar` alt klasörüne yazılır.
enum ExplanationSource: Equatable {
    case camera
    case voice

    var title: String {
        switch self {
        case .camera: return "kamerayla çekilen soru"
        case .voice: return "yaka mikrofonuyla sorulan soru"
        }
    }
}

/// Açıklama metniyle ilgili saf yardımcılar (sınanabilir)
enum ExplanationText {
    /// Görüntüde ya da seste soru bulunamayınca Gemini'nin yazdığı tek satır
    static let unreadable = "SORU OKUNAMADI"
    /// Kayıt klasöründe açıklamaların alt klasörü
    static let folderName = "Aciklamalar"
    /// Sesle sorulan soruyu bitiren sözcükler (kaydın SON sözcüğü olmalı; bkz. `TriggerDetector`)
    static let voiceTriggers = ["Açıkla", "Cevapla", "Gönder"]
    /// Okumada bir parçanın en uzun boyu (harf): uzun paragraf cümle sonlarından bölünür; ilk parça çabuk başlar, durdurunca çabuk susar
    static let chunkLimit = 600

    /// Gemini "SORU OKUNAMADI" dedi mi (başka metin yoksa)
    static func isUnreadable(_ text: String) -> Bool {
        return fold(text.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".!"))) == fold(unreadable)
    }

    /// Büyük/küçük harf ve Türkçe harf farkı (I/ı/İ/i, ö/o…) yok sayılır
    private static func fold(_ text: String) -> String {
        return text.lowercased(with: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "tr_TR"))
    }

    /// Sesli okumaya uygun metin: markdown işaretleri (yıldız, diyez, alt çizgi, ters tırnak, madde işaretleri) atılır, fazla boş satırlar
    /// teke iner. Sözcüklere ve noktalamaya dokunulmaz.
    static func clean(_ raw: String) -> String {
        var lines: [String] = []
        for rawLine in raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            // Başlık işaretleri ("## Başlık") ve madde işaretleri ("- ", "* ", "• ")
            while line.hasPrefix("#") { line.removeFirst() }
            for bullet in ["- ", "* ", "• ", "– ", "— "] where line.hasPrefix(bullet) {
                line.removeFirst(bullet.count)
                break
            }
            line = line.replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
            // Tek yıldızla vurgulanmış sözcük ("*önemli*"): yıldızlar atılır; çarpma işareti gibi boşluklu yıldızlar kalır
            line = line.replacingOccurrences(of: "\\*(\\S[^*]*\\S|\\S)\\*", with: "$1", options: .regularExpression)
            lines.append(line.trimmingCharacters(in: .whitespaces))
        }
        var out: [String] = []
        for line in lines {
            if line.isEmpty {
                if let last = out.last, !last.isEmpty { out.append("") }
            } else {
                out.append(line)
            }
        }
        while out.last == "" { out.removeLast() }
        return out.joined(separator: "\n")
    }

    /// Okunacak parçalar: her paragraf (satır) bir parça; `limit` harften uzun paragraf cümle sonlarından bölünür (tek cümle çok uzunsa
    /// virgülden, o da yoksa sözcük sınırından). Parçalar birleşince metnin bütün sözcükleri yerindedir.
    static func chunks(_ text: String, limit: Int = chunkLimit) -> [String] {
        var out: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            let p = paragraph.trimmed
            guard !p.isEmpty else { continue }
            if p.count <= limit {
                out.append(p)
                continue
            }
            var current = ""
            for sentence in sentences(p) {
                if current.isEmpty {
                    current = sentence
                } else if current.count + 1 + sentence.count <= limit {
                    current += " " + sentence
                } else {
                    out.append(contentsOf: split(current, limit: limit))
                    current = sentence
                }
            }
            if !current.isEmpty { out.append(contentsOf: split(current, limit: limit)) }
        }
        return out
    }

    /// Cümle cümle okuma (Ayarlar > "Cümleler arası bekleme" açıkken): her cümle ayrı parça; `limit` harften uzun cümle virgülden ya da
    /// sözcük sınırından bölünür. Parçalar birleşince metnin bütün sözcükleri yerindedir.
    static func sentenceParts(_ text: String, limit: Int = chunkLimit) -> [String] {
        var out: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            let p = paragraph.trimmed
            guard !p.isEmpty else { continue }
            for sentence in sentences(p) { out.append(contentsOf: split(sentence, limit: limit)) }
        }
        return out
    }

    /// Cümleler arası bekleme yazısı: "yok", "1 sn", "1,5 sn"
    static func pauseLabel(_ seconds: Double) -> String {
        guard seconds > 0 else { return "yok" }
        let whole = seconds.rounded() == seconds
        return (whole ? String(Int(seconds)) : String(format: "%.1f", seconds).replacingOccurrences(of: ".", with: ",")) + " sn"
    }

    /// Paragrafı cümlelere ayırır (nokta, soru ve ünlem işaretinden sonra gelen boşlukta)
    private static func sentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var previous: Character = " "
        for ch in text {
            if ch == " ", [".", "?", "!", "…"].contains(previous), !current.trimmed.isEmpty {
                result.append(current.trimmed)
                current = ""
            } else {
                current.append(ch)
            }
            previous = ch
        }
        if !current.trimmed.isEmpty { result.append(current.trimmed) }
        return result
    }

    /// Tek başına `limit`ten uzun cümle: virgülden ya da sözcük sınırından bölünür
    private static func split(_ text: String, limit: Int) -> [String] {
        guard text.count > limit else { return [text] }
        var out: [String] = []
        var current = ""
        for word in text.split(separator: " ").map(String.init) {
            if current.isEmpty {
                current = word
            } else if current.count + 1 + word.count <= limit {
                current += " " + word
            } else {
                out.append(current)
                current = word
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Dosya adının tarih kısmı (yerel saat): "2027-01-01-154012"
    static func fileBaseName(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: date)
    }

    /// Metin dosyasının içeriği: başlık satırları, (sesle sorulduysa) telefonun anladığı soru metni ve açıklama
    static func fileText(explanation: String, source: ExplanationSource, model: String, dictation: String, date: Date,
                         timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "tr_TR")
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMMM yyyy HH:mm"
        var text = "Geniş açıklama: \(source.title)\nTarih: \(formatter.string(from: date))\n"
        if !model.isEmpty { text += "Model: \(model)\n" }
        let heard = dictation.trimmed
        if source == .voice, !heard.isEmpty { text += "\nSorulan soru (telefonun anladığı metin):\n\(heard)\n" }
        text += "\nAÇIKLAMA\n\n" + explanation.trimmed + "\n"
        return text
    }
}

/// Geniş açıklama bölümünün kulaklıktan söylenen cümleleri (kısa tutulur: kullanıcı kararı 2026-11-17, uyarılar kısa olmalı)
enum ExplanationSay {
    static let cameraStart = "Açıklama. Soruyu kameraya gösterin."
    static let captured = "Soru alındı. Açıklama hazırlanıyor."
    static let preparing = "Açıklama hazırlanıyor."
    static let voiceStart = "Soruyu okuyun. Bitince açıkla deyin."
    static let voiceTaken = "Soru alındı. Açıklama hazırlanıyor."
    static let again = "Açıklama yeniden okunuyor."
    static let done = "Açıklama bitti."
    static let unreadable = "Soru okunamadı. Yeniden deneyin."
    static let captureFailed = "Çekim olmadı."
    static let failed = "Açıklama alınamadı."
    static let noSound = "Ses alınamadı."
}
