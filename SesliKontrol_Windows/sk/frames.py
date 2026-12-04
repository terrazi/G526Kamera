# -*- coding: utf-8 -*-
"""Serbest tarama: kamera sayfaların üzerinde gezdirilirken gelen karelerden PDF'e girecekleri seçer.
iPhone programındaki düzenin karşılığıdır (SeriesSelection / FrameAnalysis): her yarım saniyelik dilimin EN TEMİZ karesi alınır
(bozuk karesiz olan önce, sonra netlik / bloklaşma puanı); sonra çok bulanık ve birbirinin aynısı kareler azaltılır."""
import io

import numpy as np
from PIL import Image

from . import pdfwrap

CLEAN_BLOCKINESS = 1.05     # buraya kadar bloklaşma cezası yok
BLOCK_PENALTY = 10.0        # üstündeki her birim netlik puanını bu katsayıyla böler
DAMAGED_BLOCKINESS = 1.22   # bundan bozuk kare "geçersiz" sayılır (yerine iyisi varsa seçilmez)
BLUR_SHARE = 0.25           # ortanca netliğin bu oranının altındaki kare "çok bulanık"tır
NEIGHBOR_SECONDS = 2.0      # çok bulanık kare, bu kadar yakınında daha net kare varsa atılır
REPEAT_DIFFERENCE = 1.2     # ardışık iki karenin imza farkı bundan küçükse "aynı görüntü" sayılır
REPEAT_KEEP = 2             # aynı görüntünün en iyi bu kadar karesi kalır
SIGNATURE = (24, 16)        # hareket / tekrar ölçümü için küçültülmüş parlaklık ızgarası
# Kayma ölçümü (iPhone'daki FrameAnalysis.sharedArea ile aynı hesap): aynı saniyenin iki karesi aynı yeri mi gösteriyor?
MOTION = (64, 36)           # küçük parlaklık görüntüsü (sütun, satır)
MOTION_TOP = 2              # üstteki bu kadar satır (kameranın tarih / saat yazısı) ölçüme girmez
MOTION_STEP = 4             # hücre içinde bu kadar pikselde bir örnek
MOTION_BOX = 2              # ayrıntı: hücreden çevresindeki (2*BOX+1) karelik pencerenin ortalaması çıkarılır
MOTION_MIN_SHARE = 0.3      # bundan az ortak alan veren kaymalar aranmaz
MOVED_SHARE = 0.70          # iki karenin ortak alanı bundan azsa kamera hızlı kaymıştır: ikisi de gönderilir
# Gerçek taramalarla ölçüldü (18, 19 ve 29 Kasım 2026; 5 tarama, 503 ardışık kare çifti; gerçek ortak alan görüntü eşleştirmeyle bulundu):
# gerçek ortak alanı %70'in altındaki 60 çiftin 50'si yakalandı; bütün çiftlerin %22'si "kaymış" bulundu (yanlış alarm yalnız fazladan kare demektir).
# Sözcük örtüşmesi ve 24x16'lık imza aynı veride işe yaramadı (ilinti +0,12 ve -0,57).


