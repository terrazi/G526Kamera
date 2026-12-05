# -*- coding: utf-8 -*-
import io
import json
import os
import time
import urllib.request

import numpy as np
import pytest

from conftest import FakeSpeaker


def pdf_bytes(pages=2):
    from reportlab.pdfgen import canvas
    buf = io.BytesIO()
    c = canvas.Canvas(buf)
    for i in range(pages):
        c.drawString(72, 720, "1. Soru metni %d  A) bir B) iki C) uc D) dort E) bes" % i)
        c.showPage()
    c.save()
    return buf.getvalue()


def page(seed, w=640, h=360, blur=0, blocks=False, shift=0):
    """Yazı benzeri çizgileri olan sahte kare (gri ve renkli)."""
    rng = np.random.RandomState(seed)
    gray = np.full((h, w), 235, np.uint8)
    for row in range(20 + shift, h - 10, 14):
        for col in range(10, w - 10, 3):
            if rng.rand() < 0.55:
                gray[row:row + 6, col:col + 2] = 30
    if blur:
        import cv2
        gray = cv2.GaussianBlur(gray, (0, 0), blur)
    if blocks:
        for by in range(0, h, 16):
            for bx in range(0, w, 16):
                gray[by:by + 16, bx:bx + 16] = int(rng.randint(40, 220))
    return np.dstack([gray] * 3), gray


# ------------------------------------------------------------------ cevap satırları ve talimat
def test_cevap_satirlari_iphone_ile_ayni_bicimde_cozulur():
    from sk import answers as A
    rows = A.parse_lines("Soru 4, Denizli, Örgütsel Davranış\n**Soru 5**, Adana, Yönetim\nSoru 4, Bursa, tekrar\n\n7) Ceyhan - Planlama")
    assert [(r["number"], r["option"], r["text"]) for r in rows] == [(4, "Denizli", "Örgütsel Davranış"), (5, "Adana", "Yönetim"), (7, "Ceyhan", "Planlama")]
    assert rows[0]["spoken"] == "Soru 4, Denizli, Örgütsel Davranış"
    assert A.parse_lines("SORU YOK.") == [] and A.is_no_question("soru yok") and not A.is_no_question("Soru 1, Adana, x")


def test_talimat_iphone_surumunden_aynen_alinir():
    from sk import answers as A, prompts as PR
    assert "Sen bir sınav okuyucu asistansın" in PR.PAGE_SYSTEM and "A=Adana, B=Bursa, C=Ceyhan, D=Denizli, E=Erzurum" in PR.PAGE_SYSTEM
    assert "SORU YOK" in PR.PAGE_SYSTEM and "\\" not in PR.PAGE_SYSTEM
    text = A.page_text(12, 2, ["0,0–0,5 sn", "0,5–1,0 sn (bulanık kare)"], "kısa yaz")
    assert "ona Soru 12 de" in text and "Bu mesajda 2 fotoğraflık PDF" in text
    assert '1) 0,0–0,5 sn; 2) 0,5–1,0 sn (bulanık kare)' in text and '"(bozuk kare)"' in text
    assert text.endswith("Kullanıcının ek talimatı: kısa yaz") and "\\(" not in text and "\\n" not in text
    doc = A.doc_text(3, "deneme.pdf", "")
    assert "bütün soruları çöz" in doc and "Soru 3" in doc and "deneme.pdf" in doc
    assert "Şık için HER ZAMAN bu sözcüğü yaz" in A.DOC_SYSTEM and "SORU YOK" in A.DOC_SYSTEM


# ------------------------------------------------------------------ kare seçimi
def test_bozuk_ve_bulanik_kare_olculur():
    from sk import frames as F
    _, sharp = page(1)
    _, blurry = page(1, blur=3)
    _, broken = page(1, blocks=True)
    assert F.sharpness(sharp) > 4 * F.sharpness(blurry)
    assert F.blockiness(sharp) < F.DAMAGED_BLOCKINESS < F.blockiness(broken)
    assert F.clean_score(100, 1.0) == 100 and F.clean_score(100, 1.15) == pytest.approx(50)
    assert F.difference(F.signature(sharp), F.signature(sharp)) == 0


