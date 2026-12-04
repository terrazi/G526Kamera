# -*- coding: utf-8 -*-
"""Ayarlar (JSON) ve gizli bilgiler (Windows DPAPI ile sifreli)."""
import base64
import ctypes
import json
import os
import threading

from .applog import log


def data_dir():
    base = os.environ.get("SK_HOME")
    if not base:
        root = os.environ.get("APPDATA") or os.path.join(os.path.expanduser("~"), ".config")
        base = os.path.join(root, "SesliKontrol")
    os.makedirs(base, exist_ok=True)
    return base


def default_local_dir():
    docs = os.path.join(os.path.expanduser("~"), "Documents")
    if not os.path.isdir(docs):
        docs = os.path.expanduser("~")
    return os.path.join(docs, "Sesli Kontrol")


# ----------------------------------------------------------------- DPAPI
class _Blob(ctypes.Structure):
    _fields_ = [("cbData", ctypes.c_ulong), ("pbData", ctypes.POINTER(ctypes.c_char))]


def _dpapi(data, protecting):
    buf = ctypes.create_string_buffer(data, len(data))
    blob_in = _Blob(len(data), ctypes.cast(buf, ctypes.POINTER(ctypes.c_char)))
    blob_out = _Blob()
    crypt32 = ctypes.windll.crypt32
    fn = crypt32.CryptProtectData if protecting else crypt32.CryptUnprotectData
    ok = fn(ctypes.byref(blob_in), None, None, None, None, 0, ctypes.byref(blob_out))
    if not ok:
        raise OSError("DPAPI hatasi")
    try:
        return ctypes.string_at(blob_out.pbData, blob_out.cbData)
    finally:
        ctypes.windll.kernel32.LocalFree(blob_out.pbData)


def protect(data):
    if os.name == "nt":
        try:
            return b"D1" + _dpapi(data, True)
        except Exception as e:  # DPAPI calismazsa bilgiler kaybolmasin
            log("[ayar] DPAPI sifreleme basarisiz (%s), kullanici klasorunde sifresiz saklanacak" % e)
    return b"P0" + base64.b64encode(data)


def unprotect(blob):
    if blob[:2] == b"D1" and os.name == "nt":
        return _dpapi(blob[2:], False)
    if blob[:2] == b"P0":
        return base64.b64decode(blob[2:])
    raise OSError("Bilinmeyen gizli veri bicimi")


SLOTS = 6   # model sırası sayısı (4 idi; kullanıcı kararı 4.12.2026): 1-3 ücretli anahtar, 4-6 ücretsiz anahtar
SECRET_KEYS = ("camera_password", "p1_key", "p2_key", "p3_key", "p4_key", "p5_key", "p6_key")

# Varsayılanlar iPhone programının son sürümüyle (885ddbc) aynıdır: model sırası, kamera kimliği ve parolası, tarama süresi, kare hızı
DEFAULTS = {
    # ---- kaynak: sorular nereden gelir
    "source": "wifi",             # wifi: Wi-Fi kamera | webcam: USB / dizüstü kamerası | pdf: PDF dosyası
    "uid": "GHBB-526029-XJPDT",   # Wi-Fi kameranın kimliği
    "camera_ip": "",              # boş: program kendisi bulur
    "camera_password": "123456",
    "stream_quality": 1,          # 1 = Yüksek (1920x1080), 2 = Düşük (640x360)
    "webcam_device": "",          # "Kamera 1" gibi; boşsa bulunan ilk kamera
    # ---- tarama (serbest tarama: kamera sayfaların üzerinde gezdirilir)
    "scan_seconds": 60,           # bir taramanın süresi
    "scan_rate": 2,               # saniyede seçilen kare
    "sent_per_second": 1,         # Gemini'ye saniyede en çok giden kare (1 ya da 2); kamera hızlı kaydıysa ikinci kare de gider
    "thin_frames": True,          # benzer ve bulanık kareleri azalt
    "jpeg_quality": 0.85,
    "high_resolution": True,      # Gemini görüntüyü yüksek çözünürlükte okusun
    "extra_instruction": "",      # kullanıcının Gemini'ye ek talimatı (boş olabilir)
    # ---- Gemini: sırayla denenen dört model, her birinin kendi anahtarı
    # Sıra 4.12.2026'da yenilendi: Google 3.7 Flash'ı kaldırdı (istekleri 3.8 Flash'a yönleniyor: 2. ve 3. sıra aynı modeldi), Argon'u kaldırdı
    # (15.12.2026'dan sonra istekleri en ağır ve en pahalı model Carbon'a yönlenecek). Eski sıra: Argon, 3.8 Flash, 3.7 Flash
    "p1_name": "Ücretli Gemini 4 Neon", "p1_model": "gemini-4-neon", "p1_key": "",
    "p2_name": "Ücretli Gemini 4 Hydrogen", "p2_model": "gemini-4-hydrogen", "p2_key": "",
    "p3_name": "Ücretli Gemini 3.8 Flash", "p3_model": "gemini-3.8-flash", "p3_key": "",
    "models_renewed": False,      # kayıtlı ayarlardaki kaldırılmış modeller yenileriyle bir kez değiştirildi mi (bkz. renew_models)
    # 4-6. sıra ücretsiz anahtarla (kullanıcı kararı 4.12.2026): ücretli anahtar tıkanınca güçlü modeller ücretsiz projeden de denensin
    "p4_name": "Ücretsiz Gemini 4 Hydrogen", "p4_model": "gemini-4-hydrogen", "p4_key": "",
    "p5_name": "Ücretsiz Gemini 3.8 Flash", "p5_model": "gemini-3.8-flash", "p5_key": "",
    "p6_name": "Gemini 3.5 Flash-Lite", "p6_model": "gemini-3.5-flash-lite", "p6_key": "",
    "six_slots": False,           # dört sıralı sürümün ayarları altı sıraya bir kez çevrildi mi (bkz. six_lineup)
    "wait_limit": 240,            # bir modelin cevabı için beklenen süre (sn); dolunca sıradaki model denenir
    "thinking": "high",           # high: Gemini'den en yüksek düşünme düzeyi istenir | auto: modelin kendi varsayılanı
    "pdf_pages": 2,               # PDF dosyası bir istekte en çok bu kadar sayfa olarak gönderilir (az soru = daha dikkatli çözüm)
    "use_sources": False,         # soruları verilen kaynaklara göre cevapla (Kaynaklar klasörü)
    "source_section": 0,          # hangi bölümün kaynakları da kullanılsın (Kaynaklar\N. Bölüm klasörü); 0: yalnız ortak kaynaklar
    # ---- ses
    "read_answers": True,         # cevapları sesli oku
    "answer_gap": 2,              # cevaplar arasında beklenen süre (sn)
    "voice_enabled": True,        # sesli komutlar
    "voice_engine": "auto",       # auto | vosk | windows
    "mic_device": "",
    "voice_threshold": 0.55,
    "tts_engine": "windows",
    "tts_voice": "",              # boş = en uygun Türkçe Windows sesi
    "tts_rate": 0,
    # ---- dosyalar
    "local_dir": "",              # kayıt klasörü (boş = Belgelerim\Sesli Kontrol)
}

