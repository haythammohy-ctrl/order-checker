import unittest
import base64
from datetime import datetime, timedelta, timezone

from tools.archive_to_sqlserver import archive_block_reason, photo_bytes


class ArchivePolicyTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2026, 11, 22, tzinfo=timezone.utc).replace(tzinfo=None)
        self.approved_work = {"qc_approved_at": self.now.isoformat()}
        self.complete_line = {
            "requested_qty": 10,
            "picked_qty": None,
            "packed_qty": 8,
            "damage_qty": 2,
            "nf_qty": 0,
        }

    def test_incomplete_order_is_never_archived(self):
        line = {**self.complete_line, "packed_qty": 7}
        self.assertIn(
            "سطر غير مكتمل",
            archive_block_reason(self.approved_work, [line], self.now),
        )

    def test_active_lock_blocks_archiving(self):
        work = {
            **self.approved_work,
            "locked_by": 4,
            "lock_seen_at": (self.now - timedelta(minutes=2)).isoformat() + "+00:00",
        }
        self.assertIsNotNone(archive_block_reason(work, [self.complete_line], self.now))

    def test_stale_lock_does_not_block_completed_order(self):
        work = {
            **self.approved_work,
            "locked_by": 4,
            "lock_seen_at": (self.now - timedelta(minutes=11)).isoformat() + "+00:00",
        }
        self.assertIsNone(archive_block_reason(work, [self.complete_line], self.now))

    def test_empty_order_is_not_archived(self):
        self.assertIn(
            "لا توجد سطور",
            archive_block_reason(self.approved_work, [], self.now),
        )

    def test_unapproved_order_is_never_archived(self):
        self.assertIn(
            "غير معتمد",
            archive_block_reason({}, [self.complete_line], self.now),
        )

    def test_approved_complete_order_can_be_archived(self):
        self.assertIsNone(
            archive_block_reason(
                self.approved_work,
                [self.complete_line],
                self.now,
            )
        )

    def test_damage_photo_base64_is_decoded_for_sql_server_archive(self):
        image = b"compressed-jpeg"
        self.assertEqual(photo_bytes(base64.b64encode(image).decode()), image)

    def test_invalid_damage_photo_base64_blocks_archive(self):
        with self.assertRaises(RuntimeError):
            photo_bytes("not base64!")


if __name__ == "__main__":
    unittest.main()
