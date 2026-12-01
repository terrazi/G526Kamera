import Foundation

/// Aynı numarayla gelen iki cevap aynı soruya mı ait
enum SameQuestion: Equatable {
    case same, different, unsure
}

/// Soru izi: Gemini'nin her cevap satırının sonuna yazdığı, sorunun kitapçıkta numarasından hemen sonra basılı ilk sözcükleri ve A şıkkının başı
/// ("… || Aşağıdakilerden hangisi yönetimin işlevlerinden || Planlama"). Kulaklıktan okunmaz, cevaplar dosyasına yazılmaz; yalnız aynı numaralı
/// yeni bir cevap geldiğinde "bu aynı soru mu, başka bölümün sorusu mu" kararını verir (kullanıcı kararı 2026-12-01: birinci bölüm bitmeden ikinci
/// bölümün soruları taranınca aynı numaralı cevaplar birbirinin üzerine yazılıyordu; soru aynıysa yeni cevap eskisinin yerine geçmeli, farklıysa
/// ikisi de saklanmalı). Karşılaştırma harf harf değil benzerlikle yapılır: Gemini aynı satırı iki taramada küçük farklarla okuyabilir.
enum QuestionTrace {
    static let separator = "||"
    /// Bundan kısa (harf ve rakam sayısı) soru başı karşılaştırılmaz: iz yok sayılır
    static let minStem = 4
    /// Benzerlik ardışık üç harflik öbeklerle ölçülür (iki harflik öbekler Türkçede ilgisiz cümlelerde bile yarı yarıya tutuyor)
    static let gram = 3
    /// Soru başları bu benzerliğin üstündeyse aynı, `differentBelow` altındaysa farklı sayılır; arası kararsızdır
    static let sameAbove = 0.6
    static let differentBelow = 0.3
    /// Biri ötekinin içinde geçiyorsa (bir taramada sorunun başı kesik okunmuşsa) aynı sayılır: kısa olanın bu kadarı ötekinde bulunmalı
    static let containedAbove = 0.85
    static let containedMin = 10
    static let containedBelow = 0.45
    /// A şıkkı bu benzerliğin altındaysa şıklar farklıdır (kısa şıklarda birebir eşitlik aranır, bkz. `shortOption`)
    static let optionDifferentBelow = 0.3
    static let shortOption = 4

    /// Cevap satırının "||" sonrası: soru başı ve (varsa) A şıkkının başı
    static func parts(_ trace: String) -> (stem: String, option: String) {
        let pieces = trace.components(separatedBy: separator).map { $0.trimmed }
        return (pieces.first ?? "", pieces.count > 1 ? pieces[1] : "")
    }

    static func make(stem: String, option: String) -> String {
        let head = stem.trimmed
        let tail = option.trimmed
        return tail.isEmpty ? head : head + " " + separator + " " + tail
    }

    /// Karşılaştırma için sadeleştirme: küçük harf, Türkçe harfler ve işaretler düzleştirilir, yalnız harf ve rakam kalır ("İnsan sabah, ayna…" → "insansabahayna")
    static func normalized(_ text: String) -> String {
        let plain = text.replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "İ", with: "i")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var kept = String.UnicodeScalarView()
        for scalar in plain.unicodeScalars where CharacterSet.alphanumerics.contains(scalar) { kept.append(scalar) }
        return String(kept)
    }

    /// İki sadeleştirilmiş metnin benzerliği: ortak üç harflik öbeklerin oranı (`dice`: iki metnin toplamına göre, `contained`: kısa olana göre).
    /// Öbek boyundan kısa metinlerde birebir eşitliğe bakılır.
    static func likeness(_ a: String, _ b: String) -> (dice: Double, contained: Double) {
        let x = Array(a)
        let y = Array(b)
        guard x.count >= gram, y.count >= gram else {
            let equal: Double = !a.isEmpty && a == b ? 1 : 0
            return (equal, equal)
        }
        var counts: [String: Int] = [:]
        for index in 0...(x.count - gram) { counts[String(x[index..<(index + gram)]), default: 0] += 1 }
        var shared = 0
        for index in 0...(y.count - gram) {
            let key = String(y[index..<(index + gram)])
            if let left = counts[key], left > 0 {
                counts[key] = left - 1
                shared += 1
            }
        }
        let first = x.count - gram + 1
        let second = y.count - gram + 1
        return (Double(2 * shared) / Double(first + second), Double(shared) / Double(min(first, second)))
    }

    /// İki iz aynı soruya mı ait. İzlerden biri yoksa (boş ya da çok kısa) `nil`: karar verilemez.
    /// Soru başları benziyorsa aynı sorudur; ancak A şıkları açıkça farklıysa farklı sorudur ("… işleminin sonucu kaçtır?" gibi kalıp sorular iki
    /// bölümde de aynı başlayabilir). Soru başları benzemiyorsa ya da yarı yarıya benzeyip A şıkları farklıysa farklı sorudur. Arada kalırsa kararsızdır.
    static func compare(_ a: String, _ b: String) -> SameQuestion? {
        let first = parts(a)
        let second = parts(b)
        let stemA = normalized(first.stem)
        let stemB = normalized(second.stem)
        guard stemA.count >= minStem, stemB.count >= minStem else { return nil }
        let stem = likeness(stemA, stemB)
        let optionA = normalized(first.option)
        let optionB = normalized(second.option)
        var optionDiffers = false
        if !optionA.isEmpty, !optionB.isEmpty {
            optionDiffers = min(optionA.count, optionB.count) < shortOption ? optionA != optionB
                                                                              : likeness(optionA, optionB).dice < optionDifferentBelow
        }
        let stemSame = stem.dice >= sameAbove || (stem.contained >= containedAbove && min(stemA.count, stemB.count) >= containedMin)
        if stemSame { return optionDiffers ? .different : .same }
        if optionDiffers || (stem.dice < differentBelow && stem.contained < containedBelow) { return .different }
        return .unsure
    }
}