RANGES = {"stream_quality": (1, 2), "scan_seconds": (10, 300), "scan_rate": (1, 4), "sent_per_second": (1, 2), "jpeg_quality": (0.5, 0.95),
          "wait_limit": (20, 600), "source_section": (0, 20), "pdf_pages": (1, 20), "answer_gap": (0, 10), "voice_threshold": (0.2, 0.95), "tts_rate": (-10, 10)}
CHOICES = {"source": ("wifi", "webcam", "pdf"), "thinking": ("high", "auto"), "voice_engine": ("auto", "vosk", "windows"), "tts_engine": ("windows",)}
NO_SPACE = tuple("p%d_model" % n for n in range(1, 7)) + tuple("p%d_key" % n for n in range(1, 7))


def _clamp(v, lo, hi):
    return max(lo, min(hi, v))


def _coerce(key, value):
    """Gelen değeri anahtarın türüne ve geçerli aralığına getirir."""
    default = DEFAULTS[key]
    if isinstance(default, bool):
        if isinstance(value, str):
            return value.strip().lower() in ("1", "true", "evet", "on")
        return bool(value)
    if isinstance(default, int):
        value = int(float(value))
    elif isinstance(default, float):
        value = float(value)
    else:
        value = str(value if value is not None else "")
    if key in RANGES:
        value = _clamp(value, *RANGES[key])
    if key in CHOICES and value not in CHOICES[key]:
        value = default
    if isinstance(value, str):
        value = "".join(value.split()) if key in NO_SPACE else value.strip()
    return value


RETIRED_ARGON = ("Ücretli Gemini 4 Argon", "gemini-4-argon")
RETIRED_FLASH = ("Ücretli Gemini 3.7 Flash", "gemini-3.7-flash")
KEPT_FLASH = ("Ücretli Gemini 3.8 Flash", "gemini-3.8-flash")


def renew_models(values):
    """Kayıtlı ayarlardaki kaldırılmış modelleri yenileriyle değiştirir (kullanıcı kararı 4.12.2026); değişen var mı döner. Sıra ve anahtarlar
    korunur: Argon -> Neon; 3.7 Flash -> 3.8 Flash; ikisi de varsa (3.7'nin istekleri zaten 3.8'e gittiği için aynı model iki kez deneniyordu)
    eski 3.8 Flash satırı Hydrogen olur. Ad yalnız eski varsayılan adsa değişir; kullanıcının kendi yazdığı ad ve başka modeller korunur."""
    def model(n):
        return str(values.get("p%d_model" % n, "")).strip().lower()

    both = any(model(n) == KEPT_FLASH[1] for n in range(1, SLOTS + 1)) and any(model(n) == RETIRED_FLASH[1] for n in range(1, SLOTS + 1))
    plan = {RETIRED_ARGON[1]: (RETIRED_ARGON[0], 1), RETIRED_FLASH[1]: (RETIRED_FLASH[0], 3)}
    if both:
        plan[KEPT_FLASH[1]] = (KEPT_FLASH[0], 2)
    changed = False
    for n, current in [(n, model(n)) for n in range(1, SLOTS + 1)]:
        if current not in plan:
            continue
        old_name, slot = plan[current]
        values["p%d_model" % n] = DEFAULTS["p%d_model" % slot]
        if str(values.get("p%d_name" % n, "")).strip() in ("", old_name):
            values["p%d_name" % n] = DEFAULTS["p%d_name" % slot]
        changed = True
    return changed