def test_her_dilimin_en_temiz_karesi_secilir_ve_pdf_olur():
    from sk import frames as F
    c = F.ScanCollector(seconds=3, rate=2, quality=0.8)
    t = 100.0
    for i in range(30):                      # 3 sn, saniyede 10 kare; her dilimde bir net, bir bulanık, bir bozuk kare
        kind = i % 5
        rgb, gray = page(i // 5, blur=3 if kind in (0, 1, 3) else 0, blocks=(kind == 4), shift=(i // 5) * 3)
        assert c.add(rgb, gray, t + i * 0.1, clean=(kind != 4))
    assert not c.add(*page(99), t + 3.2), "süre dolunca kare alınmaz"
    shots = c.finish()
    assert len(shots) == 6 and c.seen == 30 and c.damaged == 6
    assert all(s.valid for s in shots), "her dilimde bozuk olmayan kare seçilir"
    median = np.median([F.sharpness(page(n, blur=3)[1]) for n in range(6)])
    assert all(s.sharp > 2 * median for s in shots), "her dilimin net karesi seçilir"
    pdf, labels, report = F.build(shots, 2, True)
    assert pdf.startswith(b"%PDF") and len(labels) == report["pages"] and labels[0].startswith("0,0–0,5 sn")
    from pypdf import PdfReader
    assert len(PdfReader(io.BytesIO(pdf)).pages) == report["pages"]


def test_ayni_goruntunun_tekrari_ve_cok_bulanik_kare_azaltilir():
    from sk import frames as F
    shots = []
    for i in range(6):                       # aynı yer altı kez
        rgb, gray = page(7)
        shots.append(F.Shot(b"jpeg%d" % i, i * 0.5, F.sharpness(gray) + i, F.blockiness(gray), True, F.signature(gray)))
    for i in range(3):                       # sonra üç ayrı yer; ortadaki çok bulanık
        rgb, gray = page(20 + i, blur=6 if i == 1 else 0, shift=i * 5)
        shots.append(F.Shot(b"x%d" % i, 3 + i * 0.5, F.sharpness(gray), F.blockiness(gray), True, F.signature(gray)))
    kept, report = F.thin(shots)
    assert report["repeats"] == 4 and report["blurry"] == 1
    assert [s.jpeg for s in kept] == [b"jpeg4", b"jpeg5", b"x0", b"x2"], "tekrarın en iyi ikisi kalır, zaman sırası korunur"
    assert F.thin(shots[:2])[0] == shots[:2]


def scene(dx=0, dy=0):
    """Kayma sınaması için yapay görüntü: (dx, dy) hücre kaymış aynı sahne (iPhone sınamasındaki desenin aynısı)."""
    ys, xs = np.mgrid[0:36, 0:64]
    x, y = xs + dx, ys + dy
    return (((x * x * 3 + y * y * 5 + x * y * 7 + x * 11 + y * 13) % 61) * 3 + 30).astype(np.uint8)


def test_iki_karenin_ortak_alani_kaymadan_bulunur():
    from sk import frames as F
    assert F.shared_area(scene(), scene()) == pytest.approx(1.0)
    assert F.shared_area(scene(), scene(6)) == pytest.approx(58 / 64)
    assert F.shared_area(scene(), scene(26)) == pytest.approx(38 / 64)
    assert F.shared_area(scene(26), scene()) == pytest.approx(38 / 64)
    assert F.shared_area(scene(), scene(0, 10)) == pytest.approx(24 / 34)
    assert F.shared_area(scene(), scene(20, 8)) == pytest.approx((44 * 26) / (64 * 34))
    flat = np.full((36, 64), 128, np.uint8)
    assert F.shared_area(flat, flat) is None, "düz sayfada ölçülemez"
    assert F.shared_area(None, scene()) is None
    big = np.zeros((1080, 1920), np.uint8)
    big[:, ::7] = 200
    assert F.motion_thumb(big).shape == (36, 64) and F.motion_thumb(np.zeros((20, 20), np.uint8)) is None


def test_saniyede_bir_kare_gider_kamera_hizli_kaydiysa_ikisi_de():
    """Kullanıcı kararları 3 ve 4.12.2026: çekim değişmez, her saniyenin en iyisi gider; kamera hızlı kaydıysa ikinci kare de gider."""
    from sk import frames as F
    sig = np.zeros((16, 24), np.float32)

    def shot(name, t, sharp, thumb, block=1.0, clean=True):
        return F.Shot(name, t, sharp, block, clean, sig, thumb)

    shots = [shot(b"a", 0.1, 500, scene(0)), shot(b"b", 0.6, 300, scene(4)),         # aynı yer: en neti (a) gider
             shot(b"c", 1.2, 300, scene(10)), shot(b"d", 1.7, 500, scene(40)),       # kamera hızlı kaymış: ikisi de gider
             shot(b"e", 2.3, 500, scene(50)), shot(b"f", 2.8, 900, scene(80), block=2.0, clean=False),   # öteki bozuk: gitmez
             shot(b"g", 3.4, 100, None), shot(b"h", 3.9, 200, None),                 # ölçülemiyor: yalnız en iyisi
             shot(b"i", 4.5, 100, scene(90))]                                        # saniyenin tek karesi
    kept, spared, moved = F.per_second(shots, 1)
    assert [s.jpeg for s in kept] == [b"a", b"c", b"d", b"e", b"h", b"i"] and spared == 3 and moved == 1
    assert [s.jpeg for s in F.per_second(shots, 2)[0]] == [b"a", b"b", b"c", b"d", b"e", b"f", b"g", b"h", b"i"]
    pdf_shots = [F.Shot(F.encode_jpeg(np.full((40, 60, 3), 200, np.uint8)), s.time, s.sharp, s.block, s.clean, s.sig, s.thumb) for s in shots]
    assert F.build(pdf_shots, 2, False, sent=1)[2] == {"blurry": 0, "repeats": 0, "damaged": 0, "per_second": 3, "moved": 1, "pages": 6}
    assert F.build(pdf_shots, 2, False, sent=2)[2]["pages"] == 9 and F.build(pdf_shots, 2, False)[2]["per_second"] == 0
    assert F.build(pdf_shots, 1, False, sent=1)[2]["pages"] == 9, "saniyede zaten bir kare seçiliyorsa kural çalışmaz"


def test_gonderilen_kare_ayari_varsayilan_bir():
    from sk.settings import DEFAULTS, RANGES
    assert DEFAULTS["sent_per_second"] == 1 and RANGES["sent_per_second"] == (1, 2)


# ------------------------------------------------------------------ Gemini isteği ve model sırası
def test_pdf_ve_talimat_ayri_parcalar_olarak_gider(fake, settings):
    from sk import answers as A
    fake.answer("Soru 1, Adana, Bir\nSoru 2, Bursa, İki")
    reply = A.AnswerService(settings).ask(pdf_bytes(), A.DOC_SYSTEM, A.doc_text(1, "s.pdf"), "s.pdf")
    assert [r["number"] for r in reply.answers] == [1, 2] and reply.model == "Ücretli Gemini 4 Neon"
    body = fake.bodies()[0]
    parts = body["contents"][0]["parts"]
    assert parts[0]["inlineData"]["mimeType"] == "application/pdf" and "bütün soruları çöz" in parts[1]["text"]
    assert body["systemInstruction"]["parts"][0]["text"] == A.DOC_SYSTEM and "tools" not in body
    assert body["systemInstruction"]["parts"][1]["text"] == A.SOLVE_SECTION, "çözüm kuralları okuma talimatına eklenir"
    assert body["generationConfig"] == {"mediaResolution": "MEDIA_RESOLUTION_HIGH", "thinkingConfig": {"thinkingLevel": "high"}}
    method, path, headers, _ = fake.requests[0]
    assert path == "/v1beta/models/gemini-4-neon:generateContent" and headers["x-goog-api-key"] == "ANAHTAR-1"


def test_model_hata_verirse_siradaki_model_cevaplar(fake, settings):
    from sk import answers as A
    settings.update({"p2_key": "ANAHTAR-2"})
    fake.answer("yoğun", status=503)
    fake.answer("Soru 9, Ceyhan, Dokuz")
    reply = A.AnswerService(settings, sleep=lambda s: None).ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert reply.model == "Ücretli Gemini 4 Hydrogen" and reply.notes == ["Cevap Ücretli Gemini 4 Hydrogen modelinden geldi."]
    assert [p for p in fake.paths() if "generateContent" in p] == ["POST /v1beta/models/gemini-4-neon:generateContent",
                                                                  "POST /v1beta/models/gemini-4-hydrogen:generateContent"]


def test_anahtar_yoksa_acik_bir_hata_verilir(home):
    from sk import answers as A, gemini as G
    from sk.settings import Settings
    with pytest.raises(G.GeminiError) as e:
        A.AnswerService(Settings()).ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert "anahtarı girilmemiş" in e.value.message


def test_buyuk_pdf_dosya_olarak_yuklenir(fake, settings, monkeypatch):
    from sk import answers as A
    monkeypatch.setattr(A, "INLINE_LIMIT", 100)
    fake.answer("Soru 1, Adana, Bir")
    A.AnswerService(settings).ask(pdf_bytes(), A.DOC_SYSTEM, "x", "tarama.pdf")
    part = fake.bodies()[0]["contents"][0]["parts"][0]
    assert part["fileData"]["fileUri"].startswith("https://ornek/files/") and "inlineData" not in part
    start = fake.requests[0]
    assert start[1] == "/upload/v1beta/files" and start[2]["x-goog-upload-command"] == "start"
    assert json.loads(start[3].decode())["file"]["displayName"] == "tarama.pdf"
    assert fake.requests[1][2]["x-goog-upload-command"] == "upload, finalize" and fake.requests[1][3].startswith(b"%PDF")


def test_sik_sozcugu_beklenen_sozcuge_cevrilir():
    from sk import answers as A
    assert A.parse("Soru 6, Edirne, 105")["spoken"] == "Soru 6, Erzurum, 105", "aynı harfle başlayan başka şehir düzeltilir"
    assert A.parse("Soru 7, E, 105")["option"] == "Erzurum" and A.parse("Soru 8, B şıkkı, Yağmur")["option"] == "Bursa"
    assert A.parse("Soru 9, İ, x")["option"] == "İ" and A.parse("Soru 9, Denizli, x")["option"] == "Denizli"
    assert A.parse("Soru 3, Ankara")["spoken"] == "Soru 3, Ankara", "şıksız sorunun şehir adlı cevabına dokunulmaz"


def test_eksi_isareti_cevapta_korunur_ve_eksi_diye_okunur():
    """ALES 2023/3 (26.11.2026): cevabı -39 ve -1/3 olan sorular "39" ve "1/3" diye yazılıp okundu; tire ayraç sanılıp atılıyordu."""
    from sk import answers as A, talk as T
    assert A.parse("Soru 10, Ceyhan, -39") == {"number": 10, "option": "Ceyhan", "text": "-39", "spoken": "Soru 10, Ceyhan, -39", "trace": ""}
    assert A.parse("Soru 11, Ceyhan,-1/3")["text"] == "-1/3" and A.parse("Soru 8, Adana, –0,4")["text"] == "-0,4"
    assert A.parse("Soru 12, Denizli -5")["text"] == "-5" and A.parse("Soru 9: Bursa: -√2")["text"] == "-√2"
    assert A.parse("Soru 3, -5")["spoken"] == "Soru 3, -5", "şıksız sorunun eksi cevabı"
    # tire ayraç olarak kullanıldıysa sayı artı kalır; aralıklar ve sözcükler değişmez
    assert A.parse("Soru 4 - Denizli - 39")["spoken"] == "Soru 4, Denizli, 39" and A.parse("Soru 4-Denizli-39")["text"] == "39"
    assert A.parse("Soru 5, Adana, – 12")["text"] == "12" and A.parse("Soru 7, Erzurum, 3-5")["text"] == "3-5"
    assert A.parse("Soru 13, Ceyhan, - Örgütsel")["text"] == "Örgütsel" and A.parse("Soru 2, Bursa, Yönetim -")["text"] == "Yönetim"
    assert A.parse("Soru 3 - 5")["spoken"] == "Soru 3, 5" and A.parse("Soru 3-5")["spoken"] == "Soru 3, 5"
    assert T.clean_for_speech("Soru 10, Ceyhan, -39") == "Soru 10, Ceyhan, eksi 39"
    assert T.clean_for_speech("Soru 6, Bursa, −7") == "Soru 6, Bursa, eksi 7" and T.clean_for_speech("a = -4") == "a = eksi 4"
    assert T.clean_for_speech("Soru 7, Erzurum, 3-5") == "Soru 7, Erzurum, 3-5" and T.clean_for_speech("2020 - 2021") == "2020 - 2021"
    # 4.3: eksi yalnız rakamın değil değişkenin, parantezin ve kökün önünde de tanınır; "−" ve "–" ile yazılan eksi de "-" olur
    assert A.parse("Soru 9, Bursa, -x + 3")["text"] == "-x + 3" and A.parse("Soru 5, Adana, -a/b")["text"] == "-a/b"
    assert A.parse("Soru 5, Adana, -(x+1)")["text"] == "-(x+1)" and A.parse("Soru 7, Bursa, -2x + 1")["text"] == "-2x + 1"
    assert A.parse("Soru 10, Ceyhan, −39")["text"] == "-39" and A.parse("Soru 10, Ceyhan −39")["spoken"] == "Soru 10, Ceyhan, -39"
    assert A.parse("Soru 9, Bursa, −x")["text"] == "-x" and A.parse("Soru 12: Ceyhan: –7")["text"] == "-7"
    assert A.parse("Soru 6, Denizli, a < -2")["text"] == "a < -2" and A.parse("Soru 4, Adana, (-2, 3)")["text"] == "(-2, 3)"
    # sözcüğün önündeki tire ayraçtır; şık harfi eksi sayılmaz
    assert A.parse("Soru 13, Ceyhan, -Örgütsel Davranış")["text"] == "Örgütsel Davranış" and A.parse("Soru 4 -A")["option"] == "A"
    assert A.parse("Soru 7, Bursa, x-y")["text"] == "x-y" and A.parse("Soru 6, Ceyhan, +, +")["text"] == "+, +"
    assert T.clean_for_speech("Soru 9, Bursa, -x + 3") == "Soru 9, Bursa, eksi x + 3"
    assert T.clean_for_speech("Soru 5, Adana, -(x+1)") == "Soru 5, Adana, eksi (x+1)" and T.clean_for_speech("a < -2") == "a < eksi 2"
    assert T.clean_for_speech("Soru 4, Adana, (-2, 3)") == "Soru 4, Adana, (eksi 2, 3)"
    assert T.clean_for_speech("Soru 13, Ceyhan, -Örgütsel") == "Soru 13, Ceyhan, -Örgütsel", "sözcüğün önündeki tire eksi diye okunmaz"
    # 4.4 (gerçek sınama 29.11.2026, ALES: cevap "+, +, −" iken "+, +" yazıldı): işaret dizisinde baştaki ve sondaki eksi atılmaz
    assert A.parse("Soru 6, Ceyhan, +, +, −")["text"] == "+, +, -" and A.parse("Soru 6, Erzurum, −, +, +")["text"] == "-, +, +"
    assert A.parse("Soru 6, Bursa, -, +, -")["spoken"] == "Soru 6, Bursa, -, +, -" and A.parse("Soru 6, Ceyhan: + + -")["text"] == "+, +, -"
    assert A.parse("Soru 6, Ceyhan, +,+,–")["text"] == "+, +, -" and A.parse("Soru 6, Ceyhan, +, +")["text"] == "+, +"
    assert A.parse("Soru 2, Bursa, Yönetim -")["text"] == "Yönetim" and A.parse("Soru 7, Adana, -")["text"] == "", "tek tire ayraç kalır"
    assert T.clean_for_speech("Soru 6, Ceyhan, +, +, -") == "Soru 6, Ceyhan, artı, artı, eksi"
    assert T.clean_for_speech("Soru 6, Erzurum, -, +, +") == "Soru 6, Erzurum, eksi, artı, artı"
    assert T.clean_for_speech("2020 - 2021") == "2020 - 2021" and T.clean_for_speech("Sonuç -") == "Sonuç -"


def test_yuksek_dusunmede_sure_dolunca_siradaki_modeller_olagan_duzeyde_sorulur(settings, monkeypatch):
    from sk import answers as A, gemini as G
    settings.update({"p2_key": "ANAHTAR-2", "p3_key": "ANAHTAR-3"})
    calls, failures = [], []

    def generate(model, key, body, timeout=150.0, thinking="auto"):
        calls.append((model, timeout, thinking))
        if failures:
            raise failures.pop(0)
        return {"candidates": [{"finishReason": "STOP", "content": {"parts": [{"text": "Soru 1, Adana, Bir"}]}}]}

    monkeypatch.setattr(G, "generate", generate)
    late = lambda: G.GeminiError("Gemini 240 sn içinde cevap vermedi.", "network", timed_out=True)
    busy = lambda: G.GeminiError("Gemini şu anda yoğun ya da ulaşılamıyor (503).", "http", 503)

    failures[:] = [late(), busy()]
    reply = A.AnswerService(settings, sleep=lambda s: None).ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert [(t, k) for _, t, k in calls] == [(240.0, "high"), (150.0, "auto"), (150.0, "auto")], "süre dolunca kalan modeller olağan düzeyde"
    assert len({m for m, _, _ in calls}) == 3 and any("olağan düzeyde" in n for n in reply.notes)

    del calls[:]
    failures[:] = [busy()]                      # süre dolmadıysa (başka bir hata) yüksek düzey sürer
    reply = A.AnswerService(settings, sleep=lambda s: None).ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert [(t, k) for _, t, k in calls] == [(240.0, "high"), (240.0, "high")] and not any("olağan düzeyde" in n for n in reply.notes)

    del calls[:]
    settings.update({"thinking": "auto", "wait_limit": 200})
    failures[:] = [late()]                      # ayar zaten olağan düzeydeyse kullanıcının süresi değişmez
    A.AnswerService(settings, sleep=lambda s: None).ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert [(t, k) for _, t, k in calls] == [(200.0, "auto"), (200.0, "auto")]

    del calls[:]
    settings.update({"thinking": "high", "wait_limit": 240})
    failures[:] = [late()]                      # her soruş yüksek düzeyle yeniden başlar (vazgeçiş hatırlanmaz)
    A.AnswerService(settings, sleep=lambda s: None).ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    A.AnswerService(settings, sleep=lambda s: None).ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert [(t, k) for _, t, k in calls] == [(240.0, "high"), (150.0, "auto"), (240.0, "high")]


def test_eski_ayar_dosyasinda_bekleme_suresi_yukselir(home):
    import json
    from sk.settings import Settings
    path = home / "eski"
    path.mkdir()
    (path / "ayarlar.json").write_text(json.dumps({"wait_limit": 150, "scan_seconds": 45}), encoding="utf-8")
    s = Settings(str(path))
    assert s["wait_limit"] == 240 and s["scan_seconds"] == 45 and s["thinking"] == "high" and s["pdf_pages"] == 2
    (path / "ayarlar.json").write_text(json.dumps({"wait_limit": 150, "thinking": "high"}), encoding="utf-8")
    assert Settings(str(path))["wait_limit"] == 150, "kullanıcının sonradan seçtiği değere dokunulmaz"


def test_cozum_kurallari_dort_alani_kapsar():
    from sk import answers as A
    text = A.SOLVE_SECTION
    for word in ("GENEL:", "SAYISAL", "TÜRKÇE VE SÖZEL", "İNGİLİZCE", "ALAN BİLGİSİ", "Türk Dili ve Edebiyatı", "olamaz", "en az",
                 "şıklarda yoksa", "sağlamasını yap", "yalnız metinde söylenene dayan", "çeviride", "Eser-yazar"):
        assert word in text, word
    assert "cevap biçimi yukarıda anlatıldığı gibidir" in text, "kurallar cevap biçimini değiştirmez"


def test_dusunme_duzeyi_modele_gore_istenir(fake, settings):
    from sk import answers as A, gemini as G
    assert G.thinking_level("gemini-4-argon", "high") == "high" and G.thinking_level("gemini-3.5-flash-lite", "high") == "high"
    assert G.thinking_level("gemini-2.5-pro", "high") is None, "Gemini 2.x bu ayarı tanımaz"
    assert G.thinking_level("gemini-4-argon", "auto") is None and G.thinking_level("gemma-4-27b-it", "auto") == "high"
    settings.update({"thinking": "auto"})
    fake.answer("Soru 1, Adana, Bir")
    A.AnswerService(settings).ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert "thinkingConfig" not in fake.bodies()[0]["generationConfig"]

    # model ayarı reddederse aynı istek ayarsız yeniden gönderilir ve o modele bir daha gönderilmez
    settings.update({"thinking": "high", "p1_model": "gemini-9-deneme"})
    fake.answer("Unknown name thinkingLevel: thinking is not supported", status=400)
    fake.answer("Soru 2, Bursa, İki")
    reply = A.AnswerService(settings).ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert reply.answers[0]["number"] == 2
    assert "thinkingConfig" in fake.bodies()[1]["generationConfig"] and "thinkingConfig" not in fake.bodies()[2]["generationConfig"]
    fake.answer("Soru 3, Ceyhan, Üç")
    A.AnswerService(settings).ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert "thinkingConfig" not in fake.bodies()[3]["generationConfig"]


def test_pdf_az_sayfali_parcalar_halinde_gonderilir(fake, settings, home):
    import base64
    from pypdf import PdfReader
    from sk import pdfsplit
    parts, total = pdfsplit.split(pdf_bytes(5), 2)
    assert total == 5 and [(a, b) for _, a, b in parts] == [(1, 2), (3, 4), (5, 5)]
    assert [len(PdfReader(io.BytesIO(p)).pages) for p, _, _ in parts] == [2, 2, 1]
    assert pdfsplit.split(pdf_bytes(2), 2)[0][0][1:] == (1, 2) and pdfsplit.split(b"pdf degil", 2) == ([(b"pdf degil", 1, 0)], 0)

    settings.update({"pdf_pages": 2})
    flow, speaker = make_flow(settings)
    flow.parallel = 1                   # sahte sunucu cevapları geliş sırasıyla verir: bu sınamada parçalar sırayla sorulur
    path = str(home / "bes.pdf")
    open(path, "wb").write(pdf_bytes(5))
    fake.answer("Soru 1, Adana, Bir\nSoru 2, Bursa, İki")
    fake.answer("yoğun", status=503)
    fake.answer("yoğun", status=503)
    fake.answer("Soru 5, Erzurum, Beş")
    flow.send_pdf(path); flow.wait(30)
    state = flow.state()
    assert [a["number"] for a in state["answers"]] == [1, 2, 5], "cevaplanan parçaların soruları birleşir"
    assert state["error"] == "" and any("Sayfa 3-4 cevaplanamadı" in n for n in state["notes"]), state["notes"]
    bodies = fake.bodies()
    first, last = bodies[0]["contents"][0]["parts"], bodies[-1]["contents"][0]["parts"]
    assert len(PdfReader(io.BytesIO(base64.b64decode(first[0]["inlineData"]["data"]))).pages) == 2
    assert len(PdfReader(io.BytesIO(base64.b64decode(last[0]["inlineData"]["data"]))).pages) == 1
    assert "5 sayfalık belgenin 1-2. sayfalarıdır" in first[1]["text"] and "5 sayfalık belgenin 5-5. sayfalarıdır" in last[1]["text"]
    assert "ilk soruya Soru 1 de" in first[1]["text"], "sıradaki soru ipucu ilk parçada verilir"
    assert "ilk soruya" not in last[1]["text"] and "Soru numaralarını belgeden oku" in last[1]["text"]
    assert speaker.said[-4:] == ["Soru 1, Adana, Bir", "Soru 2, Bursa, İki", "Soru 5, Erzurum, Beş", "Sıradaki soru 6."]


def test_pdf_parcalari_birkaci_birden_sorulur_cevaplar_sirayla_islenir(fake, settings, home):
    import threading
    from sk import answers as A
    from sk.flow import Flow
    settings.update({"pdf_pages": 1})
    gate, active, peak, lock = threading.Event(), [0], [0], threading.Lock()

    class Service:
        """Her parçaya sayfa numarasına göre cevap verir; ilk parça en son biter (sıra yine de belge sırası olmalı)."""
        def ask(self, pdf, system, text, name, cancelled):
            page = int(text.split("belgenin ")[1].split("-")[0])
            with lock:
                active[0] += 1
                peak[0] = max(peak[0], active[0])
            if page == 1:
                gate.wait(10)
            else:
                time.sleep(0.05)
                if page == 4:
                    gate.set()
            with lock:
                active[0] -= 1
            return A.Reply(A.parse_lines("Soru %d, Adana, Sayfa %d" % (page, page)), "Sahte", "", False, "", [])

    speaker = FakeSpeaker()
    flow = Flow(settings, Service(), speaker, camera_live=lambda: True)
    path = str(home / "dort.pdf")
    open(path, "wb").write(pdf_bytes(4))
    flow.send_pdf(path); flow.wait(30)
    state = flow.state()
    assert [a["number"] for a in state["answers"]] == [1, 2, 3, 4] and state["error"] == ""
    assert 2 <= peak[0] <= 3, "aynı anda en çok üç parça sorulur: %d" % peak[0]
    assert speaker.said[-5:-1] == ["Soru %d, Adana, Sayfa %d" % (n, n) for n in (1, 2, 3, 4)], "okuma belge sırasıyladır"


# ------------------------------------------------------------------ kaynaklar
def put(folder, name, size):
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, name), "wb") as f:
        f.write(b"K" * size)


