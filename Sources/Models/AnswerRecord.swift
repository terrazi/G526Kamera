import Foundation

/// Gemini'nin verdiği tek bir cevap: "Soru 1, Denizli, Örgütsel Davranış"
struct AnswerRecord: Identifiable, Equatable {
    let number: Int
    /// Şık sözcüğü (A=Adana, B=Bursa, C=Ceyhan, D=Denizli, E=Erzurum)
    let option: String
    /// Doğru cevabın metni
    let text: String
    /// Kulaklıktan okunan cümle
    let spoken: String
    /// 0: bölümün kendi cevabı. 1…3: aynı numaralı FARKLI bir sorunun cevabı ("Başka Bölüm 1"; bkz. `OtherSections`)
    var other: Int = 0
    /// Soru izi: sorunun başı ve A şıkkının başı (bkz. `QuestionTrace`); Gemini vermediyse ya da eski kayıtsa boş
    var trace: String = ""

    var id: Int { return number }
    /// Aynı numaralı kayıtlarla karşılaştırılan cevap: şık ve metin (çözülemediyse okunan cümlenin numarasız kısmı)
    var answerKey: String {
        return option.isEmpty ? TranscriptLine.bare(spoken, number: number, other: other) : option + " " + text
    }
}

/// Seslendirilecek metnin son düzeltmesi: değerin hemen önündeki eksi işareti "eksi" diye okunur ("-39" → "eksi 39", "-x + 3" → "eksi x + 3").
/// Telefonun sesi tireyi çoğu zaman hiç okumaz: cevap "-39" iken "39" duyulur. Satır başında ya da boşluk / noktalama / karşılaştırma işaretinden
/// sonra gelen ve ardında rakam, kök, parantez ya da tek harfli değişken olan tire eksi sayılır; "3-5" gibi aralıklara, "2020 - 2021" gibi ayraç
/// tirelerine ve sözcüklerin önündeki tireye dokunulmaz. Ekranda ve cevaplar dosyasında işaret "-" olarak kalır.
enum SpokenText {
    private static let minus = try? NSRegularExpression(pattern: "(?<![^\\s,;:(=<>])[-−–](?=\\d|√|\\(|\\p{L}(?!\\p{L}))", options: [])
    /// İşaret dizisinde tek başına duran işaretler ("+, +, -" → "artı, artı, eksi"): önünde metnin başı ya da virgül, ardında virgül ya da metnin sonu
    private static let lonePlus = try? NSRegularExpression(pattern: "(?:(?<=,\\s)|(?<=,)|^)\\+(?=\\s*(?:,|$))", options: [])
    private static let loneMinus = try? NSRegularExpression(pattern: "(?:(?<=,\\s)|(?<=,)|^)[-−–](?=\\s*(?:,|$))", options: [])

    static func forVoice(_ text: String) -> String {
        guard text.contains(where: { $0 == "-" || $0 == "−" || $0 == "–" || $0 == "+" }) else { return text }
        var result = text
        for (pattern, word) in [(lonePlus, "artı"), (loneMinus, "eksi"), (minus, "eksi ")] {
            guard let pattern = pattern else { continue }
            let whole = NSRange(result.startIndex..<result.endIndex, in: result)
            result = pattern.stringByReplacingMatches(in: result, options: [], range: whole, withTemplate: word)
        }
        return result
    }
}

/// Gemini cevabının satırını çözer: "[Soru No], [Şık], [Doğru Cevap]" (ayraç virgül, tire ya da iki nokta olabilir; "Soru: 3", "Soru No 3" ve
/// "5. soru, Denizli" de çözülür)
enum AnswerParser {
    struct Parsed: Equatable {
        var number: Int?
        var option: String
        var text: String
        /// Okunacak cümle: numara ve şık çözüldüyse düzenli "Soru N, Şık, Cevap", çözülemediyse temizlenmiş ham satır
        var spoken: String
        /// Satırın sonundaki soru izi ("… || sorunun başı || A şıkkının başı"); yoksa boş. Okunmaz ve dosyaya yazılmaz (bkz. `QuestionTrace`)
        var trace: String = ""
    }

