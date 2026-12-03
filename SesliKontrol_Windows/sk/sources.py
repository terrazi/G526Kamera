# -*- coding: utf-8 -*-
"""Soruları verilen kaynaklara göre cevaplama (iPhone programındaki SourceRules / SourceSync'in karşılığı).
Kayıt klasörünün içindeki "Kaynaklar" klasörüne konan belgeler, kullanıcı "Dosyaları senkronize et"e basınca Gemini'nin dosya arama
deposuna işlenir: yeni ya da değişen dosya yüklenir, klasörden silinen depodan silinir, depoda eksilen yeniden yüklenir, değişmeyen
yeniden gönderilmez. Kendiliğinden yükleme yoktur. Bitince rapor yazılır. Seçenek kapalıyken hiçbir şey yapılmaz."""
import hashlib
import json
import os
import re
import threading
import time

from . import gemini as G
from .applog import log

FOLDER = "Kaynaklar"
STORE_TITLE = "Sesli Kontrol Kaynaklar"
MAX_BYTES = 100_000_000
# Bölüm kaynakları (kullanıcı isteği 3.12.2026; iPhone'daki kurallarla aynı): "Kaynaklar" klasörünün içindeki "1. Bölüm", "2. Bölüm"…
# klasörlerinin her biri ayrı bir depoya yüklenir; doğrudan "Kaynaklar" klasöründeki dosyalar bütün bölümler için ortaktır. İsteğe ortak
# depo ile yalnız Ayarlar'da seçili bölümün ("source_section") deposu girer.
MAX_SECTION = 20
STORE_SEPARATOR = ","


def section_folder_name(section):
    return "%d. Bölüm" % section


def store_title(section):
    return "%s - Bölüm %d" % (STORE_TITLE, section) if section > 0 else STORE_TITLE


def section_number(name):
    """Klasör adındaki ilk sayı ("1. Bölüm", "Bölüm 2", "3 - Halk Edebiyatı"); sayı yoksa ya da 1…MAX_SECTION dışındaysa None."""
    found = re.search(r"[0-9]+", name)
    if not found:
        return None
    number = int(found.group())
    return number if 1 <= number <= MAX_SECTION else None


def section_folders(folder):
    """Bölüm klasörleri [(bölüm, yol, ad)] (bölüm sırasıyla) ve kullanılmayacak alt klasörler (nedeniyle)."""
    try:
        names = sorted(n for n in os.listdir(folder) if not n.startswith(".") and os.path.isdir(os.path.join(folder, n)))
    except OSError:
        return [], []
    folders, skipped = [], []
    for name in names:
        section = section_number(name)
        if section is None:
            skipped.append("%s klasörü: adında bölüm numarası yok (“%s” gibi olmalı)" % (name, section_folder_name(1)))
        elif any(f[0] == section for f in folders):
            skipped.append("%s klasörü: %d. bölüm için ikinci klasör" % (name, section))
        else:
            folders.append((section, os.path.join(folder, name), name))
    return sorted(folders), skipped
