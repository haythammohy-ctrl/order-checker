"""رفع تصدير Dynamics (xlsx) إلى Supabase.

الاستخدام:
  python import_export.py requested  الملف_الأول.xlsx      # Requested (كله Open)
  python import_export.py picked     الملف_التاني.xlsx      # Picked (Closed)
  python import_export.py requested  الملف.xlsx --dry-run   # يعرض بس من غير رفع

المتغيرات المطلوبة (غير dry-run):
  SUPABASE_URL           مثال: https://xxxx.supabase.co
  SUPABASE_ANON_KEY      المفتاح العام للمشروع
  SUPABASE_ADMIN_PIN     PIN مدير مخوّل بالرفع
"""
import json
import os
import sys
import urllib.error
import urllib.request

import openpyxl

COLS = {
    "Work ID": "work_id", "Work status": "status", "Line number": "line_no",
    "Item number": "item", "Location": "location", "Work quantity": "qty",
    "Order number": "order_no", "Work class ID": "cls",
}


def read_rows(path):
    ws = openpyxl.load_workbook(path, read_only=True).active
    it = ws.iter_rows(values_only=True)
    header = next(it)
    idx = {COLS[h]: i for i, h in enumerate(header) if h in COLS}
    missing = set(COLS.values()) - set(idx)
    if missing:
        sys.exit(f"أعمدة ناقصة في الملف: {sorted(missing)}")
    rows = []
    for r in it:
        get = lambda k: r[idx[k]]
        # نتجاهل سطر التحميل (Dock) وأي سطر من غير صنف
        if get("cls") == "SO Loading" or get("item") in (None, ""):
            continue
        rows.append({
            "work_id": str(get("work_id")),
            "order_no": str(get("order_no") or ""),
            "line_no": int(get("line_no")),
            "item": str(get("item")),
            "location": str(get("location") or ""),
            "qty": float(get("qty")),
            "status": str(get("status")),
        })
    return rows


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    dry = "--dry-run" in sys.argv
    if len(args) != 2 or args[0] not in ("requested", "picked"):
        sys.exit(__doc__)
    mode, path = args
    rows = read_rows(path)
    by_status = {}
    for r in rows:
        by_status[r["status"]] = by_status.get(r["status"], 0) + 1
    print(f"{len(rows)} سطر | حسب الحالة: {by_status} | مجموع الكمية: {sum(r['qty'] for r in rows):g}")
    if dry:
        print("dry-run: ما اترفعش حاجة.")
        return
    url = os.environ.get("SUPABASE_URL")
    key = os.environ.get("SUPABASE_ANON_KEY")
    pin = os.environ.get("SUPABASE_ADMIN_PIN")
    if not url or not key or not pin:
        sys.exit("حط SUPABASE_URL و SUPABASE_ANON_KEY و SUPABASE_ADMIN_PIN الأول.")
    req = urllib.request.Request(
        url.rstrip("/") + "/rest/v1/rpc/app_import_export",
        data=json.dumps({"p_pin": pin, "p_mode": mode, "p_rows": rows}).encode("utf-8"),
        headers={"apikey": key, "Authorization": "Bearer " + key,
                 "Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            print("اترفع:", resp.read().decode())
    except urllib.error.HTTPError as e:
        sys.exit(f"فشل {e.code}: {e.read().decode()}")


if __name__ == "__main__":
    main()