    private static let separators: Set<Character> = [",", "-", "–", "—", "−", ":", ";"]
    /// Tire, uzun tireler ve eksi işareti (U+2212): cevabın önünde ayraç da olabilir, eksi işareti de (bkz. `answerText`)
    private static let dashes: Set<Character> = ["-", "–", "—", "−"]

    /// Metin, önüne eksi işareti gelebilecek bir değerle mi başlıyor: rakam, kök, parantez ya da tek harfli değişken ("x", "a/b", "x + 3").
    /// İki ya da daha çok harfle başlayan metin sözcüktür ("- Örgütsel Davranış"): önündeki tire ayraçtır.
    static func startsSigned(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        if first.isNumber || first == "√" || first == "(" { return true }
        guard first.isLetter else { return false }
        let second = text.dropFirst().first
        return !(second?.isLetter ?? false)
    }

    /// Cevap bir işaret dizisi mi ("+, +, −": a, b ve c sayılarının işaretleri)? Öyleyse baştaki ve sondaki eksi ayraç sanılıp atılmaz (gerçek
    /// sınama 29.11.2026, ALES: cevap "+, +, −" iken "+, +" yazıldı). Eksiler "-" olur, işaretler virgülle ayrılır. İşaret dizisi değilse `nil`;
    /// tek bir işaret dizi sayılmaz ("Soru 7, Adana, -" yazımında tire ayraç kalır).
    static func signList(_ tail: Substring) -> String? {
        let body = String(tail).trimmingCharacters(in: CharacterSet(charactersIn: ",:;").union(.whitespacesAndNewlines))
        guard body.range(of: "^[+\\-–—−](?:\\s*[,;]?\\s*[+\\-–—−])+$", options: .regularExpression) != nil else { return nil }
        return body.filter { $0 == "+" || dashes.contains($0) }.map { $0 == "+" ? "+" : "-" }.joined(separator: ", ")
    }

    /// Şık sözcüğünden sonraki cevap metni: baştaki ve sondaki ayraçlar atılır. Değerin hemen önünde (arada boşluk olmadan) duran tire ayraç değil
    /// eksi işaretidir ve korunur: "Soru 10, Ceyhan, -39" → "-39", "Soru 9, Bursa, -x + 3" → "-x + 3". (Gerçek sınama 26.11.2026, ALES 2023/3:
    /// cevabı -39 ve -1/3 olan sorular "39" ve "1/3" diye yazılıp okundu; kullanıcı 30.11.2026: "program eksileri tanımıyor".) Eksi hangi işaretle
    /// yazılırsa yazılsın ("-", "–", "−") "-" olarak yazılır. "Soru 4 - Denizli - 39" ve "Soru 4-Denizli-39" yazımlarında tire ayraçtır.
    /// `cut`: şık sözcüğünü bitiren ayracın yeri.
    static func answerText(_ rest: String, cut: String.Index) -> String {
        let tail = rest[rest.index(after: cut)...]
        if let signs = signList(tail) { return signs }
        let body = tail.drop(while: { $0.isWhitespace || separators.contains($0) })
        let text = String(body).trimmingCharacters(in: CharacterSet(charactersIn: ",-–—−:; ").union(.whitespacesAndNewlines))
        guard startsSigned(text) else { return text }
        let lead = tail[tail.startIndex..<body.startIndex]
        if let last = lead.last, dashes.contains(last) { return "-" + text }                 // ", -39" ya da ",-39"
        if lead.isEmpty, dashes.contains(rest[cut]), cut > rest.startIndex, rest[rest.index(before: cut)].isWhitespace {
            return "-" + text                                                                // "Ceyhan -39": tire sözcükten ayrı, değere bitişik
        }
        return text
    }

    static func parse(_ raw: String) -> Parsed {
        // Soru izi cevap satırından ayrılır: cevabın kendisi "||" işaretine kadardır
        let whole = firstLine(of: cleaned(raw))
        guard let mark = whole.range(of: QuestionTrace.separator) else { return parseAnswer(whole) }
        var parsed = parseAnswer(String(whole[whole.startIndex..<mark.lowerBound]).trimmed)
        let pieces = QuestionTrace.parts(String(whole[mark.upperBound...]))
        parsed.trace = QuestionTrace.make(stem: pieces.stem, option: pieces.option)
        return parsed
    }