def make_sync(settings):
    from sk import answers as A
    from sk.sources import SourceSync
    return SourceSync(settings, os.environ["SK_HOME"], lambda: A.profiles(settings), sleep=lambda s: None)


def test_secenek_kapaliyken_kaynaklara_dokunulmaz(fake, settings):
    sync = make_sync(settings)
    put(sync.folder, "A.pdf", 2000)
    assert sync.sync_now() is False and sync.lines() == [] and sync.warning() == "" and sync.store_for("ANAHTAR-1") is None
    assert fake.requests == []


def test_senkron_klasoru_depoya_isler_ve_rapor_verir(fake, settings):
    from sk import answers as A
    settings.update({"use_sources": True})
    sync = make_sync(settings)
    put(sync.folder, "A.pdf", 2000)
    put(sync.folder, "B.txt", 3000)
    put(sync.folder, "resim.jpg", 10)
    assert fake.requests == [] and "henüz yüklenmedi, senkronize edin" in " ".join(sync.lines())
    assert "yüklenmemiş" in sync.warning(), "kendiliğinden yükleme yok: kullanıcı düğmeye basar"
    assert sync.sync_now()
    sync.wait(20)
    assert sync.report == ["Senkron tamamlandı: 5 KB boyutunda 2 dosya senkronize edildi (yüklenen 2 (5 KB), depodan silinen 0, değişmeyen 0)."]
    store = sync.store_for("ANAHTAR-1")
    assert store and sync.warning() == "" and "2 kaynak hazır" in " ".join(sync.lines())
    assert any("resim.jpg: desteklenmeyen tür" in l for l in sync.lines())

    # ikinci senkron: değişmeyen dosya yeniden gönderilmez
    before = len(fake.requests)
    sync.sync_now(); sync.wait(20)
    assert sync.report[0].endswith("(yüklenen 0, depodan silinen 0, değişmeyen 2).")
    assert not any("upload" in p for p in fake.paths()[before:])

    # klasörden silinen depodan silinir, yeni konan yüklenir
    os.remove(os.path.join(sync.folder, "B.txt"))
    put(sync.folder, "C.pdf", 4000)
    assert "klasör değişmiş, senkronize edin" in " ".join(sync.lines()) and "senkronize değil" in sync.warning()
    sync.sync_now(); sync.wait(20)
    assert sync.report == ["Senkron tamamlandı: 6 KB boyutunda 2 dosya senkronize edildi (yüklenen 1 (4 KB), depodan silinen 1, değişmeyen 1)."]
    assert sorted(d["displayName"] for d in fake.stores[store]["docs"].values()) == ["A.pdf", "C.pdf"]

    # cevap isteğine dosya arama aracı ve kaynak talimatı girer; günlüğe hangi kaynağa dayandığı yazılır
    fake.answer("Soru 1, Adana, Bir", chunks=["A.pdf", "A.pdf", "C.pdf"])
    service = A.AnswerService(settings, source_store=sync.store_for, on_source_rejected=sync.note_rejection)
    reply = service.ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    body = fake.bodies()[-1]
    assert body["tools"] == [{"file_search": {"file_search_store_names": [store]}}]
    assert "KAYNAĞA uy" in body["systemInstruction"]["parts"][2]["text"]
    assert reply.sources == "cevap 3 kaynak parçasına dayandı: A.pdf ×2, C.pdf ×1"

    # Gemini depoyu reddederse cevap kaynaksız alınır ve kullanıcı uyarılır
    fake.answer("File search is not supported", status=400)
    fake.answer("Soru 2, Bursa, İki")
    reply = service.ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert reply.answers[0]["number"] == 2 and "tools" not in fake.bodies()[-1]
    assert reply.notes == ["Gemini kaynak deposunu kabul etmedi; cevap kaynaksız verildi."]
    assert "Gemini depoyu kabul etmedi" in " ".join(sync.lines())


