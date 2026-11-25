"""أرشفة الأوردرات القديمة من Supabase إلى SQL Server ثم مسحها من Supabase.

الاستخدام:
  python archive_to_sqlserver.py                 # أرشفة الأقدم من 7 أيام
  python archive_to_sqlserver.py --days 5
  python archive_to_sqlserver.py --dry-run       # يقرأ من Supabase ويعرض بس، من غير كتابة أو مسح
  python archive_to_sqlserver.py --keep-supabase # يكتب في SQL Server ومايمسحش من Supabase

متغيرات البيئة:
  SUPABASE_URL, SUPABASE_SERVICE_KEY   (service_role، على جهازك بس)
  SQL_CONN   اختياري. الافتراضي: SQL Express المحلي، قاعدة QC، Windows auth.

ترتيب الأمان لكل أوردر: نقرأ من Supabase، نكتب في SQL Server جوه Transaction،
نتأكد إن العدد في SQL Server = المقروء، وبعدها بس نمسح من Supabase.
لو أي خطوة فشلت: الأوردر ده ما بيتمسحش من Supabase ونكمل على اللي بعده.
السجل بيتكتب في archive.log جنب السكريبت.
"""
import base64
import json
import logging
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path

PAGE = 1000
DEFAULT_CONN = (
    r"DRIVER={ODBC Driver 18 for SQL Server};SERVER=PF4T7AE2\SQLEXPRESS;"
    r"DATABASE=QC;Trusted_Connection=yes;TrustServerCertificate=yes"
)
log = logging.getLogger("archive")


# ---------- Supabase REST ----------
class Supa:
    def __init__(self, url, key):
        self.base = url.rstrip("/") + "/rest/v1/"
        self.h = {"apikey": key, "Authorization": "Bearer " + key}

    def _req(self, method, path, headers=None, data=None):
        req = urllib.request.Request(self.base + path, method=method, data=data,
                                     headers={**self.h, **(headers or {})})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return r.read(), r.headers
        except urllib.error.HTTPError as e:
            raise RuntimeError(f"{method} {path.split('?')[0]} -> {e.code}: {e.read().decode()[:300]}")

    def get_all(self, path, page_size=PAGE):
        """بيجيب كل الصفوف بصفحات من 1000 (الجدول لازم يكون له order في path)."""
        out, start = [], 0
        while True:
            body, _ = self._req("GET", path, {
                "Range-Unit": "items", "Range": f"{start}-{start + page_size - 1}"})
            rows = json.loads(body)
            out.extend(rows)
            if len(rows) < page_size:
                return out
            start += page_size

    def count(self, path):
        _, hdr = self._req("HEAD", path, {"Prefer": "count=exact", "Range-Unit": "items", "Range": "0-0"})
        return int(hdr.get("Content-Range", "*/0").split("/")[-1])

# ---------- تحويلات ----------
def ts(v):
    """نص ISO من Supabase -> datetime UTC من غير tzinfo (datetime2 في SQL Server)."""
    if v is None:
        return None
    d = datetime.fromisoformat(v.replace("Z", "+00:00"))
    if d.tzinfo:
        d = d.astimezone(timezone.utc).replace(tzinfo=None)
    return d


def dec(v):
    return None if v is None else Decimal(str(v))


def photo_bytes(value):
    if value is None:
        return None
    try:
        return base64.b64decode(value, validate=True)
    except (ValueError, TypeError) as exc:
        raise RuntimeError("صورة تلف بصيغة base64 غير صالحة") from exc


def q(v):
    return urllib.parse.quote(str(v), safe="")


def archive_block_reason(work, lines, now=None):
    if not lines:
        return "لا توجد سطور للطلب"
    if work.get("qc_approved_at") is None:
        return "الطلب غير معتمد من المدير"
    unreviewed = sum(
        1 for line in lines
        if (line["packed_qty"] or 0) + line["damage_qty"] + line["nf_qty"]
        < (line["picked_qty"] if line["picked_qty"] is not None else line["requested_qty"])
    )
    if unreviewed:
        return f"يوجد {unreviewed} سطر غير مكتمل"

    if work.get("locked_by") is not None:
        seen = ts(work.get("lock_seen_at"))
        current = now or datetime.now(timezone.utc).replace(tzinfo=None)
        if seen is None or seen > current - timedelta(minutes=10):
            return "الطلب عليه قفل مراجعة نشط"
    return None