def six_lineup(values):
    """Dört sıralı sürümün ayarlarını altı sıralı varsayılan düzene çevirir (kullanıcı isteği 4.12.2026: "6 sıralı olsun; ücretli anahtar
    ücretlilere, ücretsiz anahtar ücretsizlere yerleşsin"). Modeller ve adlar varsayılana döner; kayıtlı ücretli anahtar (1-3. sıranın ilk dolu
    anahtarı) 1-3. sıraya, ücretsiz anahtar (eski 4. sıranın anahtarı) 4-6. sıraya yazılır. Biri yoksa onun sıraları boş kalır."""
    paid = next((str(values.get("p%d_key" % n, "")).strip() for n in (1, 2, 3) if str(values.get("p%d_key" % n, "")).strip()), "")
    free = str(values.get("p4_key", "")).strip()
    for n in range(1, SLOTS + 1):
        values["p%d_name" % n] = DEFAULTS["p%d_name" % n]
        values["p%d_model" % n] = DEFAULTS["p%d_model" % n]
        values["p%d_key" % n] = paid if n <= 3 else free


class Settings:
    def __init__(self, directory=None):
        self.dir = directory or data_dir()
        self._lock = threading.RLock()
        self._values = dict(DEFAULTS)
        self._path = os.path.join(self.dir, "ayarlar.json")
        self._secret_path = os.path.join(self.dir, "gizli.bin")
        self._load()
        self._values["models_renewed"] = True   # yenileme _load içinde bir kez yapıldı (sonraki kayıtla dosyaya yazılır)
        if not self._values.get("six_slots"):
            had_file = os.path.exists(self._path)
            if had_file:
                six_lineup(self._values)
            self._values["six_slots"] = True
            if had_file:
                self._save()   # anahtarlar yeni sıralarına kalıcı olarak yazılır

    def _load(self):
        try:
            with open(self._path, "r", encoding="utf-8") as f:
                data = json.load(f)
            for k, v in data.items():
                if k in DEFAULTS and k not in SECRET_KEYS:
                    try:
                        self._values[k] = _coerce(k, v)
                    except (ValueError, TypeError):
                        pass
            # 4.0'dan kalan ayar dosyası ("thinking" yok): eski varsayılan bekleme süresi (150 sn) yüksek düşünme düzeyine kısa gelir
            if "thinking" not in data and data.get("wait_limit") == 150:
                self._values["wait_limit"] = DEFAULTS["wait_limit"]
            # Kaldırılan modeller bir kez yenilenir; sonra kullanıcı eski adı bilerek geri yazarsa öyle kalır
            if not self._values.get("models_renewed"):
                renew_models(self._values)
        except (OSError, ValueError):
            pass
        try:
            with open(self._secret_path, "rb") as f:
                secrets = json.loads(unprotect(f.read()).decode("utf-8"))
            for k in SECRET_KEYS:
                if k in secrets:
                    self._values[k] = str(secrets[k])
        except FileNotFoundError:
            pass
        except Exception as e:
            log("[ayar] gizli bilgiler okunamadi: %s" % e)

    def _save(self):
        plain = {k: v for k, v in self._values.items() if k not in SECRET_KEYS}
        secrets = {k: self._values[k] for k in SECRET_KEYS}
        try:
            tmp = self._path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(plain, f, ensure_ascii=False, indent=2)
            os.replace(tmp, self._path)
            tmp = self._secret_path + ".tmp"
            with open(tmp, "wb") as f:
                f.write(protect(json.dumps(secrets).encode("utf-8")))
            os.replace(tmp, self._secret_path)
        except OSError as e:
            log("[ayar] kaydedilemedi: %s" % e)

    def get(self, key):
        with self._lock:
            return self._values[key]

    def __getitem__(self, key):
        return self.get(key)

    def update(self, changes):
        """Geçerli anahtarları günceller; değişen anahtarların listesini döndürür."""
        changed = []
        with self._lock:
            for k, v in changes.items():
                if k not in DEFAULTS:
                    continue
                try:
                    nv = _coerce(k, v)
                except (ValueError, TypeError):
                    continue
                if self._values[k] != nv:
                    self._values[k] = nv
                    changed.append(k)
            if changed:
                self._save()
        return changed

    def local_dir(self):
        return self.get("local_dir") or default_local_dir()

    def view(self):
        """Arayüze giden ayarlar. Anahtarlar açık yazıyla gider (kullanıcı kararı: gizlenmesin); arayüz yalnız bu bilgisayardan açılır."""
        with self._lock:
            out = dict(self._values)
            out["local_dir_effective"] = self.local_dir()
            return out
