import Foundation
import SwiftUI
import AVFoundation
import CoreMedia
import CoreVideo

/// Önizlemenin son dönemdeki sayımı (günlük için): ekrana giden, atlanan kareler ve katmanın toparlanması
struct PreviewTally: Equatable {
    var shown = 0
    /// Katman kare almaya hazır değildi
    var skipped = 0
    /// Ekranda katman yoktu (görünüm kurulmamış ya da kaldırılmış)
    var noLayer = 0
    /// Katman boşaltılıp yeniden başlatıldı
    var flushes = 0

    /// Olağan dışı bir şey var mı (yalnız o zaman günlüğe yazılır)
    var unusual: Bool { return skipped > 0 || noLayer > 0 || flushes > 0 }

    /// Katman boşaltılsın mı: bozulduysa, "sürdürmek için boşaltma gerekir" diyorsa ya da `stuckAfter` saniyedir kare almıyorsa
    static func shouldFlush(failed: Bool, needsFlush: Bool, notReadyFor: TimeInterval) -> Bool {
        return failed || needsFlush || notReadyFor >= VideoRenderer.stuckAfter
    }

    func line(seconds: Int, layerSize: CGSize?, status: String) -> String {
        let size = layerSize.map { "\(Int($0.width))×\(Int($0.height))" } ?? "yok"
        return "[önizleme] son \(seconds) sn: ekrana giden \(shown) kare, atlanan \(skipped) (katman hazır değildi), katman yokken gelen \(noLayer), "
            + "boşaltma \(flushes); katman boyutu \(size), durum: \(status)"
    }
}

/// Çözülen kareleri ekrandaki AVSampleBufferDisplayLayer'a gönderir (herhangi bir iş parçacığından).
/// Kullanıcı bildirimi 2026-12-04: "çekim yapıyor ama önizleme siyah". Kareler geldiği hâlde ekranın siyah kalabildiği bilinen durumlar: katman
/// bozulur (uygulama arka plana gidip gelince), "sürdürmek için boşaltma gerekir" durumuna geçer ya da kare almayı bırakır. Üçünde de katman
/// boşaltılıp yeniden başlatılır; ne görüldüğü günlüğe yazılır (neden koddan bulunamadı: günlükle bulunacak).
final class VideoRenderer {
    /// Katman bu kadar saniyedir kare almıyorsa boşaltılır
    static let stuckAfter: TimeInterval = 2
    /// Olağan dışı durumlar bu aralıkla günlüğe yazılır (sn)
    static let reportEvery: TimeInterval = 30

    private let lock = NSLock()
    private weak var layer: AVSampleBufferDisplayLayer?
    private var tally = PreviewTally()
    private var periodStart = Date()
    private var notReadySince: Date?
    private var firstShown = false

    func attach(_ layer: AVSampleBufferDisplayLayer) {
        lock.lock()
        self.layer = layer
        firstShown = false
        lock.unlock()
        tlog("[önizleme] ekran katmanı bağlandı")
    }

    /// Uygulama öne geldi: arka planda bozulmuş olabilecek katman boşaltılır (sıradaki kareyle görüntü yeniden başlar)
    func refresh() {
        lock.lock()
        let target = layer
        notReadySince = nil
        lock.unlock()
        target?.flush()
    }

    private static func statusText(_ layer: AVSampleBufferDisplayLayer) -> String {
        var text: String
        switch layer.status {
        case .rendering: text = "çiziyor"
        case .failed: text = "bozuk"
        default: text = "bilinmiyor"
        }
        if layer.requiresFlushToResumeDecoding { text += ", boşaltma gerekiyor" }
        if let error = layer.error { text += " (\(error.localizedDescription))" }
        return text
    }

    /// Sayım: dönem dolduysa ve olağan dışı bir şey varsa günlüğe bir satır
    private func count(_ change: (inout PreviewTally) -> Void, layer: AVSampleBufferDisplayLayer?) {
        lock.lock()
        change(&tally)
        let now = Date()
        let seconds = now.timeIntervalSince(periodStart)
        var report: PreviewTally?
        if seconds >= VideoRenderer.reportEvery {
            if tally.unusual { report = tally }
            tally = PreviewTally()
            periodStart = now
        }
        lock.unlock()
        if let report = report {
            tlog(report.line(seconds: Int(seconds), layerSize: layer?.bounds.size, status: layer.map(VideoRenderer.statusText) ?? "katman yok"))
        }
    }

