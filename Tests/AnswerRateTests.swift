import XCTest
import AVFoundation
@testable import G526CameraDrive

/// Cevap okuma hızı (kullanıcı isteği 2027-01-01): gelen cevaplar ve geniş açıklama Ayarlar'daki hızla okunur, gerekirse aşırı yavaş.
/// %100 önceki sürümlerin hızıdır; programın duyuruları olağan hızda kalır.
@MainActor
final class AnswerRateTests: XCTestCase {
    func testNormalIsTheOldSpeedAndTheRangeGoesVerySlow() {
        XCTAssertEqual(AnswerRate.utteranceRate(percent: 100), AVSpeechUtteranceDefaultSpeechRate, accuracy: 0.0001)
        XCTAssertEqual(AnswerRate.utteranceRate(percent: 10), AVSpeechUtteranceDefaultSpeechRate * 0.1, accuracy: 0.0001)
        XCTAssertEqual(AnswerRate.utteranceRate(percent: 50), AVSpeechUtteranceDefaultSpeechRate * 0.5, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(AnswerRate.utteranceRate(percent: 200), AVSpeechUtteranceMaximumSpeechRate)
        XCTAssertGreaterThan(AnswerRate.utteranceRate(percent: 200), AVSpeechUtteranceDefaultSpeechRate)
        XCTAssertEqual(AnswerRate.clamp(0), 10)
        XCTAssertEqual(AnswerRate.clamp(500), 200)
        XCTAssertEqual(AnswerRate.playbackRate(percent: 100), 1)
        XCTAssertEqual(AnswerRate.playbackRate(percent: 10), 0.5, "Kayıtlı dosya en çok yarı hıza yavaşlar")
        XCTAssertEqual(AnswerRate.playbackRate(percent: 200), 2)
        XCTAssertEqual(AnswerRate.label(100), "%100 (olağan)")
        XCTAssertEqual(AnswerRate.label(20), "%20 (aşırı yavaş)")
        XCTAssertEqual(AnswerRate.label(150), "%150 (hızlı)")
    }

    func testSlowSpeechGetsMoreTimeToRender() {
        XCTAssertEqual(SpeechRenderer.renderLimit(forRate: AVSpeechUtteranceDefaultSpeechRate), SpeechRenderer.timeout, accuracy: 0.01)
        XCTAssertEqual(SpeechRenderer.renderLimit(forRate: AVSpeechUtteranceDefaultSpeechRate * 0.1), SpeechRenderer.timeout * 10, accuracy: 0.01)
        XCTAssertEqual(SpeechRenderer.renderLimit(forRate: AnswerRate.utteranceRate(percent: 200)), SpeechRenderer.timeout, accuracy: 0.01)
    }

    func testTheSettingIsSavedAndClamped() {
        let defaults = UserDefaults(suiteName: "g526.testler.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.answerRatePercent, 100, "Varsayılan önceki sürümlerin hızıdır")
        settings.answerRatePercent = 3
        XCTAssertEqual(settings.answerRatePercent, 10)
        settings.answerRatePercent = 40
        XCTAssertEqual(AppSettings(defaults: defaults).answerRatePercent, 40)
    }

    func testExplanationPartsUseTheAnswerVoiceAndAnnouncementsTheUsualOne() async {
        let usual = FakeEngine()
        let answer = FakeEngine()
        let speaker = HeadphoneSpeaker(isRouteSafe: { false }, engines: { _ in [usual] }, voice: { nil }, answerEngines: { [answer] })
        do {
            try await speaker.speakAnswer("Açıklamanın bir paragrafı.")
        } catch {}
        _ = try? await speaker.speak("Kameraya geçiliyor.", saveAs: nil)
        XCTAssertEqual(answer.calls.map { $0.text }, ["Açıklamanın bir paragrafı."])
        XCTAssertEqual(usual.calls.map { $0.text }, ["Kameraya geçiliyor."])
        let base = makeTempFolder().appendingPathComponent("soru_kisa")
        _ = await speaker.prepare("Soru 5, Bursa", at: base)
        XCTAssertEqual(answer.calls.last?.text, "Soru 5, Bursa", "Sınav sonundaki kısa cevap dosyaları da cevap hızıyla üretilir")
    }
}