def archive_line_snapshot(lines):
    fields = (
        "line_no", "item", "location", "requested_qty", "pick_status",
        "picked_qty", "packed_qty", "packed_by", "damage_qty", "nf_qty",
    )
    return [{field: line[field] for field in fields} for line in lines]


# ---------- الأرشفة ----------
def archive_one(supa, cur, w, dry, keep):
    wid = w["work_id"]
    q_wid = q(wid)
    lines = supa.get_all(f"lines?work_id=eq.{q_wid}&select=*&order=line_no")
    pallets = supa.get_all(f"pallets?work_id=eq.{q_wid}&select=*&order=seq")
    counts = supa.get_all(f"line_counts?work_id=eq.{q_wid}&select=*&order=id")
    excs = supa.get_all(f"line_exceptions?work_id=eq.{q_wid}&select=*&order=id")
    incidents = supa.get_all(f"scan_incidents?work_id=eq.{q_wid}&select=*&order=id")
    damage_photos = supa.get_all(
        f"damage_photos?work_id=eq.{q_wid}&select=*&order=id", page_size=20)
    events = supa.get_all(f"order_events?work_id=eq.{q_wid}&select=*&order=id")
    store = supa.get_all(f"branches?order_no=eq.{q(str(w['order_no']).strip().upper())}&select=store_name")
    store_name = store[0]["store_name"] if store else None
    unreviewed = sum(
        1 for line in lines
        if (line["packed_qty"] or 0) + line["damage_qty"] + line["nf_qty"]
        < (line["picked_qty"] if line["picked_qty"] is not None else line["requested_qty"])
    )
    log.info("%s (%s): %d سطر، %d بالتة، %d عدّ، %d استثناء، %d حادثة، %d صورة تلف، %d حدث، %d سطر ما اتراجعش",
             w["order_no"], wid, len(lines), len(pallets), len(counts), len(excs),
             len(incidents), len(damage_photos), len(events), unreviewed)
    reason = archive_block_reason(w, lines)
    if reason is not None:
        log.warning("%s: تخطّينا الأرشفة - %s", wid, reason)
        return "skipped"
    if dry:
        return "dry-run"

    for t_ in ("archive_order_events", "archive_damage_photos", "archive_scan_incidents", "archive_line_exceptions", "archive_line_counts",
               "archive_pallets", "archive_lines", "archive_works"):
        cur.execute(f"DELETE FROM dbo.{t_} WHERE work_id=?", wid)
    cur.execute(
        "INSERT INTO dbo.archive_works(work_id, order_no, store_name, created_at, qc_approved_by, qc_approved_at) "
        "VALUES (?,?,?,?,?,?)",
        wid, w["order_no"], store_name, ts(w["created_at"]),
        w.get("qc_approved_by"), ts(w.get("qc_approved_at")))
    if lines:
        cur.executemany(
            "INSERT INTO dbo.archive_lines(work_id,line_no,item,location,requested_qty,pick_status,"
            "picked_qty,packed_qty,packed_by,packed_at,damage_qty,nf_qty) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
            [(wid, l["line_no"], l["item"], l["location"], dec(l["requested_qty"]), l["pick_status"],
              dec(l["picked_qty"]), dec(l["packed_qty"]), l["packed_by"], ts(l["packed_at"]),
              dec(l["damage_qty"]), dec(l["nf_qty"])) for l in lines])
    if pallets:
        cur.executemany(
            "INSERT INTO dbo.archive_pallets(pallet_no,work_id,seq,status,created_by,created_at,closed_by,closed_at)"
            " VALUES (?,?,?,?,?,?,?,?)",
            [(p["pallet_no"], wid, p["seq"], p["status"], p["created_by"], ts(p["created_at"]),
              p["closed_by"], ts(p["closed_at"])) for p in pallets])
    if counts:
        cur.executemany(
            "INSERT INTO dbo.archive_line_counts(id,work_id,line_no,pallet_no,qty,checker_id,client_ts,created_at,is_reversal)"
            " VALUES (?,?,?,?,?,?,?,?,?)",
            [(x["id"], wid, x["line_no"], x["pallet_no"], dec(x["qty"]), x["checker_id"],
              ts(x["client_ts"]), ts(x["created_at"]), bool(x.get("is_reversal", False))) for x in counts])
    if excs:
        cur.executemany(
            "INSERT INTO dbo.archive_line_exceptions(id,work_id,line_no,reason,delta,checker_id,pallet_no,client_ts,created_at,is_reversal)"
            " VALUES (?,?,?,?,?,?,?,?,?,?)",
            [(x["id"], wid, x["line_no"], x["reason"], dec(x["delta"]), x["checker_id"], x["pallet_no"],
              ts(x["client_ts"]), ts(x["created_at"]), bool(x.get("is_reversal", False))) for x in excs])
    if incidents:
        cur.executemany(
            "INSERT INTO dbo.archive_scan_incidents(id,work_id,pallet_no,checker_id,incident,item,barcode,qty,created_at)"
            " VALUES (?,?,?,?,?,?,?,?,?)",
            [(x["id"], wid, x["pallet_no"], x["checker_id"], x["incident"], x.get("item"),
              x["barcode"], dec(x["qty"]), ts(x["created_at"])) for x in incidents])
    if damage_photos:
        cur.executemany(
            "INSERT INTO dbo.archive_damage_photos"
            "(id,work_id,line_no,pallet_no,checker_id,reason,photo_data,content_type,created_at)"
            " VALUES (?,?,?,?,?,?,?,?,?)",
            [(x["id"], wid, x["line_no"], x["pallet_no"], x["checker_id"],
              x["reason"], photo_bytes(x["photo_base64"]), x["content_type"],
              ts(x["created_at"])) for x in damage_photos])
    if events:
        cur.executemany(
            "INSERT INTO dbo.archive_order_events(id,work_id,pallet_no,checker_id,event,detail,created_at)"
            " VALUES (?,?,?,?,?,?,?)",
            [(x["id"], wid, x["pallet_no"], x["checker_id"], x["event"],
              json.dumps(x["detail"], ensure_ascii=False) if x["detail"] is not None else None,
              ts(x["created_at"])) for x in events])

    # تأكد إن اللي اتكتب = اللي اتقرا قبل ما نمسح أي حاجة
    def n(table):
        return cur.execute(f"SELECT COUNT(*) FROM dbo.{table} WHERE work_id=?", wid).fetchone()[0]
    got = (n("archive_lines"), n("archive_pallets"), n("archive_line_counts"),
           n("archive_line_exceptions"), n("archive_scan_incidents"),
           n("archive_damage_photos"), n("archive_order_events"))
    want = (len(lines), len(pallets), len(counts), len(excs), len(incidents),
            len(damage_photos), len(events))
    if got != want:
        raise RuntimeError(f"عدد غير مطابق: كتبنا {got} والمطلوب {want}")
    cur.connection.commit()

    if keep:
        return "archived"

    # تأكيد أن بيانات السيرفر لم تتغير أثناء النسخ قبل حذف أي شيء.
    current_lines = supa.get_all(
        f"lines?work_id=eq.{q_wid}&select=*&order=line_no")
    current_counts = supa.count(f"line_counts?work_id=eq.{q_wid}&select=id")
    current_excs = supa.count(f"line_exceptions?work_id=eq.{q_wid}&select=id")
    current_incidents = supa.count(f"scan_incidents?work_id=eq.{q_wid}&select=id")
    current_damage_photos = supa.count(
        f"damage_photos?work_id=eq.{q_wid}&select=id")
    current_events = supa.count(f"order_events?work_id=eq.{q_wid}&select=id")
    current_work = supa.get_all(
        f"works?work_id=eq.{q_wid}&select=locked_by,lock_seen_at,qc_approved_at")
    changed = (
        current_lines != lines
        or current_counts != len(counts)
        or current_excs != len(excs)
        or current_incidents != len(incidents)
        or current_damage_photos != len(damage_photos)
        or current_events != len(events)
        or not current_work
        or archive_block_reason(current_work[0], current_lines) is not None
    )
    if changed:
        log.warning("%s: حصل نشاط أثناء الأرشفة، الأوردر فضل في Supabase للدورة الجاية", wid)
        return "skipped"
    body = json.dumps({
        "p_work_id": wid,
        "p_line_snapshot": archive_line_snapshot(lines),
        "p_count_rows": len(counts),
        "p_exception_rows": len(excs),
        "p_incident_rows": len(incidents),
        "p_event_rows": len(events),
        "p_pallet_rows": len(pallets),
        "p_damage_photo_rows": len(damage_photos),
    }).encode("utf-8")
    response, _ = supa._req("POST", "rpc/archive_delete_work", {
        "Content-Type": "application/json",
    }, body)
    if json.loads(response) is not True:
        log.warning("%s: تعذّر الحذف الذري، الطلب فضل في Supabase", wid)
        return "skipped"
    return "archived"