def test_her_bolumun_kaynagi_ayri_depoda_ve_yalniz_secili_bolum_sorulur(fake, settings):
    # Kullanıcı isteği 3.12.2026: sekiz dersin kaynağı tek depodaydı; sorular yalnız ilgili bölümün kaynaklarıyla sorulsun
    from sk import answers as A, sources as S
    assert [S.section_number(n) for n in ("1. Bölüm", "Bölüm 2", "3 - Halk Edebiyatı", "Eski Türk Edebiyatı", "2024 notları", "0. Bölüm")] \
        == [1, 2, 3, None, None, None]
    assert S.store_title(0) == S.STORE_TITLE and S.store_title(2) == "Sesli Kontrol Kaynaklar - Bölüm 2"
    settings.update({"use_sources": True})
    sync = make_sync(settings)
    put(sync.folder, "Ortak.pdf", 2000)
    second = os.path.join(sync.folder, "2. Bölüm")
    os.makedirs(second)
    put(second, "Halk.pdf", 3000)
    os.makedirs(os.path.join(sync.folder, "3. Bölüm"))
    os.makedirs(os.path.join(sync.folder, "Notlar"))
    lines = " | ".join(sync.lines())
    assert "2. bölüm (2. Bölüm): 1 kaynak" in lines and "Boş bölüm klasörleri: 3. Bölüm" in lines
    assert "Notlar klasörü: adında bölüm numarası yok" in lines
    assert sync.sync_now()
    sync.wait(20)
    assert sync.report == ["Ortak: Senkron tamamlandı: 2 KB boyutunda 1 dosya senkronize edildi (yüklenen 1 (2 KB), depodan silinen 0, değişmeyen 0).",
                           "2. bölüm: Senkron tamamlandı: 3 KB boyutunda 1 dosya senkronize edildi (yüklenen 1 (3 KB), depodan silinen 0, değişmeyen 0)."]
    common, own = sync.store_for("ANAHTAR-1"), sync.store_for("ANAHTAR-1", 2)
    assert common and own and common != own and sync.store_for("ANAHTAR-1", 3) is None and sync.warning() == ""
    assert sorted(st["title"] for st in fake.stores.values()) == ["Sesli Kontrol Kaynaklar", "Sesli Kontrol Kaynaklar - Bölüm 2"]
    assert [d["displayName"] for d in fake.stores[own]["docs"].values()] == ["Halk.pdf"]
    # İsteğe ortak depo ile yalnız seçili bölümün deposu girer
    assert sync.request_store("ANAHTAR-1") == common, "bölüm seçilmediyse yalnız ortak kaynaklar"
    settings.update({"source_section": 1})
    assert sync.request_store("ANAHTAR-1") == common, "başka bölümün kaynağı isteğe girmez"
    settings.update({"source_section": 2})
    assert sync.request_store("ANAHTAR-1") == common + "," + own
    assert "ortak kaynaklar ve 2. bölümün kaynakları" in " | ".join(sync.lines())
    fake.answer("Soru 1, Adana, Bir", chunks=["Halk.pdf"])
    service = A.AnswerService(settings, source_store=sync.request_store, on_source_rejected=sync.note_rejection)
    service.ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert fake.bodies()[-1]["tools"] == [{"file_search": {"file_search_store_names": [common, own]}}]
    # Bölüm klasörü boşaltılırsa deposu da boşaltılır
    os.remove(os.path.join(second, "Halk.pdf"))
    sync.sync_now(); sync.wait(20)
    assert fake.stores[own]["docs"] == {} and sync.store_for("ANAHTAR-1", 2) is None and sync.request_store("ANAHTAR-1") == common


