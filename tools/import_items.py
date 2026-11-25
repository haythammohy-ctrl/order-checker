"""Upload item catalog rows from an Excel or CSV file to Supabase.

Usage:
  python tools/import_items.py "Catalog.xlsx" --dry-run
  python tools/import_items.py "Catalog.xlsx"

Required columns: Item number, Bar code, Description.
Optional column: Image Url (must be a public, direct HTTPS image URL).
Set SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY locally, or enter the project URL,
publishable key and admin PIN when prompted. No service-role key is needed.
"""
import csv
import getpass
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

import openpyxl

CHUNK_SIZE = 300
REQUIRED_HEADERS = ("Item number", "Bar code", "Description")
IMAGE_HEADER = "Image Url"


def _text(value):
    if value is None:
        return ""
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return str(value).strip()


def _read_table(path):
    suffix = Path(path).suffix.lower()
    if suffix in (".xlsx", ".xlsm"):
        workbook = openpyxl.load_workbook(path, read_only=True, data_only=True)
        try:
            rows = iter(workbook.active.iter_rows(values_only=True))
            try:
                header = next(rows)
            except StopIteration:
                return [], []
            return [_text(value) for value in header], list(rows)
        finally:
            workbook.close()
    if suffix in (".csv", ".txt"):
        with open(path, encoding="utf-8-sig", newline="") as stream:
            sample = stream.read(4096)
            stream.seek(0)
            try:
                dialect = csv.Sniffer().sniff(sample, delimiters=",;\t")
            except csv.Error:
                dialect = csv.excel
            reader = csv.reader(stream, dialect)
            try:
                header = next(reader)
            except StopIteration:
                return [], []
            return [_text(value) for value in header], list(reader)
    raise ValueError("اختار ملف xlsx أو xlsm أو csv")


def _normalize_barcode(value):
    return value.strip().lstrip("0")


def read_items(path):
    headers, source_rows = _read_table(path)
    header_indexes = {header.strip().casefold(): i for i, header in enumerate(headers)}
    missing = [
        header for header in REQUIRED_HEADERS
        if header.casefold() not in header_indexes
    ]
    if missing:
        raise ValueError(f"أعمدة ناقصة في الملف: {', '.join(missing)}")

    indexes = {
        "item": header_indexes["item number"],
        "barcode": header_indexes["bar code"],
        "description": header_indexes["description"],
        "image_url": header_indexes.get(IMAGE_HEADER.casefold()),
    }

    def cell(row, key):
        index = indexes[key]
        if index is None or index >= len(row):
            return ""
        value = row[index]
        if key == "image_url" and isinstance(value, (int, float)) and value == 0:
            return ""
        return _text(value)

    items = {}
    seen_barcodes = {}
    barcode_conflicts = {}
    description_conflicts = {}
    pairs = []
    seen_pairs = set()
    for row_number, row in enumerate(source_rows, start=2):
        item = cell(row, "item")
        raw_barcode = cell(row, "barcode")
        description = cell(row, "description")
        image_url = cell(row, "image_url")
        if not any((item, raw_barcode, description, image_url)):
            continue
        if not item:
            raise ValueError(f"الصنف فارغ في الصف {row_number}")
        if image_url:
            parsed = urllib.parse.urlsplit(image_url)
            if parsed.scheme != "https" or not parsed.netloc:
                raise ValueError(
                    f"رابط الصورة في الصف {row_number} يجب أن يكون رابط HTTPS مباشرًا"
                )

        current = items.setdefault(
            item, {"description": "", "image_url": "", "barcodes": []}
        )
        if description and not current["description"]:
            current["description"] = description
        elif description and current["description"] != description:
            description_conflicts.setdefault(
                item, {current["description"]}
            ).add(description)
        if image_url and not current["image_url"]:
            current["image_url"] = image_url
        elif image_url and current["image_url"] != image_url:
            raise ValueError(
                f"رابط الصورة للصنف {item} مختلف بين الصفوف؛ وحّد الرابط قبل الرفع"
            )

        barcode = _normalize_barcode(raw_barcode)
        if not barcode:
            continue
        previous_item = seen_barcodes.get(barcode)
        if previous_item is not None and previous_item != item:
            barcode_conflicts.setdefault(
                barcode, {previous_item}
            ).add(item)
        else:
            seen_barcodes[barcode] = item
        pair = (item, barcode)
        if pair not in seen_pairs:
            seen_pairs.add(pair)
            current["barcodes"].append((barcode, raw_barcode))

    if description_conflicts:
        examples = ", ".join(sorted(description_conflicts)[:12])
        print(
            f"تحذير: {len(description_conflicts)} صنف له أكثر من وصف؛ "
            f"سيُستخدم أول وصف غير فارغ. أمثلة SKU: {examples}",
            file=sys.stderr,
        )
    if barcode_conflicts:
        details = "; ".join(
            f"{barcode}: {', '.join(sorted(conflicting_items))}"
            for barcode, conflicting_items in sorted(barcode_conflicts.items())
        )
        raise ValueError(
            f"باركودات مرتبطة بأكثر من SKU؛ لم يبدأ الرفع: {details}"
        )

    payload = []
    for item, data in items.items():
        barcodes = data["barcodes"] or [("", "")]
        for barcode, raw_barcode in barcodes:
            payload.append({
                "item": item,
                "barcode": barcode,
                "raw": raw_barcode,
                "description": data["description"],
                "image_url": data["image_url"],
            })
    if not payload:
        raise ValueError("لا توجد أصناف صالحة في الملف")
    return payload, len(items), len(seen_barcodes)