def blockiness(gray, skip_top=0):
    """16 piksellik blok sınırlarındaki kenar şiddetinin blok içindekine oranı (yatay ve dikeyin geometrik ortalaması).
    Sağlam görüntüde yaklaşık 1; bozulup bloklaşmış görüntüde belirgin biçimde büyük. iPhone'daki ölçümün aynısı."""
    h, w = gray.shape
    if w < 64 or h < 64:
        return 1.0
    top = max(0, min(skip_top, h // 2))
    g = gray.astype(np.int16)
    xs = np.arange(16, w - 8, 16)
    rows = g[(top + 1) & ~1::2]
    if xs.size == 0 or rows.size == 0:
        return 1.0
    edge_v = np.abs(rows[:, xs] - rows[:, xs - 1]).mean()
    ref_v = np.abs(rows[:, xs + 8] - rows[:, xs + 7]).mean()
    ys = np.arange(((top + 15) // 16 + 1) * 16, h - 8, 16)
    if ys.size == 0:
        return 1.0
    cols = g[:, ::2]
    edge_h = np.abs(cols[ys] - cols[ys - 1]).mean()
    ref_h = np.abs(cols[ys + 8] - cols[ys + 7]).mean()
    v = (edge_v + 1.0) / (ref_v + 1.0)
    hh = (edge_h + 1.0) / (ref_h + 1.0)
    return float(np.sqrt(v * hh))


def sharpness(gray, skip_top=0):
    """Netlik: 2x küçültülmüş parlaklıkta Laplace'ın varyansı (yazı netleştikçe büyür)."""
    g = gray[skip_top::2, ::2].astype(np.float32)
    if g.shape[0] < 8 or g.shape[1] < 8:
        return 0.0
    lap = 4.0 * g[1:-1, 1:-1] - g[:-2, 1:-1] - g[2:, 1:-1] - g[1:-1, :-2] - g[1:-1, 2:]
    return float(lap.var())


def signature(gray, skip_top=0):
    """Görüntünün küçük parlaklık özeti: iki kare aynı yeri mi gösteriyor diye karşılaştırılır."""
    g = gray[skip_top:]
    h, w = g.shape
    gw, gh = SIGNATURE
    if h < gh or w < gw:
        return np.zeros((gh, gw), np.float32)
    g = g[:h - h % gh, :w - w % gw]
    return g.reshape(gh, g.shape[0] // gh, gw, g.shape[1] // gw).mean(axis=(1, 3)).astype(np.float32)


def difference(a, b):
    return float(np.abs(a - b).mean())


def motion_thumb(gray):
    """Kayma ölçümü için küçük parlaklık görüntüsü: MOTION ızgarasının hücre ortalamaları (uint8). Küçük görüntüde None."""
    h, w = gray.shape
    cols, rows = MOTION
    ch, cw = h // rows, w // cols
    if ch < 1 or cw < 1:
        return None
    cells = gray[:rows * ch, :cols * cw].reshape(rows, ch, cols, cw)[:, ::MOTION_STEP, :, ::MOTION_STEP].astype(np.int64)
    return (cells.sum(axis=(1, 3)) // (cells.shape[1] * cells.shape[3])).astype(np.uint8)


def motion_detail(thumb):
    """Küçük görüntünün ayrıntısı: üst satırlar atılır, her hücreden çevresindeki pencerenin (görüntüye kırpılmış) ortalaması çıkarılır.
    Böylece ışık farkı değil, yazının / şekillerin yeri karşılaştırılır."""
    t = thumb[MOTION_TOP:].astype(np.float64)
    h, w = t.shape
    total = np.zeros((h + 1, w + 1))
    total[1:, 1:] = t.cumsum(0).cumsum(1)
    y0 = np.maximum(0, np.arange(h) - MOTION_BOX)
    y1 = np.minimum(h, np.arange(h) + MOTION_BOX + 1)
    x0 = np.maximum(0, np.arange(w) - MOTION_BOX)
    x1 = np.minimum(w, np.arange(w) + MOTION_BOX + 1)
    box = total[y1][:, x1] - total[y0][:, x1] - total[y1][:, x0] + total[y0][:, x0]
    return t - box / ((y1 - y0)[:, None] * (x1 - x0)[None, :])


def shared_area(a, b):
    """İki karenin (küçük görüntülerinin) gösterdiği ORTAK alanın oranı (0–1): b, a'nın kaymış hali sayılır ve ortak alandaki ortalama
    çarpımı (ilinti) en büyük yapan kayma aranır. Ölçülemezse (görüntü yok, düz sayfa) None."""
    if a is None or b is None or a.shape != b.shape:
        return None
    da, db = motion_detail(a), motion_detail(b)
    h, w = da.shape
    pa = np.zeros((2 * h, 2 * w))
    pb = np.zeros((2 * h, 2 * w))
    pa[:h, :w], pb[:h, :w] = da, db
    corr = np.fft.irfft2(np.fft.rfft2(pb) * np.conj(np.fft.rfft2(pa)), s=pa.shape)
    ys, xs = np.arange(2 * h), np.arange(2 * w)
    dy = np.where(ys < h, ys, ys - 2 * h)
    dx = np.where(xs < w, xs, xs - 2 * w)
    cells = (h - np.abs(dy))[:, None] * (w - np.abs(dx))[None, :]
    usable = cells >= MOTION_MIN_SHARE * h * w
    score = np.where(usable, corr / np.maximum(cells, 1), -np.inf)
    at = np.unravel_index(int(np.argmax(score)), score.shape)
    if not np.isfinite(score[at]) or score[at] <= 1e-9:
        return None
    return float(cells[at]) / float(h * w)


def clean_score(sharp, block):
    return sharp / (1.0 + BLOCK_PENALTY * max(0.0, block - CLEAN_BLOCKINESS))


def encode_jpeg(rgb, quality=0.85):
    buf = io.BytesIO()
    Image.fromarray(rgb).save(buf, "JPEG", quality=int(round(quality * 100)))
    return buf.getvalue()


class Shot:
    """Seçilmiş bir kare."""
    __slots__ = ("jpeg", "time", "sharp", "block", "clean", "sig", "valid", "thumb")

    def __init__(self, jpeg, t, sharp, block, clean, sig, thumb=None):
        self.jpeg, self.time, self.sharp, self.block, self.clean, self.sig = jpeg, t, sharp, block, clean, sig
        self.thumb = thumb              # kayma ölçümü için küçük görüntü (bkz. motion_thumb)
        self.valid = bool(clean) and block < DAMAGED_BLOCKINESS

    @property
    def score(self):
        return (1e12 if self.valid else 0.0) + clean_score(self.sharp, self.block)


class ScanCollector:
    """Bir taramanın karelerini toplar. Her 1/rate saniyelik dilimde en yüksek puanlı kare tutulur; dilim kapanınca JPEG'e çevrilir
    (bellekte yalnız seçilen kareler kalır)."""

    def __init__(self, seconds, rate=2, quality=0.85, skip_share=0.05):
        self.seconds, self.rate, self.quality, self.skip_share = float(seconds), max(1, int(rate)), quality, skip_share
        self.start = None
        self.shots = []
        self.seen = 0               # ölçülen kare sayısı
        self.damaged = 0            # geçersiz (bozuk) kare sayısı
        self._slot = -1
        self._best = None           # (puan, rgb, zaman, netlik, blok, temiz, imza)

    def add(self, rgb, gray, t, clean=True):
        """Bir kare ekler. Tarama süresi dolduysa False döner."""
        if self.start is None:
            self.start = t
        rel = t - self.start
        if rel >= self.seconds:
            return False
        skip = int(round(gray.shape[0] * self.skip_share))      # kameranın tarih / saat yazısı ölçüme girmez
        sharp, block = sharpness(gray, skip), blockiness(gray, skip)
        valid = bool(clean) and block < DAMAGED_BLOCKINESS
        self.seen += 1
        self.damaged += 0 if valid else 1
        slot = int(rel * self.rate)
        if slot != self._slot:
            self._close()
            self._slot = slot
        score = (1e12 if valid else 0.0) + clean_score(sharp, block)
        if self._best is None or score > self._best[0]:
            self._best = (score, rgb, rel, sharp, block, clean, signature(gray, skip), motion_thumb(gray))
        return True

    def _close(self):
        if self._best is not None:
            _, rgb, rel, sharp, block, clean, sig, thumb = self._best
            self.shots.append(Shot(encode_jpeg(rgb, self.quality), rel, sharp, block, clean, sig, thumb))
            self._best = None

    def elapsed(self, now):
        return 0.0 if self.start is None else now - self.start

    def finish(self):
        self._close()
        return self.shots


def thin(shots):
    """Sınırlı azaltma (iPhone'daki gibi, yazı okumadan): çok bulanık kare yakınında daha neti varsa atılır; aynı görüntünün art arda
    kareleri en iyi REPEAT_KEEP tanesine iner. Dönüş: (kalanlar, {"blurry": n, "repeats": n, "damaged": n})."""
    report = {"blurry": 0, "repeats": 0, "damaged": 0}
    if len(shots) <= 2:
        return list(shots), report
    # 0) Bozuk kare: yakınında sağlamı varsa atılır
    kept = []
    for s in shots:
        near = [o for o in shots if o is not s and abs(o.time - s.time) <= NEIGHBOR_SECONDS and o.valid]
        if not s.valid and near:
            report["damaged"] += 1
        else:
            kept.append(s)
    # 1) Çok bulanık kare: iki yanında (yakında) daha net kare varsa atılır
    floor = float(np.median([s.sharp for s in kept])) * BLUR_SHARE if kept else 0.0
    out = []
    for s in kept:
        before = any(o.time < s.time and s.time - o.time <= NEIGHBOR_SECONDS and o.sharp >= floor for o in kept)
        after = any(o.time > s.time and o.time - s.time <= NEIGHBOR_SECONDS and o.sharp >= floor for o in kept)
        if s.sharp < floor and before and after:
            report["blurry"] += 1
        else:
            out.append(s)
    # 2) Art arda aynı görüntü: en iyi REPEAT_KEEP kare kalır (zaman sırası korunur)
    result, run = [], []

    def flush():
        if len(run) > REPEAT_KEEP:
            best = sorted(sorted(run, key=lambda x: -x.score)[:REPEAT_KEEP], key=lambda x: x.time)
            report["repeats"] += len(run) - len(best)
            result.extend(best)
        else:
            result.extend(run)

    for s in out:
        if run and difference(run[-1].sig, s.sig) >= REPEAT_DIFFERENCE:
            flush()
            run = []
        run.append(s)
    flush()
    return result, report


# Gönderilmeyecek kadar kötü tarama (kullanıcı kararı 4.12.2026): kamera sayfayı görmemişse tarama Gemini'ye gitmez, yeniden tarama istenir.
# Gerçek olay 3.12.2026 (iPhone): 246 karenin 234'ü okunamadı, hiç soru görülmedi; tarama yine de gitti ve üç model 9 dakika cevap vermedi.
# Bu programda yazı okuma yoktur: ölçüt netliktir. Gerçek iyi taramalarda (5 tarama, 561 kare) karelerin yalnız %1'inin netliği 157'nin
# altındadır; odak dışı / boş görüntüde netlik 5'in altına iner.
EMPTY_SHARPNESS = 60.0      # bundan düşük netlikte karede okunacak yazı yoktur
UNSENDABLE_SHARE = 0.90     # karelerin en az bu kadarı boş ya da bozuksa tarama gönderilmez
UNSENDABLE_MIN = 10         # bundan az kareli taramada hüküm verilmez


def unsendable(shots):
    """Tarama gönderilmeyecek kadar kötü mü: karelerin neredeyse hepsi bozuk ya da içinde okunacak yazı olmayacak kadar bulanık / boş.
    Dönüş: (kötü mü, boş ya da bozuk kare sayısı)."""
    empty = sum(1 for s in shots if not s.valid or s.sharp < EMPTY_SHARPNESS)
    return len(shots) >= UNSENDABLE_MIN and empty >= UNSENDABLE_SHARE * len(shots), empty


def per_second(shots, sent=1):
    """Gemini'ye saniyede en çok `sent` kare gider (kullanıcı kararı 3.12.2026: çekim değişmez, her saniyenin en iyisi gönderilir). Aynı
    dilimin öteki karesi yalnız kamera hızlı kaydıysa (iki karenin ortak alanı MOVED_SHARE'den az; kullanıcı kararı 4.12.2026) ve sağlamsa
    o da gider: atılsaydı sayfanın bir şeridi hiçbir karede kalmayabilirdi. Dönüş: (kalanlar, atılan kare sayısı, hızlı kayma yüzünden kalan)."""
    kept, moved, groups = [], 0, {}
    for s in shots:
        groups.setdefault(int(s.time * sent + 1e-9), []).append(s)
    for key in sorted(groups):
        group = groups[key]
        best = max(group, key=lambda x: x.score)        # eşitlikte ilk kare
        for s in group:
            if s is best:
                kept.append(s)
                continue
            share = shared_area(s.thumb, best.thumb) if s.valid else None
            if share is not None and share < MOVED_SHARE:
                kept.append(s)
                moved += 1
    kept.sort(key=lambda x: x.time)
    return kept, len(shots) - len(kept), moved


def label(shot, rate, floor):
    """PDF sayfasının etiketi: karenin çekildiği zaman aralığı ve zayıfsa nedeni (Gemini'ye ipucu)."""
    step = 1.0 / rate
    a = int(shot.time * rate) * step
    text = ("%.1f–%.1f sn" % (a, a + step)).replace(".", ",")
    if not shot.valid:
        text += " (bozuk kare)"
    elif shot.sharp < floor:
        text += " (bulanık kare)"
    return text


def build(shots, rate, thin_frames=True, title="Tarama", sent=0):
    """Seçilen karelerden PDF. `sent`: Gemini'ye saniyede en çok kaç kare gider (0: sınır yok; bkz. per_second); azaltmadan ÖNCE uygulanır.
    Dönüş: (pdf baytları, etiketler, rapor)."""
    spared = moved = 0
    if sent and rate > sent:
        shots, spared, moved = per_second(shots, sent)
    kept, report = thin(shots) if thin_frames else (list(shots), {"blurry": 0, "repeats": 0, "damaged": 0})
    report["per_second"], report["moved"] = spared, moved
    floor = float(np.median([s.sharp for s in kept])) * BLUR_SHARE if kept else 0.0
    labels = [label(s, rate, floor) for s in kept]
    pdf = pdfwrap.jpegs_to_pdf([s.jpeg for s in kept], title=title) if kept else b""
    report["pages"] = len(kept)
    return pdf, labels, report