def test_cevap_vermeyen_model_sonraki_gonderimde_sona_alinir(settings, monkeypatch):
    # Gerçek sınama 3.12.2026 (iPhone): üç ücretli model her taramada sırayla beklendi, cevap 10 dakika sonra dördüncü modelden geldi
    from sk import answers as A, gemini as G
    settings.update({"p2_key": "ANAHTAR-2", "thinking": "auto"})
    calls, failures = [], []

    def generate(model, key, body, timeout=150.0, thinking="auto"):
        calls.append(model)
        if failures:
            raise failures.pop(0)
        return {"candidates": [{"finishReason": "STOP", "content": {"parts": [{"text": "Soru 1, Adana, Bir"}]}}]}

    monkeypatch.setattr(G, "generate", generate)
    service = A.AnswerService(settings, sleep=lambda s: None)
    now = [1000.0]
    service.clock = lambda: now[0]
    failures[:] = [G.GeminiError("Gemini 150 sn içinde cevap vermedi.", "network", timed_out=True)]
    service.ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert calls == ["gemini-4-neon", "gemini-4-hydrogen"]
    del calls[:]
    service.ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert calls == ["gemini-4-hydrogen"], "cevap vermeyen model beklenmedi; istek doğrudan cevap veren modele gitti"
    # 429 döndüren de sona alınır; cevap verince yerine döner; süre dolunca yeniden kendi sırasında denenir
    del calls[:]
    failures[:] = [G.GeminiError("Kota ya da hız sınırı aşıldı.", "quota", 429)]
    service.ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert calls == ["gemini-4-hydrogen", "gemini-4-neon"], "ikisi de sondaysa yuva sırası; cevap birinciden geldi"
    del calls[:]
    service.ask(pdf_bytes(), A.DOC_SYSTEM, "x")
    assert calls == ["gemini-4-neon"], "cevap veren model yerine döndü, 429 veren sonda"
    now[0] += A.SLOW_PENALTY + 1
    assert [p["model"] for p in service.file_order(A.profiles(settings))][:2] == ["gemini-4-neon", "gemini-4-hydrogen"]


def test_googlein_hata_aciklamasi_gunluk_icin_alinir():
    from sk import gemini as G
    obj = {"error": {"code": 429, "status": "RESOURCE_EXHAUSTED", "message": "Quota exceeded\nfor the project",
                     "details": [{"reason": "RATE_LIMIT_EXCEEDED",
                                  "violations": [{"quotaId": "GenerateContentInputTokensPerModelPerMinute", "quotaMetric": "input_token_count"}]}]}}
    assert G.raw_error(obj) == ("RESOURCE_EXHAUSTED | Quota exceeded for the project | neden: RATE_LIMIT_EXCEEDED | "
                                "kota: GenerateContentInputTokensPerModelPerMinute input_token_count")
    assert G.raw_error({}) == "" and G.raw_error({"error": "x"}) == ""


def test_yuklenemeyen_dosya_raporda_adiyla_yer_alir(fake, settings):
    settings.update({"use_sources": True})
    sync = make_sync(settings)
    put(sync.folder, "A.pdf", 2000)
    put(sync.folder, "B.txt", 3000)
    fake.fail_uploads.add("A.pdf")
    sync.sync_now(); sync.wait(20)
    text = sync.report[0]
    assert text.startswith("Senkron eksik kaldı: 3 KB boyutunda 1 dosya senkronize edildi (yüklenen 1 (3 KB)")
    assert "Yüklenemeyen 1 dosya: A.pdf (" in text and "Unsupported file" in text


# ------------------------------------------------------------------ akış: PDF ve kamera taraması
def make_flow(settings, live=True):
    from sk import answers as A
    from sk.flow import Flow
    speaker = FakeSpeaker()
    flow = Flow(settings, A.AnswerService(settings, sleep=lambda s: None), speaker, camera_live=lambda: live)
    return flow, speaker