def _upload(url, key, pin, rows):
    request = urllib.request.Request(
        url.rstrip("/") + "/rest/v1/rpc/import_items",
        data=json.dumps({"p_pin": pin, "p_rows": rows}).encode("utf-8"),
        headers={
            "apikey": key,
            "Authorization": "Bearer " + key,
            "Content-Type": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.loads(response.read().decode("utf-8"))


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    args = [arg for arg in sys.argv[1:] if not arg.startswith("--")]
    dry_run = "--dry-run" in sys.argv
    if len(args) != 1:
        sys.exit(__doc__)

    try:
        rows, item_count, barcode_count = read_items(args[0])
    except (OSError, ValueError, openpyxl.utils.exceptions.InvalidFileException) as exc:
        sys.exit(str(exc))

    print(f"{item_count} صنف | {barcode_count} باركود | {len(rows)} صف رفع")
    if dry_run:
        print("dry-run: لم يتم رفع أي بيانات.")
        return

    url = os.environ.get("SUPABASE_URL") or input("Supabase Project URL: ").strip()
    key = (
        os.environ.get("SUPABASE_PUBLISHABLE_KEY")
        or os.environ.get("SUPABASE_ANON_KEY")
        or getpass.getpass("Supabase publishable/anon key (hidden input): ").strip()
    )
    pin = os.environ.get("SUPABASE_ADMIN_PIN") or getpass.getpass(
        "Admin PIN (hidden input): "
    ).strip()
    if not url or not key or not pin:
        sys.exit("رابط المشروع والمفتاح العام وPIN المدير مطلوبان للرفع.")

    uploaded = 0
    for start in range(0, len(rows), CHUNK_SIZE):
        batch = rows[start:start + CHUNK_SIZE]
        try:
            uploaded += int(_upload(url, key, pin, batch))
        except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError, ValueError) as exc:
            if isinstance(exc, urllib.error.HTTPError):
                detail = exc.read().decode("utf-8", errors="replace")
                message = f"HTTP {exc.code}: {detail}"
            else:
                message = str(exc)
            sys.exit(
                f"فشل الرفع بعد {uploaded} صف. "
                f"يمكن إعادة تشغيل السكريبت بأمان؛ الرفع تكراري. السبب: {message}"
            )
    print(f"تم رفع {uploaded} صف.")


if __name__ == "__main__":
    main()