    private static func parseAnswer(_ line: String) -> Parsed {
        var number: Int?
        var rest = line
        if let head = line.range(of: "^\\s*(?:soru(?:\\s*(?:no|numara|numarası))?\\s*[:\\.\\-–—]?\\s*)?(\\d+)\\s*[\\.\\)]?(?:\\s*soru(?:su)?\\b)?", options: [.regularExpression, .caseInsensitive]) {
            number = Int(line[head].filter { $0.isNumber })
            rest = String(line[head.upperBound...])
        }
        let trimmedRest = rest.drop(while: { $0.isWhitespace || separators.contains($0) })
        let lead = rest[rest.startIndex..<trimmedRest.startIndex]
        rest = String(trimmedRest)
        // Şıksız sorunun eksi cevabı: "Soru 3, -5" ("Soru 3-5" ve "Soru 3 - 5" yazımlarında tire ayraçtır; şık harfi eksi sayılmaz: "Soru 4 -A")
        if let number = number, let first = rest.first, first.isNumber, lead.count > 1, let last = lead.last, dashes.contains(last) {
            let value = "-" + rest.trimmed
            return Parsed(number: number, option: value, text: "", spoken: "Soru \(number), \(value)")
        }

        var option = rest.trimmed
        var text = ""
        if let cut = rest.firstIndex(where: { separators.contains($0) }) {
            option = String(rest[rest.startIndex..<cut]).trimmed
            text = answerText(rest, cut: cut)
        }

        var spoken = line
        if let number = number, !option.isEmpty {
            spoken = "Soru \(number), \(option)" + (text.isEmpty ? "" : ", \(text)")
        } else if number == nil, !option.isEmpty, !text.isEmpty {
            spoken = "\(option), \(text)"
        }
        return Parsed(number: number, option: option, text: text, spoken: spoken)
    }

    /// Birden çok satırlı cevap (bir sayfadaki sorular): her dolu satır ayrı çözülür; çözülemeyen (boş) satırlar atılır, aynı numara ikinci kez
    /// gelirse ilki kalır. Gemini'nin sırası korunur.
    static func parseLines(_ raw: String) -> [Parsed] {
        var result: [Parsed] = []
        var seen = Set<Int>()
        for part in cleaned(raw).components(separatedBy: .newlines) {
            let line = part.trimmed
            guard !line.isEmpty, !isNoQuestionLine(line) else { continue }
            let parsed = parse(line)
            guard !parsed.spoken.isEmpty else { continue }
            if let number = parsed.number, !seen.insert(number).inserted { continue }
            result.append(parsed)
        }
        return result
    }

    /// Sayfa kipinde "bu sayfada soru yok" işareti: satır yalnız "SORU YOK" (noktalama ve büyük/küçük harf önemsiz)
    static func isNoQuestionLine(_ line: String) -> Bool {
        let bare = line.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces)).lowercased()
        return bare == "soru yok"
    }

    /// Ham cevapta sayfanın soru içermediği bildirilmiş mi
    static func isNoQuestion(_ raw: String) -> Bool {
        return cleaned(raw).components(separatedBy: .newlines).contains { isNoQuestionLine($0.trimmed) }
    }

    /// Cevap cümlesi, kaydedilen numarayla: "Soru N, Şık, Cevap". Şık çözülemediyse ham satırın başına numara eklenir.
    static func spokenLine(number: Int, option: String, text: String, fallback: String) -> String {
        if option.isEmpty { return "Soru \(number), \(fallback)" }
        return "Soru \(number), \(option)" + (text.isEmpty ? "" : ", \(text)")
    }

    /// Biçim işaretlerini (yıldız, ters tırnak, köşeli parantez, başlık) atar
    private static func cleaned(_ raw: String) -> String {
        let junk = CharacterSet(charactersIn: "*`[]#_")
        return raw.components(separatedBy: junk).joined()
    }

    private static func firstLine(of text: String) -> String {
        for part in text.components(separatedBy: .newlines) {
            let line = part.trimmed
            if !line.isEmpty { return line }
        }
        return ""
    }
}