def test_pdf_ile_soru_gonderilir_cevaplar_kaydedilir_ve_okunur(fake, settings, home):
    flow, speaker = make_flow(settings)
    path = str(home / "sorular.pdf")
    with open(path, "wb") as f:
        f.write(pdf_bytes(3))
    fake.answer("Soru 1, Adana, Bir\nSoru 2, Denizli, İki\nSoru 3, Erzurum, Üç")
    ok, why = flow.send_pdf(path)
    assert ok, why
    flow.wait(20)
    state = flow.state()
    assert state["phase"] == "idle" and state["error"] == "" and state["expected"] == 4
    assert [(a["number"], a["option"], a["origin"]) for a in state["answers"]] == [(1, "Adana", "pdf"), (2, "Denizli", "pdf"), (3, "Erzurum", "pdf")]
    assert speaker.said == ["PDF gönderiliyor.", "Soru 1, Adana, Bir", "Soru 2, Denizli, İki", "Soru 3, Erzurum, Üç", "Sıradaki soru 4."]
    saved = open(os.path.join(state["session_dir"], "cevaplar.txt"), encoding="utf-8").read()
    assert "2. Soru / Denizli / İki\t(pdf, " in saved, "dosyada satır soru numarasıyla başlar; okunan cümle değişmez"
    body = fake.bodies()[0]
    assert body["systemInstruction"]["parts"][0]["text"].startswith("Sen bir sınav okuyucu asistansın. Mesajda bir soru belgesi (PDF) var")

    # ikinci gönderimde sıradaki soru ipucu olarak gider; cevaplar yeniden okunabilir
    fake.answer("Soru 4, Bursa, Dört")
    flow.send_pdf(path); flow.wait(20)
    assert "ilk soruya Soru 4 de" in fake.bodies()[1]["contents"][0]["parts"][1]["text"] and flow.state()["expected"] == 5
    speaker.said.clear()
    assert flow.repeat()[0]
    flow.wait(20)
    # Tekrarda (kullanıcı kararı 5.12.2026) yalnız soru numarası ve şehir kodlu şık okunur; doğru cevabın metni okunmaz, ara 1 saniyedir
    assert speaker.said == ["Soru 1, Adana.", "Soru 2, Denizli.", "Soru 3, Erzurum.", "Soru 4, Bursa."]
    from sk import flow as FL
    assert FL.REPEAT_GAP == 1.0
    assert FL.short_text({"number": 7, "other": 2, "option": "Adana", "spoken": "Soru 7, Adana, Uzun metin"}) == "Başka bölüm 2, soru 7, Adana."
    assert FL.short_text({"number": 9, "other": 0, "option": "", "spoken": "Soru 9, çözülemeyen cevap"}) == "Soru 9, çözülemeyen cevap", \
        "şıkkı çözülememiş cevap atlanmaz: kayıtlı cümlesi okunur"
    assert flow.clear()[0] and flow.state()["answers"] == [] and flow.state()["expected"] == 1


# ---------------------------------------------------------------- aynı numaralı sorular (4.5)
ARILAR = "Arıların polen taşıması yüz milyon yıldır doğadaki || Arılar bal yapar"
KESIR = "3/5 − 2/3 işleminin sonucu kaçtır || −4"
FAKTORIYEL = "7!·5!·3! / 16! işleminin sonucu kaçtır || 1/2"
AYNA = "İnsan sabah ayna karşısında giyeceğini seçerken aslında günün || Kıyafetin güzelliği"
TANZIMAT = "Aşağıdakilerden hangisi Tanzimat dönemi yazarlarından biridir || Namık Kemal"


def test_soru_izi_cevap_satirindan_ayrilir_ve_okunmaz():
    from sk import answers as A
    item = A.parse("Soru 4, Denizli, Örgütsel Davranış || Aşağıdakilerden hangisi yönetimin işlevlerinden biri değildir || Planlama")
    assert (item["number"], item["option"], item["text"]) == (4, "Denizli", "Örgütsel Davranış")
    assert item["spoken"] == "Soru 4, Denizli, Örgütsel Davranış", "iz okunmaz"
    assert item["trace"] == "Aşağıdakilerden hangisi yönetimin işlevlerinden biri değildir || Planlama"
    assert A.parse("Soru 4, Denizli, Örgütsel Davranış")["trace"] == ""
    assert A.parse("Soru 10, Ceyhan, -39 || x gerçel sayısı için || -39")["text"] == "-39"
    lines = A.parse_lines("Soru 1, Adana, A || Birinci sorunun başı || I\nSoru 2, Bursa, B || İkinci sorunun başı || II")
    assert [l["spoken"] for l in lines] == ["Soru 1, Adana, A", "Soru 2, Bursa, B"]
    assert [l["trace"] for l in lines] == ["Birinci sorunun başı || I", "İkinci sorunun başı || II"]
    assert "SORU İZİ" in A.PAGE_SYSTEM and "SORU İZİ" in A.DOC_SYSTEM and A.PAGE_SYSTEM.startswith(A.PR.PAGE_SYSTEM)


def test_ayni_soru_ile_farkli_soru_izden_ayirt_edilir():
    from sk import answers as A
    assert A.compare(AYNA, AYNA) == "same"
    assert A.compare(AYNA, "İnsan sabah ayna karsisinda giyecegini secerken aslinda günün anlamını || Kiyafetin guzelligi ile") == "same"
    assert A.compare(AYNA, "sabah ayna karşısında giyeceğini seçerken aslında günün") == "same", "başı kesik okunmuş, şık yazılmamış"
    assert A.compare(KESIR, "(3/5) - (2/3) işleminin sonucu kaçtır? || -4") == "same", "formül farklı yazılmış"
    assert A.compare(AYNA, ARILAR) == "different" and A.compare(KESIR, ARILAR) == "different"
    assert A.compare(KESIR, FAKTORIYEL) == "different", "kalıp aynı (işleminin sonucu kaçtır) ama A şıkları farklı"
    assert A.compare("", AYNA) is None and A.compare(AYNA, " || ") is None and A.compare("3", "3") is None
    assert A.compare(AYNA, "İnsan sabah ayna karşısında bambaşka şeyler düşünür ve hiçbir") == "unsure"


def test_yeni_cevabin_yeri_ayni_soruysa_ustune_farkliysa_baska_bolume():
    from sk import answers as A
    def known(other, trace, answer):
        return {"other": other, "trace": trace, "answer": answer}
    assert A.place(AYNA, "Ceyhan x", []) == (0, False)
    # Kullanıcı 1.12.2026: "aynı soruyu ikinci defa okutup farklı cevap alırsa bunu eskisinin üzerine yazabilmeli"
    assert A.place(AYNA, "Denizli başka", [known(0, AYNA, "Ceyhan x")]) == (0, True)
    assert A.place(ARILAR, "Adana y", [known(0, AYNA, "Ceyhan x"), known(1, ARILAR, "Erzurum z")]) == (1, True)
    # Farklı soru kaybolmaz: en çok üç başka bölüm
    assert A.place(ARILAR, "Erzurum z", [known(0, AYNA, "Ceyhan x")]) == (1, False)
    assert A.place(KESIR, "Bursa -2", [known(0, AYNA, "Ceyhan x"), known(1, ARILAR, "Erzurum z")]) == (2, False)
    full = [known(0, AYNA, "Ceyhan x"), known(1, ARILAR, "Erzurum z"), known(2, KESIR, "Bursa -2")]
    assert A.place(FAKTORIYEL, "Adana 1/2", full) == (3, False)
    assert A.place(TANZIMAT, "Adana Namık Kemal", full + [known(3, FAKTORIYEL, "Adana 1/2")]) == (0, True), "üç sıra da dolu: eski davranış"
    # İz yoksa eski davranış
    assert A.place("", "Bursa y", [known(0, AYNA, "Ceyhan x")]) == (0, True)
    assert A.place(ARILAR, "Bursa y", [known(0, "", "Ceyhan x")]) == (0, True)
    # Kararsız: cevap aynıysa aynı soru, farklıysa ayrıca saklanır (hiçbir cevap kaybolmaz)
    yarim = "İnsan sabah ayna karşısında bambaşka şeyler düşünür ve hiçbir"
    assert A.place(yarim, "Ceyhan x", [known(0, AYNA, "Ceyhan x")]) == (0, True)
    assert A.place(yarim, "Adana y", [known(0, AYNA, "Ceyhan x")]) == (1, False)


