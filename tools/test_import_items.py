import csv
import tempfile
import unittest
from pathlib import Path

import openpyxl

from tools.import_items import read_items


class ImportItemsTests(unittest.TestCase):
    def test_reads_csv_and_keeps_all_barcodes_and_image_url(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            path = Path(temp_dir) / "catalog.csv"
            with path.open("w", encoding="utf-8-sig", newline="") as stream:
                writer = csv.writer(stream)
                writer.writerow(["Item number", "Bar code", "Description", "Image Url"])
                writer.writerow(["SKU-1", "000123", "Widget", "https://img.example/1.jpg"])
                writer.writerow(["SKU-1", "456", "Widget", "https://img.example/1.jpg"])
            rows, item_count, barcode_count = read_items(path)

        self.assertEqual((item_count, barcode_count), (1, 2))
        self.assertEqual([row["barcode"] for row in rows], ["123", "456"])
        self.assertEqual({row["image_url"] for row in rows}, {"https://img.example/1.jpg"})

    def test_reads_xlsx_with_case_insensitive_headers(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            path = Path(temp_dir) / "catalog.xlsx"
            workbook = openpyxl.Workbook()
            sheet = workbook.active
            sheet.append([" item number ", "BAR CODE", "Description", "Image URL"])
            sheet.append(["SKU-2", "789", "Gadget", "https://img.example/2.png"])
            workbook.save(path)
            workbook.close()
            rows, item_count, barcode_count = read_items(path)

        self.assertEqual((item_count, barcode_count), (1, 1))
        self.assertEqual(rows[0]["item"], "SKU-2")
        self.assertEqual(rows[0]["image_url"], "https://img.example/2.png")

    def test_numeric_zero_in_image_url_cell_means_no_image(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            path = Path(temp_dir) / "catalog.xlsx"
            workbook = openpyxl.Workbook()
            sheet = workbook.active
            sheet.append(["Item number", "Bar code", "Description", "Image Url"])
            sheet.append(["SKU-3", "100", "Sample", 0])
            workbook.save(path)
            workbook.close()
            rows, _, _ = read_items(path)

        self.assertEqual(rows[0]["image_url"], "")

    def test_rejects_non_https_image_urls_before_upload(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            path = Path(temp_dir) / "catalog.csv"
            with path.open("w", encoding="utf-8", newline="") as stream:
                writer = csv.writer(stream)
                writer.writerow(["Item number", "Bar code", "Description", "Image Url"])
                writer.writerow(["SKU-1", "123", "Widget", "http://img.example/1.jpg"])
            with self.assertRaisesRegex(ValueError, "HTTPS"):
                read_items(path)

    def test_rejects_barcode_shared_by_different_items(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            path = Path(temp_dir) / "catalog.csv"
            with path.open("w", encoding="utf-8", newline="") as stream:
                writer = csv.writer(stream)
                writer.writerow(["Item number", "Bar code", "Description"])
                writer.writerow(["SKU-1", "000123", "Widget"])
                writer.writerow(["SKU-2", "123", "Gadget"])
            with self.assertRaisesRegex(ValueError, "SKU-1.*SKU-2"):
                read_items(path)


if __name__ == "__main__":
    unittest.main()