MIME = {"pdf": "application/pdf", "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "txt": "text/plain", "md": "text/markdown"}
SETTLE_POLLS, SETTLE_PAUSE = 24, 5.0
_PAGE = re.compile(rb"/Type\s*/Page(?![A-Za-z])")


def mime_type(name):
    return MIME.get(os.path.splitext(name)[1].lower().lstrip("."))


def page_count(path):
    """PDF'in sayfa sayısı (yaklaşık: sayfa nesneleri sayılır; sıkıştırılmış yapılı PDF'te 0 dönebilir)."""
    if not path.lower().endswith(".pdf"):
        return 0
    try:
        with open(path, "rb") as f:
            return len(_PAGE.findall(f.read()))
    except OSError:
        return 0


def size_text(size):
    mb = size / 1_000_000.0
    if mb >= 10:
        return "%d MB" % round(mb)
    if mb >= 1:
        return ("%.1f MB" % mb).replace(".", ",")
    return "%d KB" % max(1, size // 1000)


def grouped(number):
    return "{:,}".format(number).replace(",", ".")


def scan(folder):
    """Klasördeki kaynak dosyaları (ada göre) ve yüklenmeyecek olanlar. Dosya: {"name","bytes","pages"}"""
    files, skipped = [], []
    try:
        names = sorted(os.listdir(folder), key=lambda n: n.lower())
    except OSError:
        return files, skipped
    for name in names:
        path = os.path.join(folder, name)
        if name.startswith(".") or name.startswith("~$") or not os.path.isfile(path):
            continue
        if not mime_type(name):
            skipped.append("%s: desteklenmeyen tür (PDF, Word .docx ya da metin olmalı)" % name)
            continue
        size = os.path.getsize(path)
        if size <= 0:
            skipped.append("%s: boş dosya" % name)
        elif size > MAX_BYTES:
            skipped.append("%s: 100 MB'tan büyük (%s)" % (name, size_text(size)))
        else:
            files.append({"name": name, "bytes": size, "pages": page_count(path)})
    return files, skipped


def summary(files):
    parts = ["%d kaynak" % len(files)]
    pages = sum(f["pages"] for f in files)
    if pages:
        parts.append("%s sayfa" % grouped(pages))
    parts.append(size_text(sum(f["bytes"] for f in files)))
    return ", ".join(parts)


def same_content(file, doc, uploaded):
    if doc["title"] in uploaded:
        return uploaded[doc["title"]] == file["bytes"]
    if doc.get("bytes"):
        return doc["bytes"] == file["bytes"]
    return True


def plan(local, remote, uploaded):
    """Depo klasörün aynası olur. Dönüş: {"upload": [...], "remove": [...], "keep": [...]}"""
    by_name = {f["name"]: f for f in local}
    covered, out = set(), {"upload": [], "remove": [], "keep": []}
    for doc in remote:
        file = by_name.get(doc["title"])
        if (file is None or doc["title"] in covered or doc["state"] == "STATE_FAILED"
                or not same_content(file, doc, uploaded)):
            out["remove"].append(doc)
            continue
        covered.add(doc["title"])
        out["keep"].append(doc)
    out["upload"] = [f for f in local if f["name"] not in covered]
    return out


def new_state():
    return {"store": "", "uploaded": {}, "active": [], "pending": [], "failed": {}, "synced": [], "date": 0, "problem": "", "rejected": ""}


def out_of_date(state, files):
    if not state:
        return bool(files)
    return state["synced"] != files or bool(state["pending"] or state["failed"] or state["problem"])


def state_text(state, files):
    if not state or not (state["date"] or state["problem"]):
        return "depoda kaynak yok" if not files else "henüz yüklenmedi, senkronize edin"
    text = "depoda hazır kaynak yok" if not state["active"] else "%d kaynak hazır" % len(state["active"])
    if state["pending"]:
        text += ", %d kaynağı Google işliyor" % len(state["pending"])
    if state["failed"]:
        name = sorted(state["failed"])[0]
        text += ", %d dosya yüklenemedi (%s: %s)" % (len(state["failed"]), name, state["failed"][name])
    if state["problem"]:
        text += "; senkronize edilemedi: " + state["problem"]
    if state["rejected"]:
        text += "; Gemini depoyu kabul etmedi: " + state["rejected"]
    if state["synced"] != files:
        text += "; klasör değişmiş, senkronize edin"
    if state["date"]:
        text += " (son senkron %s)" % time.strftime("%d.%m %H:%M", time.localtime(state["date"]))
    return text


def report_text(r):
    """Senkron bitince kullanıcıya verilen rapor: kaç dosya, ne kadar boyut; yüklenen, silinen, değişmeyen; eksik kalanlar."""
    if r.get("problem"):
        return "Senkron yapılamadı: " + r["problem"]
    complete = not r["failed"] and not r["pending"] and not r["stopped"]
    text = "Senkron tamamlandı: " if complete else "Senkron eksik kaldı: "
    if not r["ready"] and not r["uploaded"] and complete:
        return text + ("klasör boş; depodaki %d kaynak silindi." % r["removed"] if r["removed"] else "klasör boş, depoda kaynak yok.")
    loaded = "yüklenen %d" % len(r["uploaded"])
    if r["uploaded"]:
        loaded += " (%s)" % size_text(sum(f["bytes"] for f in r["uploaded"]))
    text += "%s boyutunda %d dosya senkronize edildi (%s, depodan silinen %d, değişmeyen %d)." % (
        size_text(sum(f["bytes"] for f in r["ready"])), len(r["ready"]), loaded, r["removed"], r["unchanged"])
    if r["pending"]:
        text += " %d dosyayı Google hâlâ işliyor; biraz sonra yeniden senkronize edin." % r["pending"]
    if r["failed"]:
        text += " Yüklenemeyen %d dosya: %s." % (len(r["failed"]), "; ".join("%s (%s)" % kv for kv in sorted(r["failed"].items())))
    if r["stopped"]:
        text += " İşlem sürerken yarıda kaldı; yeniden senkronize edin."
    return text


def key_id(key):
    return hashlib.sha256(key.strip().encode("utf-8")).hexdigest()[:16]


def key_groups(profiles):
    """Ayrı anahtarlar (yuva sırasıyla): [(anahtar, [profil, ...])]. Depo anahtarın projesine aittir."""
    groups = []
    for p in profiles:
        for g in groups:
            if g[0] == p["key"]:
                g[1].append(p)
                break
        else:
            groups.append((p["key"], [p]))
    return groups


def group_label(profiles):
    slots = ["%d." % p["slot"] for p in profiles]
    if len(slots) <= 1:
        return (slots[0] if slots else "") + " profilin anahtarı"
    return ", ".join(slots[:-1]) + " ve " + slots[-1] + " profilin anahtarı"


def _pending(files, remote):
    out = []
    for f in files:
        own = [d for d in remote if d["title"] == f["name"]]
        if not any(d["state"] == "STATE_ACTIVE" for d in own) and any(d["state"] not in ("STATE_ACTIVE", "STATE_FAILED") for d in own):
            out.append(f["name"])
    return out


class SourceSync:
    def __init__(self, settings, directory, profiles, busy_elsewhere=lambda: False, sleep=time.sleep):
        self.s = settings
        self.profiles = profiles                    # () -> kullanılabilir profiller
        self.busy_elsewhere = busy_elsewhere        # tarama / gönderme sürüyor mu: sürerken senkron başlamaz
        self.sleep = sleep
        self.on_change = None
        self._path = os.path.join(directory, "kaynak_durumu.json")
        self._lock = threading.RLock()
        self._thread = None
        self.busy = False
        self.progress = ""
        self.report = []
        try:
            with open(self._path, "r", encoding="utf-8") as f:
                self._states = json.load(f)
        except (OSError, ValueError):
            self._states = {}

    # ---- klasör ve durum
    @property
    def folder(self):
        return os.path.join(self.s.local_dir(), FOLDER)

    def prepare_folder(self):
        try:
            os.makedirs(self.folder, exist_ok=True)
            return True
        except OSError as e:
            log("[kaynak] Kaynaklar klasoru acilamadi: %s" % e)
            return False

    @staticmethod
    def _state_id(key, scope):
        return key_id(key) + ("#%d" % scope if scope > 0 else "")

    def saved(self, key, scope=0):
        """`scope` 0 ortak depodur ("Kaynaklar" klasörünün kendi dosyaları); 1… bölüm deposudur ("N. Bölüm" klasörü)."""
        state = self._states.get(self._state_id(key, scope))
        if not state:
            return None
        full = new_state()
        full.update(state)
        return full

    def _save(self, key, state, scope=0):
        with self._lock:
            self._states[self._state_id(key, scope)] = state
            try:
                with open(self._path, "w", encoding="utf-8") as f:
                    json.dump(self._states, f, ensure_ascii=False)
            except OSError as e:
                log("[kaynak] durum kaydedilemedi: %s" % e)

    def current_section(self):
        """Ayarlar'da seçili bölüm (0: yalnız ortak kaynaklar)."""
        try:
            return int(self.s["source_section"])
        except (KeyError, TypeError, ValueError):
            return 0

    def store_for(self, key, scope=0):
        """Bu anahtarın bir deposu: seçenek açık ve depoda hazır kaynak varsa adı, yoksa None."""
        if not self.s["use_sources"]:
            return None
        state = self.saved(key, scope)
        return state["store"] if state and state["store"] and state["active"] else None

    def request_store(self, key):
        """Cevap istenirken kullanılacak depolar: ortak depo ve seçili bölümün deposu (hazır olanlar), virgülle birleşik; yoksa None."""
        names = [self.store_for(key)]
        section = self.current_section()
        if section > 0:
            names.append(self.store_for(key, section))
        names = [n for n in names if n]
        return STORE_SEPARATOR.join(names) if names else None

    def scopes(self):
        """Eşitlenecek depolar [(bölüm, klasör, dosyalar, yüklenmeyecekler)], boş bölüm klasörleri ve kullanılmayacak alt klasörler.
        Klasörü boşalmış ya da silinmiş ama deposu duran bölüm de listeye girer (deposu boşaltılsın)."""
        root = self.folder
        files, skipped = scan(root)
        out = [(0, root, files, skipped)]
        folders, unused = section_folders(root)
        keys = [key for key, _ in key_groups(self.profiles())]

        def stored(section):
            return any((self.saved(key, section) or {}).get("store") for key in keys)

        empty = []
        for section, path, name in folders:
            files, skipped = scan(path)
            if not files and not skipped and not stored(section):
                empty.append(name)
                continue
            out.append((section, path, files, ["%s › %s" % (name, t) for t in skipped]))
        for section in range(1, MAX_SECTION + 1):
            if stored(section) and not any(item[0] == section for item in out):
                out.append((section, os.path.join(root, section_folder_name(section)), [], []))
        return sorted(out, key=lambda item: item[0]), empty, unused

    @staticmethod
    def _scope_label(scope, sectioned):
        if scope > 0:
            return "%d. bölüm" % scope
        return "Ortak" if sectioned else ""

    def note_rejection(self, key, error):
        """İstekte ortak depo ile seçili bölümün deposu birlikte gider; hangisinin geri çevrildiği bilinemediği için ikisine de işlenir."""
        for scope in sorted({0, self.current_section()}):
            state = self.saved(key, scope)
            if not state or not state["store"]:
                continue
            state["rejected"] = error.message[:160]
            if error.status == 404:
                state.update(store="", active=[], uploaded={})
            self._save(key, state, scope)

    def lines(self):
        """Ayarlardaki durum satırları (seçenek kapalıysa boş)."""
        if not self.s["use_sources"]:
            return []
        plan_, empty, unused = self.scopes()
        sectioned = len(plan_) > 1
        common = plan_[0]
        out = ["Klasör: " + self.folder]
        if sectioned:
            out.append("Ortak (bütün bölümler için): " + ("kaynak yok." if not common[2] else summary(common[2]) + "."))
            for scope, path, files, _ in plan_[1:]:
                out.append("%d. bölüm (%s): %s" % (scope, os.path.basename(path), "kaynak yok." if not files else summary(files) + "."))
        else:
            out.append("Klasörde kaynak yok." if not common[2] else "Klasörde %s." % summary(common[2]))
        if empty:
            out.append("Boş bölüm klasörleri: " + ", ".join(empty))
        out += ["Yüklenmeyecek: " + t for item in plan_ for t in item[3]]
        out += ["Kullanılmayacak: " + t for t in unused]
        section = self.current_section()
        if section > 0 or sectioned:
            known = any(item[0] == section for item in plan_) if section > 0 else True
            out.append("Sorular şu kaynaklarla sorulacak: " + (
                "yalnız ortak kaynaklar (bölüm seçilmedi)" if section == 0
                else "ortak kaynaklar ve %d. bölümün kaynakları" % section if known
                else "yalnız ortak kaynaklar (%d. bölümün klasöründe kaynak yok)" % section))
        groups = key_groups(self.profiles())
        if not groups:
            out.append("Gemini anahtarı yok: kaynaklar yüklenemez.")
        for key, members in groups:
            for scope, _, files, _ in plan_:
                text = state_text(self.saved(key, scope), files)
                owner = group_label(members) if len(groups) > 1 else "Gemini deposu"
                label = self._scope_label(scope, sectioned)
                out.append("%s: %s" % (owner + (", " + label if label else ""), text))
        return out

    def warning(self):
        """Tarama / gönderme başlarken gösterilecek uyarı; sorun yoksa ya da seçenek kapalıysa ""."""
        if not self.s["use_sources"]:
            return ""
        plan_, _, _ = self.scopes()
        if not any(item[2] for item in plan_):
            return "Kaynaklara göre cevaplama açık ama Kaynaklar klasöründe dosya yok. Sorular kaynaksız cevaplanacak."
        groups = key_groups(self.profiles())
        ready = [key for key, _ in groups if any(self.store_for(key, item[0]) for item in plan_)]
        if not ready:
            return "Kaynaklar Gemini'ye yüklenmemiş. Sorular kaynaksız cevaplanacak. Ayarlardan dosyaları senkronize edin."

        def stale(key, item):
            state = self.saved(key, item[0])
            if not item[2] and state is None:
                return False
            return out_of_date(state, item[2]) or len((state or new_state())["active"]) < len(item[2])

        if any(stale(key, item) for key, _ in groups for item in plan_):
            return "Kaynaklar senkronize değil: cevaplar depodaki kaynaklara göre verilecek. Ayarlardan dosyaları senkronize edin."
        return ""

    # ---- senkron
    def sync_now(self):
        """"Dosyaları senkronize et" düğmesi. Dönüş: başladı mı."""
        with self._lock:
            if not self.s["use_sources"] or self.busy:
                return False
            self.prepare_folder()
            if self.busy_elsewhere():
                self.progress = "Tarama ya da gönderme sürerken senkron yapılmaz. Önce o işi bitirin."
                return False
            self.busy, self.report, self.progress = True, [], "Senkron başlıyor…"
            self._thread = threading.Thread(target=self._run, daemon=True, name="sk-kaynak")
            self._thread.start()
            return True

    def wait(self, timeout=None):
        t = self._thread
        if t is not None:
            t.join(timeout)

    def _run(self):
        plan_, _, unused = self.scopes()
        sectioned = len(plan_) > 1
        groups = key_groups(self.profiles())
        skipped = [t for item in plan_ for t in item[3]] + unused
        log("[kaynak] senkron basladi: %s; %d ayri anahtar%s" % (
            "; ".join("%s %s" % ("%d. bolum" % item[0] if item[0] else ("ortak" if sectioned else "klasorde"), summary(item[2])) for item in plan_),
            len(groups), "; yuklenmeyecek: " + " | ".join(skipped) if skipped else ""))
        texts = [] if groups else ["Senkron yapılamadı: Gemini API anahtarı girilmemiş."]
        for key, members in groups:
            for scope, folder, files, _ in plan_:
                owner = group_label(members) if len(groups) > 1 else ""
                scope_name = self._scope_label(scope, sectioned)
                label = ", ".join(t for t in (owner, scope_name[:1].upper() + scope_name[1:]) if t)
                label = label + ": " if label else ""
                texts.append(label + report_text(self._sync(key, label, files, folder, scope)))
        self.busy, self.progress, self.report = False, "", texts
        log("[kaynak] senkron bitti: " + " | ".join(texts))
        if self.on_change:
            self.on_change()

    def _sync(self, key, prefix, files, folder, scope=0):
        state = self.saved(key, scope) or new_state()
        r = {"uploaded": [], "removed": 0, "unchanged": 0, "ready": [], "pending": 0, "failed": {}, "problem": "", "stopped": False}
        if not files and not state["store"]:
            state = new_state()
            state["date"] = time.time()
            self._save(key, state, scope)
            return r
        try:
            self.progress = prefix + "Gemini deposuna bakılıyor…"
            store = G.source_store(state["store"], store_title(scope), key)
            if store != state["store"]:
                state["uploaded"] = {}
            state["store"] = store
            self._save(key, state, scope)
            remote = G.source_documents(store, key)
            p = plan(files, remote, state["uploaded"])
            log("[kaynak] %sdepo %s: %d belge; yuklenecek %d, silinecek %d, yerinde %d" % (
                prefix, store, len(remote), len(p["upload"]), len(p["remove"]), len(p["keep"])))
            kept = {d["title"] for d in p["keep"]}
            for doc in p["remove"]:
                self.progress = prefix + "depodan siliniyor: " + doc["title"]
                try:
                    G.delete_source_document(doc["id"], key)
                    if doc["title"] not in kept:
                        state["uploaded"].pop(doc["title"], None)
                    r["removed"] += 1
                    log("[kaynak] %sdepodan silindi: %s" % (prefix, doc["title"]))
                except G.GeminiError as e:
                    log("[kaynak] %sdepodan silinemedi: %s (%s)" % (prefix, doc["title"], e.message))
            self._save(key, state, scope)
            r["unchanged"] = len(p["keep"])
            sent, failed = [], {}
            for i, file in enumerate(p["upload"]):
                place = "%d/%d: %s (%s)" % (i + 1, len(p["upload"]), file["name"], size_text(file["bytes"]))
                self.progress = prefix + "yükleniyor " + place
                began = time.monotonic()
                try:
                    with open(os.path.join(folder, file["name"]), "rb") as f:
                        data = f.read()
                    name, done, error = G.upload_source(data, mime_type(file["name"]), file["name"], store, key)
                    state["uploaded"][file["name"]] = file["bytes"]
                    self._save(key, state, scope)
                    sent.append(file)
                    log("[kaynak] %syuklendi (%d sn) %s" % (prefix, int(time.monotonic() - began), place))
                    problem = error or None
                    if not problem and not done:
                        self.progress = prefix + "Google işliyor " + place
                        problem = G.wait_source_operation(name, key, 90.0 + file["bytes"] / 1e6 * 8.0, sleep=self.sleep)
                    if problem:
                        failed[file["name"]] = problem
                        log("[kaynak] %sGoogle isleyemedi: %s (%s)" % (prefix, file["name"], problem))
                except (G.GeminiError, OSError) as e:
                    failed[file["name"]] = str(getattr(e, "message", e))[:200]
                    log("[kaynak] %syuklenemedi: %s (%s)" % (prefix, file["name"], failed[file["name"]]))
            remote = G.source_documents(store, key)
            polls = 0
            while _pending(files, remote) and polls < SETTLE_POLLS:
                self.progress = prefix + "Google %d kaynağı işliyor…" % len(_pending(files, remote))
                self.sleep(SETTLE_PAUSE)
                polls += 1
                remote = G.source_documents(store, key)
            active = [f["name"] for f in files if any(d["title"] == f["name"] and d["state"] == "STATE_ACTIVE" for d in remote)]
            for f in files:
                if f["name"] in failed or f["name"] in active:
                    continue
                if any(d["title"] == f["name"] and d["state"] == "STATE_FAILED" for d in remote):
                    failed[f["name"]] = "Google dosyayı işleyemedi"
                elif not any(d["title"] == f["name"] for d in remote):
                    failed[f["name"]] = "depoda görünmüyor"
            state.update(active=active, pending=_pending(files, remote), failed={k: v for k, v in failed.items() if k not in active},
                         synced=files, problem="", rejected="", date=time.time())
            self._save(key, state, scope)
            r.update(uploaded=[f for f in sent if f["name"] not in state["failed"]], ready=[f for f in files if f["name"] in active],
                     pending=len(state["pending"]), failed=state["failed"])
        except G.GeminiError as e:
            state["problem"], state["date"] = e.message[:200], time.time()
            self._save(key, state, scope)
            log("[kaynak] %ssenkronize edilemedi: %s" % (prefix, state["problem"]))
            r["problem"] = state["problem"]
        return r