def test_ayni_numarali_farkli_soru_baska_bolum_olarak_saklanir(fake, settings, home):
    flow, speaker = make_flow(settings)
    path = str(home / "sorular.pdf")
    with open(path, "wb") as f:
        f.write(pdf_bytes(1))
    fake.answer("Soru 7, Bursa, 1/2 || %s\nSoru 9, Bursa, II || I. Araştırmada elde edilen bulgulara göre imparatorluğu yok || I" % KESIR)
    ok, why = flow.send_pdf(path)
    assert ok, why
    flow.wait(20)
    # İkinci gönderim: 7 başka bir soru (başka bölüm), 9 aynı soru ama cevabı değişti (üzerine yazılır)
    fake.answer("Soru 7, Erzurum, Arıların polen taşıması || %s\n"
                "Soru 9, Erzurum, V || I. Araştırmada elde edilen bulgulara göre, imparatorluğu yok olmaya || I" % ARILAR)
    ok, why = flow.send_pdf(path)
    assert ok, why
    flow.wait(20)
    fake.answer("Soru 7, Ceyhan, Kıyafetler anlam kazanır || %s" % AYNA)
    ok, why = flow.send_pdf(path)
    assert ok, why
    flow.wait(20)
    state = flow.state()
    assert [(a["number"], a["other"], a["option"]) for a in state["answers"]] == [(7, 0, "Bursa"), (7, 1, "Erzurum"), (7, 2, "Ceyhan"), (9, 0, "Erzurum")]
    assert "Soru 7, Erzurum, Arıların polen taşıması, başka bölüm 1" in speaker.said and "Soru 9, Erzurum, V" in speaker.said
    saved = open(os.path.join(state["session_dir"], "cevaplar.txt"), encoding="utf-8").read().split("\n")
    assert [line.split("\t")[0] for line in saved if line] == [
        "7. Soru / Bursa / 1/2", "Başka Bölüm 1 - 7. Soru / Erzurum / Arıların polen taşıması",
        "Başka Bölüm 2 - 7. Soru / Ceyhan / Kıyafetler anlam kazanır", "9. Soru / Erzurum / V"]
    assert state["expected"] == 10
    ok, why = flow.clear()
    assert ok and flow.state()["answers"] == []


def test_gemini_hatasi_ekrana_yazilir_ve_program_hazir_kalir(fake, settings, home):
    flow, speaker = make_flow(settings)
    path = str(home / "s.pdf")
    open(path, "wb").write(pdf_bytes())
    fake.answer("API key not valid", status=400)
    flow.send_pdf(path); flow.wait(20)
    state = flow.state()
    assert state["phase"] == "idle" and "anahtarı geçersiz" in state["error"] and speaker.said[-1] == state["error"]
    assert flow.send_pdf(str(home / "yok.pdf")) == (False, "PDF dosyası bulunamadı.")