/// Aynı numaralı FARKLI soruların saklanması (kullanıcı kararları 2026-12-01). Bölümün kendi cevabı yerinde kalır; aynı numarayla gelen başka bir
/// soru "Başka Bölüm 1", "Başka Bölüm 2", "Başka Bölüm 3" diye ayrıca saklanır (dört bölümlü sınavda en çok üç tane). Aynı soru yeniden taranıp
/// farklı cevap alırsa yeni satır açılmaz: yeni cevap eskisinin üzerine yazılır.
enum OtherSections {
    static let limit = 3

    enum Place: Equatable {
        /// Bölümün kendi cevabı (`replacing`: bu numaranın kayıtlı cevabı vardı, yenisiyle değişir)
        case main(replacing: Bool)
        /// Başka bölümün sorusu (`slot`: 1…3; `replacing`: o sıradaki kayıt aynı soruydu, cevabı yenisiyle değişir)
        case other(slot: Int, replacing: Bool)
    }

    /// Aynı numarayla kayıtlı bir cevap: `other` 0 ise bölümün kendi cevabı, 1…3 ise başka bölüm kaydı
    struct Known: Equatable {
        var other: Int
        var trace: String
        var answer: String
    }

    /// Dosyada satırın başına yazılan ad ("Başka Bölüm 1") ve kulaklıktan okunan ek (", başka bölüm 1")
    static func title(_ slot: Int) -> String { return "Başka Bölüm \(slot)" }
    static func spokenSuffix(_ slot: Int) -> String { return ", başka bölüm \(slot)" }

    /// Yeni gelen cevabın yeri. Sıra:
    /// 1. Bu numaranın kaydı yoksa bölümün kendi cevabıdır.
    /// 2. Soru, kayıtlılardan biriyle AYNI ise o kaydın cevabı yenilenir (aynı soru ikinci kez okutulup farklı cevap alındıysa üzerine yazılır).
    /// 3. Yeni cevabın ya da bölümün kendi cevabının izi yoksa karşılaştırma yapılamaz: eski davranış, bölümün cevabı yenilenir.
    /// 4. Kararsızsa ve cevap da aynıysa aynı soru sayılır (kaybedilecek bir şey yoktur).
    /// 5. Geri kalan her durumda soru farklıdır: boş bir "başka bölüm" sırasına yazılır (hiçbir cevap kaybolmaz).
    /// 6. Üç sıra da doluysa eski davranış: bölümün cevabı yenilenir.
    static func place(trace: String, answer: String, known: [Known]) -> Place {
        let others = known.filter { $0.other > 0 }.sorted { $0.other < $1.other }
        func verdict(_ item: Known) -> SameQuestion? {
            return trace.isEmpty || item.trace.isEmpty ? nil : QuestionTrace.compare(trace, item.trace)
        }
        func sameAnswer(_ item: Known) -> Bool {
            let mine = QuestionTrace.normalized(answer)
            return !mine.isEmpty && mine == QuestionTrace.normalized(item.answer)
        }
        guard let main = known.first(where: { $0.other == 0 }) else {
            if let match = others.first(where: { verdict($0) == .same }) { return .other(slot: match.other, replacing: true) }
            return .main(replacing: false)
        }
        let mainVerdict = verdict(main)
        if mainVerdict == .same { return .main(replacing: true) }
        if let match = others.first(where: { verdict($0) == .same }) { return .other(slot: match.other, replacing: true) }
        guard let judged = mainVerdict else { return .main(replacing: true) }
        if judged == .unsure, sameAnswer(main) { return .main(replacing: true) }
        if let match = others.first(where: { verdict($0) != .different && sameAnswer($0) }) { return .other(slot: match.other, replacing: true) }
        if let free = (1...limit).first(where: { slot in !others.contains { $0.other == slot } }) { return .other(slot: free, replacing: false) }
        return .main(replacing: true)
    }
}