    /// Kamera kapanınca ya da yeniden bağlanırken son kare ekranda donmuş kalmasın: görüntü silinir (siyah kutu + altındaki durum yazısı)
    func clear() {
        lock.lock()
        let target = layer
        lock.unlock()
        target?.flushAndRemoveImage()
    }

    func enqueue(_ pixelBuffer: CVPixelBuffer) {
        lock.lock()
        let target = layer
        lock.unlock()
        guard let layer = target else {
            count({ $0.noLayer += 1 }, layer: nil)
            return
        }

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                     imageBuffer: pixelBuffer,
                                                     formatDescriptionOut: &format)
        guard let description = format else { return }

        var timing = CMSampleTimingInfo(duration: CMTime.invalid,
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: CMTime.invalid)
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                                                              imageBuffer: pixelBuffer,
                                                              formatDescription: description,
                                                              sampleTiming: &timing,
                                                              sampleBufferOut: &sample)
        guard status == noErr, let buffer = sample else { return }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }

        lock.lock()
        let waited = notReadySince.map { Date().timeIntervalSince($0) } ?? 0
        lock.unlock()
        var flushed = false
        if PreviewTally.shouldFlush(failed: layer.status == .failed, needsFlush: layer.requiresFlushToResumeDecoding, notReadyFor: waited) {
            tlog("[önizleme] katman yeniden başlatılıyor (durum: \(VideoRenderer.statusText(layer)); \(Int(waited)) sn'dir kare almıyor)")
            layer.flush()
            flushed = true
        }
        let ready = layer.isReadyForMoreMediaData
        if ready { layer.enqueue(buffer) }
        lock.lock()
        if ready || flushed { notReadySince = nil } else if notReadySince == nil { notReadySince = Date() }
        let first = ready && !firstShown
        if first { firstShown = true }
        lock.unlock()
        if first {
            let code = CVPixelBufferGetPixelFormatType(pixelBuffer)
            let fourCC = String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }, encoding: .ascii) ?? "\(code)"
            tlog("[önizleme] ilk kare ekrana gönderildi: \(CVPixelBufferGetWidth(pixelBuffer))×\(CVPixelBufferGetHeight(pixelBuffer)), biçim \(fourCC); "
                 + "katman boyutu \(Int(layer.bounds.width))×\(Int(layer.bounds.height)), durum: \(VideoRenderer.statusText(layer))")
        }
        count({ tally in
            if ready { tally.shown += 1 } else { tally.skipped += 1 }
            if flushed { tally.flushes += 1 }
        }, layer: layer)
    }
}

/// Kare katmanı alt katman olarak durur: görüntü yönü yalnız bu katmanın dönüşümüyle uygulanır (kare başına iş yok).
/// Dik çevrilince katmanın sınırları en/boy yer değiştirir; çevrilmiş resim görünümün içine sığdırılır.
final class DisplayView: UIView {
    let displayLayer = AVSampleBufferDisplayLayer()

    var orientation: ImageOrientation = .normal {
        didSet {
            if orientation != oldValue { setNeedsLayout() }
        }
    }

    /// Katmanın (çevrilmemiş) boyutu: dik çevrilince en/boy yer değiştirir; kare görünüme sığdırılır, kırpılmaz
    /// (görünümün oranı karenin oranından farklıysa kenarlar boş kalır).
    static func layerSize(in view: CGSize, orientation: ImageOrientation) -> CGSize {
        return orientation.isQuarterTurn ? CGSize(width: view.height, height: view.width) : view
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        displayLayer.videoGravity = .resizeAspect
        layer.addSublayer(displayLayer)
        backgroundColor = .black
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) kullanılmıyor")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let b = bounds
        displayLayer.transform = CATransform3DIdentity
        let size = DisplayView.layerSize(in: b.size, orientation: orientation)
        displayLayer.bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        displayLayer.position = CGPoint(x: b.midX, y: b.midY)
        if orientation != .normal {
            displayLayer.transform = CATransform3DMakeRotation(orientation.angle, 0, 0, 1)
        }
        CATransaction.commit()
    }
}

struct VideoLayerView: UIViewRepresentable {
    let renderer: VideoRenderer
    var orientation: ImageOrientation = .normal

    func makeUIView(context: Context) -> DisplayView {
        let view = DisplayView()
        view.orientation = orientation
        renderer.attach(view.displayLayer)
        return view
    }

    func updateUIView(_ uiView: DisplayView, context: Context) {
        uiView.orientation = orientation
    }
}