def test_kamera_taramasi_kareleri_secer_pdf_yapar_ve_gonderir(fake, settings):
    from sk.decoder import DecodedFrame
    settings.update({"scan_seconds": 10, "scan_rate": 2})
    flow, speaker = make_flow(settings)
    now = [1000.0]
    flow.clock = lambda: now[0]
    flow.sleep = lambda s: time.sleep(0.001)
    fake.answer("Soru 27, Adana, Bir\nSoru 28, Bursa, İki")
    flow.expected = 27
    ok, why = flow.start_scan()
    assert ok, why
    deadline = time.time() + 5
    while flow.phase != "scanning" or flow._collector is None:
        assert time.time() < deadline
        time.sleep(0.005)
    for i in range(110):                     # 11 sn boyunca saniyede 10 kare; görüntü yavaşça kayar
        rgb, gray = page(i // 20, shift=(i // 10) % 6)
        now[0] = 1000.0 + i * 0.1
        flow.feed(DecodedFrame(rgb, gray, now[0], True))
    flow.wait(30)
    state = flow.state()
    assert state["error"] == "" and [a["number"] for a in state["answers"]] == [27, 28] and state["answers"][0]["origin"] == "kamera"
    assert "kare seçildi" in state["scan_report"] and state["last_pdf"].startswith("tarama_")
    body = fake.bodies()[0]
    text = body["contents"][0]["parts"][1]["text"]
    assert "ona Soru 27 de" in text and "Çekim serbest taramaydı" in text and "fotoğraflık PDF" in text
    assert body["systemInstruction"]["parts"][0]["text"].startswith("Sen bir sınav okuyucu asistansın. Mesajda bir sınav kitapçığının görüntüleri var")
    assert speaker.said[0] == "Tarama başladı. 10 saniye." and "Tarama bitti. Gönderiliyor." in speaker.said and speaker.said[-1] == "Sıradaki soru 29."
    assert os.path.getsize(os.path.join(state["session_dir"], state["last_pdf"])) > 1000


def test_gonderilmeyecek_kadar_kotu_tarama_gonderilmez_yeniden_tarama_istenir(fake, settings):
    """Kullanıcı kararı 4.12.2026: kamera sayfayı görmediyse tarama Gemini'ye gitmez; art arda iki kezden sonra yine de gönderilir."""
    from sk import frames as F
    from sk import flow as FL
    from sk.decoder import DecodedFrame
    sig = np.zeros((16, 24), np.float32)
    good = [F.Shot(b"x", i * 0.5, 800.0, 1.0, True, sig) for i in range(20)]
    empty = [F.Shot(b"x", i * 0.5, 4.0, 1.0, True, sig) for i in range(20)]
    broken = [F.Shot(b"x", i * 0.5, 900.0, 2.0, False, sig) for i in range(20)]
    assert F.unsendable(good) == (False, 0) and F.unsendable(empty) == (True, 20) and F.unsendable(broken) == (True, 20)
    assert F.unsendable(empty[:17] + good[:3]) == (False, 17), "karelerin onda birinden fazlası iyiyse tarama gider"
    assert F.unsendable(empty[:5]) == (False, 5), "az kareli taramada hüküm verilmez"

    settings.update({"scan_seconds": 10, "scan_rate": 2})
    flow, speaker = make_flow(settings)
    now = [1000.0]
    flow.clock = lambda: now[0]
    flow.sleep = lambda s: time.sleep(0.001)
    fake.answer("Soru 1, Adana, Bir")

    def scan(blur):
        ok, why = flow.start_scan()
        assert ok, why
        deadline = time.time() + 5
        while flow.phase != "scanning" or flow._collector is None:
            assert time.time() < deadline
            time.sleep(0.005)
        start = now[0]
        for i in range(110):
            rgb, gray = page(i // 20, blur=blur, shift=(i // 10) % 6)
            now[0] = start + i * 0.1
            flow.feed(DecodedFrame(rgb, gray, now[0], True))
        flow.wait(30)
        now[0] += 100
        return flow.state()

    for attempt in range(FL.MAX_REJECTED):       # odak dışı görüntü: iki kez geri çevrilir
        state = scan(blur=12)
        assert state["error"] == FL.REJECTED_TEXT and state["answers"] == [] and "GÖNDERİLMEDİ" in state["scan_report"]
        assert speaker.said[-1] == FL.REJECTED_TEXT and fake.bodies() == [], "kötü tarama Gemini'ye gitmez"
        assert len([n for n in os.listdir(state["session_dir"]) if n.startswith("gonderilmeyen_")]) >= 1
    state = scan(blur=12)                        # üçüncü kez de kötü: kullanıcı kilitlenmesin diye gönderilir
    assert state["error"] == "" and FL.FORCED_TEXT in speaker.said and len(fake.bodies()) == 1
    fake.answer("Soru 2, Bursa, İki")
    state = scan(blur=0)                         # iyi tarama olağan yoldan gider
    assert state["error"] == "" and speaker.said.count("Tarama bitti. Gönderiliyor.") == 1 and len(fake.bodies()) == 2


def test_kamera_goruntusu_yokken_tarama_baslamaz(settings):
    flow, _ = make_flow(settings, live=False)
    ok, why = flow.start_scan()
    assert not ok and "Kamera görüntüsü yok" in why


# ------------------------------------------------------------------ uygulama ve ekran: düğmeler, ayarlar, PDF yükleme
class FakeVoice:
    def __init__(self):
        self.on_status = self.on_heard = self.on_command = None
        self.commands, self.only_commands, self.mic_name, self.started = {}, None, "", None

    def set_commands(self, commands):
        self.commands = commands

    def start(self, trigger, threshold, engine):
        self.started = (trigger, threshold, engine)

    def stop(self):
        pass


def call(server, path, body=None, raw=None):
    url = "http://127.0.0.1:%d%s" % (server.port, path)
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(url, data=data, headers={"X-SK-Key": server.key, "Host": "127.0.0.1:%d" % server.port})
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.loads(r.read().decode())


def test_ekran_dugmeleri_ve_sesli_komutlar_ayni_isi_yapar(fake, settings, home):
    from sk.app import App, COMMANDS
    from sk.webui import start_server
    settings.update({"source": "pdf"})
    voice, speaker = FakeVoice(), FakeSpeaker()
    app = App(os.environ["SK_HOME"], speaker=speaker, voice=voice)
    server = start_server(app, "gizli-anahtar-123456", 0)
    try:
        app.start()
        assert voice.commands == COMMANDS and voice.started is not None, "sesli komutlar dinlenir"
        state = call(server, "/api/state")
        assert state["source"] == "pdf" and state["flow"]["phase"] == "idle" and state["settings"]["p1_key"] == "ANAHTAR-1"
        assert state["sources"]["lines"] == [], "kaynak seçeneği kapalıyken satır yok"
        page_html = urllib.request.urlopen("http://127.0.0.1:%d/?k=%s" % (server.port, server.key)).read().decode()
        assert "Taramayı başlat" in page_html and "PDF dosyası" in page_html and "Dosyaları senkronize et" in page_html
        with pytest.raises(urllib.error.HTTPError):
            urllib.request.urlopen("http://127.0.0.1:%d/api/state" % server.port)

        assert call(server, "/api/command", {"name": "scan"})["ok"] is False, "PDF kaynağında kamera taraması başlamaz"
        assert call(server, "/api/command", {"name": "pdf"}) == {"ok": False, "message": "Önce ekrandan bir PDF dosyası seçin."}
        fake.answer("Soru 1, Adana, Bir")
        assert call(server, "/api/pdf?name=deneme.pdf", raw=pdf_bytes())["ok"] is True
        app.flow.wait(20)
        assert call(server, "/api/state")["flow"]["answers"][0]["option"] == "Adana"
        assert call(server, "/api/pdf?name=x.pdf", raw=b"pdf degil")["ok"] is False

        # sesli komut: "PDF gönder" son seçilen dosyayı yeniden gönderir; "yeni test" cevapları siler
        fake.answer("Soru 2, Bursa, İki")
        voice.on_command("pdf", "pdf gönder")
        app.flow.wait(20)
        assert [a["number"] for a in app.flow.state()["answers"]] == [1, 2]
        voice.on_command("new", "yeni test")
        assert app.flow.state()["answers"] == []

        assert call(server, "/api/settings", {"use_sources": True, "scan_seconds": 45})["changed"] == ["scan_seconds", "use_sources"]
        state = call(server, "/api/state")
        assert state["settings"]["scan_seconds"] == 45 and any("Klasörde kaynak yok" in l for l in state["sources"]["lines"])
        assert os.path.isdir(app.sources.folder), "seçenek açılınca Kaynaklar klasörü hazırlanır"
        fake.answer("tamam")
        assert call(server, "/api/key/test", {"slot": 1})["ok"] is True
        assert call(server, "/api/key/test", {"slot": 2}) == {"ok": False, "message": "Anahtar girilmemiş."}
    finally:
        app.stop()
        server.shutdown()


# ------------------------------------------------------------------ kaldırılan modeller (kullanıcı kararı 4.12.2026)
def test_kaldirilan_modeller_kayitli_ayarlarda_bir_kez_yenilenir(tmp_path):
    import json
    from sk import settings as S
    old = {"p1_name": "Ücretli Gemini 4 Argon", "p1_model": "gemini-4-argon", "p2_name": "Ücretli Gemini 3.8 Flash", "p2_model": "gemini-3.8-flash",
           "p3_name": "Ücretli Gemini 3.7 Flash", "p3_model": "gemini-3.7-flash", "p4_name": "Gemini 3.5 Flash-Lite", "p4_model": "gemini-3.5-flash-lite",
           "scan_seconds": 45}
    folder = str(tmp_path)
    with open(tmp_path / "ayarlar.json", "w", encoding="utf-8") as f:
        json.dump(old, f)
    s = S.Settings(folder)
    assert [s["p%d_model" % n] for n in range(1, 7)] == ["gemini-4-neon", "gemini-4-hydrogen", "gemini-3.8-flash",
                                                         "gemini-4-hydrogen", "gemini-3.8-flash", "gemini-3.5-flash-lite"]
    assert [s["p%d_name" % n] for n in range(1, 4)] == ["Ücretli Gemini 4 Neon", "Ücretli Gemini 4 Hydrogen", "Ücretli Gemini 3.8 Flash"]
    assert s["scan_seconds"] == 45, "öteki ayarlara dokunulmaz"
    # Kullanıcı eski modeli bilerek geri yazarsa (kayıt "yenilendi" bilgisini de yazar) bir daha değiştirilmez
    s.update({"p1_model": "gemini-4-argon"})
    assert S.Settings(folder)["p1_model"] == "gemini-4-argon"
    # Kullanıcının sırası, kendi adı ve başka modeller korunur; yalnız 3.8 Flash varsa ona dokunulmaz
    own = {"p1_name": "Hızlı", "p1_model": "gemini-3.7-flash", "p2_name": "Benim", "p2_model": "gemini-9-test",
           "p3_name": "En iyi", "p3_model": " Gemini-4-Argon ", "p4_name": "", "p4_model": ""}
    assert S.renew_models(own) is True
    assert [own["p%d_model" % n] for n in range(1, 4)] == ["gemini-3.8-flash", "gemini-9-test", "gemini-4-neon"]
    assert [own["p%d_name" % n] for n in range(1, 4)] == ["Hızlı", "Benim", "En iyi"]
    only = {"p1_name": "Ücretli Gemini 3.8 Flash", "p1_model": "gemini-3.8-flash"}
    assert S.renew_models(only) is False and only["p1_model"] == "gemini-3.8-flash"
    assert S.renew_models(dict(S.DEFAULTS)) is False, "yeni varsayılanlarda değişecek bir şey yok"


# ------------------------------------------------------------------ altı sıra ve anahtarların yerleşmesi (kullanıcı isteği 4.12.2026)
def test_dort_sirali_ayarlar_alti_siraya_cevrilir_ve_anahtarlar_yerlesir(tmp_path):
    import json
    from sk import answers as A, settings as S
    folder = str(tmp_path)
    s = S.Settings(folder)
    assert S.SLOTS == 6 and all(s["p%d_key" % n] == "" for n in range(1, 7)), "yeni kurulumda anahtar yok"
    # Dört sıralı sürümden kalan kayıt: ücretli anahtar yalnız 1. sırada, ücretsiz anahtar 4. sırada; 5-6. sıra ve "six_slots" yok
    s.update({"p1_key": "UCRETLI", "p4_key": "UCRETSIZ", "p4_name": "Gemini 3.5 Flash-Lite", "p4_model": "gemini-3.5-flash-lite"})
    path = tmp_path / "ayarlar.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    for k in ("six_slots", "p5_name", "p5_model", "p6_name", "p6_model"):
        data.pop(k, None)
    path.write_text(json.dumps(data), encoding="utf-8")
    again = S.Settings(folder)
    assert [again["p%d_key" % n] for n in range(1, 7)] == ["UCRETLI"] * 3 + ["UCRETSIZ"] * 3
    assert [p["model"] for p in A.profiles(again)] == ["gemini-4-neon", "gemini-4-hydrogen", "gemini-3.8-flash",
                                                       "gemini-4-hydrogen", "gemini-3.8-flash", "gemini-3.5-flash-lite"]
    assert len({p["name"] for p in A.profiles(again)}) == 6, "adlar ayrıdır: aynı modelin ücretli ve ücretsiz sırası karışmaz"
    # Bir kez yapılır ve kalıcıdır: kullanıcı sonradan bir sırayı boşaltırsa ya da modelini değiştirirse öyle kalır
    again.update({"p6_key": "", "p1_model": "benim-modelim"})
    third = S.Settings(folder)
    assert third["p6_key"] == "" and third["p1_model"] == "benim-modelim" and third["p5_key"] == "UCRETSIZ"
    # Yalnız ücretli anahtar varsa ücretsiz sıralar boş kalır
    only = {"p2_key": " P "}
    S.six_lineup(only)
    assert [only["p%d_key" % n] for n in range(1, 7)] == ["P", "P", "P", "", "", ""]


def test_sayfada_alti_model_ve_ortak_anahtar_alanlari_var():
    from sk import page
    text = page.PAGE if hasattr(page, "PAGE") else page.HTML
    assert "n <= 6" in text and "paidKey" in text and "freeKey" in text and "Anahtarları yerleştir" in text
