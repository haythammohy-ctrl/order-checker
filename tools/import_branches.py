"""رفع أسماء الفروع من ملف CSV (تصدير من شيت Google) إلى Supabase. بديل لـ Apps Script أو للتجربة.

الاستخدام:
  python import_branches.py "Store Transfers.csv" --st-col ST --store-col Store --dry-run
  python import_branches.py "Store Transfers.csv" --st-col ST --store-col Store

المتغيرات: SUPABASE_URL, SUPABASE_ANON_KEY (المفتاح العام), BRANCHES_SECRET
  (السر: select value from public.app_settings where key = 'branches_secret';)
"""
import csv
import json
import os
import sys
import urllib.error
import urllib.request


def arg(name, default=None):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    path = next((a for a in sys.argv[1:] if not a.startswith("--") and a not in
                 (arg("--st-col"), arg("--store-col"))), None)
    st_col, store_col = arg("--st-col", "ST"), arg("--store-col", "Store")
    dry = "--dry-run" in sys.argv
    if not path:
        sys.exit(__doc__)

    by_order = {}
    with open(path, encoding="utf-8-sig", newline="") as f:
        rd = csv.DictReader(f)
        heads = {h.strip().lower(): h for h in (rd.fieldnames or [])}
        if st_col.lower() not in heads or store_col.lower() not in heads:
            sys.exit(f"مش لاقي العمودين. العناوين الموجودة: {list(heads.values())}")
        sc, tc = heads[st_col.lower()], heads[store_col.lower()]
        for r in rd:
            o, s = (r[sc] or "").strip().upper(), (r[tc] or "").strip()
            if o and s:
                by_order[o] = s  # آخر قيمة تكسب
    rows = [{"order_no": o, "store_name": s} for o, s in by_order.items()]
    print(f"{len(rows)} أوردر | مثال: {rows[:3]}")
    if dry:
        print("dry-run: ما اترفعش حاجة.")
        return

    url, key, secret = (os.environ.get(k) for k in ("SUPABASE_URL", "SUPABASE_ANON_KEY", "BRANCHES_SECRET"))
    if not (url and key and secret):
        sys.exit("حط SUPABASE_URL و SUPABASE_ANON_KEY و BRANCHES_SECRET الأول.")
    total = 0
    for i in range(0, len(rows), 500):
        req = urllib.request.Request(
            url.rstrip("/") + "/rest/v1/rpc/import_branches",
            data=json.dumps({"p_secret": secret, "p_rows": rows[i:i + 500]}).encode("utf-8"),
            headers={"apikey": key, "Content-Type": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                total += int(resp.read().decode() or 0)
        except urllib.error.HTTPError as e:
            sys.exit(f"فشل {e.code}: {e.read().decode()}")
    print("اترفع:", total)


if __name__ == "__main__":
    main()