/// Cevaplar dosyasının ("cevaplar.txt") satırı (kullanıcı kararı 2026-12-01): cevabın hangi bölüme ait olduğu satırın başında yazar.
/// - Bölümlü sınavda bölümün kendi cevabı: "1. Bölüm - 7. Soru / Bursa / 1/2"
/// - Bölümsüz sınavda: "7. Soru / Bursa / 1/2"
/// - Aynı numaralı başka bir soru: "Başka Bölüm 1 - 7. Soru / Erzurum / Arıların polen taşıması"
/// Kulaklıktan okunan cümle değişmez ("Soru 7, Bursa, 1/2"). Eski biçimde yazılmış dosyalar ("Soru 7, Bursa, 1/2") da okunur.
enum TranscriptLine {
    struct Entry: Equatable {
        var section: Int = 0
        var other: Int = 0
        var number: Int
        var option: String = ""
        var text: String = ""
        /// Eski biçimli satırın kendisi ("Soru 7, Bursa, 1/2"); yeni biçimde `nil`
        var legacy: String?
    }

    private static let pattern = try? NSRegularExpression(pattern: "^(?:(\\d+)\\. Bölüm - |Başka Bölüm (\\d+) - )?(\\d+)\\. Soru(?:\\s*/\\s*(.*))?$", options: [])

    static func line(for record: AnswerRecord, section: Int) -> String {
        let head = record.other > 0 ? OtherSections.title(record.other) + " - " : (section > 0 ? "\(section). Bölüm - " : "")
        var body = ""
        if record.option.isEmpty {
            body = bare(record.spoken, number: record.number, other: record.other)
        } else {
            body = record.option + (record.text.isEmpty ? "" : " / " + record.text)
        }
        return head + "\(record.number). Soru" + (body.isEmpty ? "" : " / " + body)
    }

    /// Okunan cümlenin numarasız kısmı: "Soru 7, Bursa, x" → "Bursa, x" (başka bölüm ekinden arındırılır)
    static func bare(_ spoken: String, number: Int, other: Int = 0) -> String {
        var rest = spoken
        let suffix = OtherSections.spokenSuffix(other)
        if other > 0, rest.hasSuffix(suffix) { rest = String(rest.dropLast(suffix.count)) }
        let prefix = "Soru \(number)"
        if rest.hasPrefix(prefix) { rest = String(rest.dropFirst(prefix.count)) }
        return rest.trimmingCharacters(in: CharacterSet(charactersIn: ",:;").union(.whitespacesAndNewlines))
    }

    static func parse(_ raw: String) -> Entry? {
        let line = raw.trimmed
        if let pattern = pattern, let match = pattern.firstMatch(in: line, options: [], range: NSRange(line.startIndex..<line.endIndex, in: line)) {
            func group(_ index: Int) -> String? {
                guard let range = Range(match.range(at: index), in: line) else { return nil }
                return String(line[range])
            }
            guard let number = group(3).flatMap({ Int($0) }) else { return nil }
            var entry = Entry(section: group(1).flatMap { Int($0) } ?? 0, other: group(2).flatMap { Int($0) } ?? 0, number: number)
            let body = (group(4) ?? "").trimmed
            if let cut = body.range(of: " / ") {
                entry.option = String(body[body.startIndex..<cut.lowerBound]).trimmed
                entry.text = String(body[cut.upperBound...]).trimmed
            } else {
                entry.option = body
            }
            return entry
        }
        guard line.hasPrefix("Soru "), let number = Int(line.dropFirst("Soru ".count).prefix(while: { $0.isNumber })) else { return nil }
        return Entry(number: number, legacy: line)
    }

    /// Satırdan cevap kaydı: okunan cümle yeniden kurulur ("Soru 7, Bursa, 1/2"; başka bölüm kaydında sonuna ", başka bölüm 1" eklenir)
    static func record(from entry: Entry) -> AnswerRecord {
        if let legacy = entry.legacy { return AnswerRecord(number: entry.number, option: "", text: "", spoken: legacy) }
        var spoken = "Soru \(entry.number)"
        if !entry.option.isEmpty { spoken += ", \(entry.option)" + (entry.text.isEmpty ? "" : ", \(entry.text)") }
        if entry.other > 0 { spoken += OtherSections.spokenSuffix(entry.other) }
        return AnswerRecord(number: entry.number, option: entry.option, text: entry.text, spoken: spoken, other: entry.other)
    }
}
