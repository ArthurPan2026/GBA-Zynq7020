import unittest
from tests.compat.history import lookup, open_db, record
from tests.compat.replay import identify


class HistoryTest(unittest.TestCase):
    def setUp(self):
        self.db = open_db(":memory:")
        self.addCleanup(self.db.close)
        self.item = dict(schema=1, rom_sha256="a"*64, profile="board",
                         runner_sha256="b"*64, events=[dict(event="result")])

    def test_identity_and_source(self):
        for version in ("1.1.3", "1.1.4", "1.1.4"):
            record(self.db, version, self.item)
        self.item["profile"] = "board-observation"
        with self.assertRaises(KeyError):
            record(self.db, "1.1.4", self.item)
        self.item.update(observation="selected menu", board="unit1", bitstream_sha256="c"*64,
                         elf_sha256="d"*64, evidence_sha256="e"*64)
        record(self.db, "1.1.4", self.item)
        rows = lookup(self.db, "a"*64)
        self.assertEqual([r["source"] for r in rows],
                         ["simulation/board", "simulation/board", "board-observation"])
        self.assertEqual(lookup(self.db, "b"*64), [])
        with self.assertRaises(ValueError):
            lookup(self.db, "A7KJ")

    def test_no_guess_for_eeprom(self):
        self.assertEqual(identify(b"EEPROM_V"), "auto")
        self.assertEqual(identify(b"FLASH1M_V"), "flash1m")
        self.assertEqual(identify(b"FLASH_V"), "flash512")
        self.assertEqual(identify(b"SRAM_F_V"), "sram")


if __name__ == "__main__":
    unittest.main()