def main():
    args = sys.argv[1:]
    dry, keep = "--dry-run" in args, "--keep-supabase" in args
    days = int(args[args.index("--days") + 1]) if "--days" in args else 7

    logging.basicConfig(
        level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s",
        handlers=[logging.StreamHandler(sys.stdout),
                  logging.FileHandler(Path(__file__).with_name("archive.log"), encoding="utf-8")])
    for s in (sys.stdout, sys.stderr):
        try:
            s.reconfigure(encoding="utf-8")
        except Exception:
            pass

    url, key = os.environ.get("SUPABASE_URL"), os.environ.get("SUPABASE_SERVICE_KEY")
    if not url or not key:
        log.error("حط SUPABASE_URL و SUPABASE_SERVICE_KEY الأول.")
        return 2
    supa = Supa(url, key)

    cutoff = (datetime.now(timezone.utc) - timedelta(days=days)).strftime("%Y-%m-%dT%H:%M:%SZ")
    works = supa.get_all(f"works?created_at=lt.{q(cutoff)}&select=*&order=created_at")
    log.info("أوردرات أقدم من %d يوم: %d%s", days, len(works), " (dry-run)" if dry else "")

    conn = cur = None
    if not dry and works:
        import pyodbc  # pip install pyodbc
        conn = pyodbc.connect(os.environ.get("SQL_CONN", DEFAULT_CONN), autocommit=False)
        cur = conn.cursor()
        cur.fast_executemany = True
        # أسماء الـ Checkers (من غير PIN) عشان التحليل
        for c in supa.get_all("checkers?select=id,name&order=id"):
            cur.execute("DELETE FROM dbo.archive_checkers WHERE id=?", c["id"])
            cur.execute("INSERT INTO dbo.archive_checkers(id,name) VALUES (?,?)", c["id"], c["name"])
        conn.commit()

    ok = failed = skipped = 0
    for w in works:
        try:
            result = archive_one(supa, cur, w, dry, keep)
            if result == "skipped":
                skipped += 1
            else:
                ok += 1
        except Exception as e:
            failed += 1
            log.error("فشل أرشفة %s: %s (ما اتمسحش من Supabase)", w["work_id"], e)
            if conn:
                conn.rollback()
    log.info("خلص: نجح %d، فشل %d، متخطى %d", ok, failed, skipped)
    if not dry and not keep:
        # بنسجّل آخر أرشفة عشان تظهر في شاشة البيانات بالتطبيق
        try:
            body = json.dumps({"key": "last_archive", "value": json.dumps({
                "at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                "ok": ok, "failed": failed, "skipped": skipped})}).encode("utf-8")
            supa._req("POST", "app_settings", {
                "Content-Type": "application/json",
                "Prefer": "resolution=merge-duplicates,return=minimal"}, body)
        except Exception as e:
            log.warning("تعذّر تسجيل حالة الأرشفة: %s", e)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
