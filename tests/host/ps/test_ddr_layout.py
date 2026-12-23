"""Guard byte/word conversion at the actual PS–PL boundary."""
import re
import unittest
from scripts.flow import generate_hw_contract as spec


class LayoutTest(unittest.TestCase):
    def test_payload_and_stride(self):
        core = spec.ROOT / "src/rtl/gba-core/rtl"
        state = re.sub(r"--[^\n]*", "", (core / "gba_savestates.vhd").read_text())
        mgr = re.sub(r"--[^\n]*", "", (core / "gba_statemanager.vhd").read_text())
        ps = (spec.ROOT / "src/ps/app/src/App/Inc/ps_state_image.h").read_text()
        config = (spec.ROOT / "src/ps/app/src/Common/Inc/ps_project_config.h").read_text()

        def integer(source, key):
            literal = re.search(rf"\bconstant\s+{key}\s*:\s*integer\s*:=\s*([^;]+);",
                                source, re.I)[1].strip()
            return int(literal[3:-1], 16) if literal.startswith("16#") else int(literal)

        types = re.search(r"constant\s+savetypes\s*:\s*t_savetypes\s*:=\s*\((.*?)\);",
                          state, re.S | re.I)[1]
        blocks = re.findall(r'\(x"[0-9a-f]+",\s*(\d+)\)', types, re.I)
        self.assertEqual(len(blocks), integer(state, "SAVETYPESCOUNT"))
        words = sum(integer(state, name) for name in
                    ("HEADERCOUNT", "INTERNALSCOUNT", "REGISTERCOUNT")) + sum(map(int, blocks))
        self.assertEqual(words, integer(state, "STATESIZE"))
        self.assertEqual(words, int(re.search(r"#define\s+PS_STATE_WORDS\s+(0x\w+?)U\b", ps)[1], 16))
        stride = integer(mgr, "SAVESTATESIZE") * 4
        self.assertEqual(stride, int(spec.load_spec()[0]["ddr_bytes"]["SLOT_SIZE"], 0))
        self.assertLessEqual((words+24)*4, stride)
        self.assertEqual(integer(mgr, "REWIND_COUNT"), 64)
        self.assertRegex(state, r"bus_out_Adr_int\s*:\s*std_logic_vector\(25 downto 0\)")
        self.assertRegex(config, r"PS_APP_GBA_SAVESTATE_REGION_BASE_ADDR\s+PS_PL_DDR_STATE\b")
        self.assertRegex(config, r"PS_APP_GBA_SAVESTATE_SLOT_BYTES\s+PS_PL_DDR_SLOT_SIZE\b")

    def test_slot_addresses(self):
        contract, build_id = spec.load_spec()
        generated_c, generated_sv = spec.render(contract, build_id)
        self.assertEqual(spec.OUT_C.read_text(), generated_c)
        self.assertEqual(spec.OUT_SV.read_text(), generated_sv)
        top = (spec.ROOT / "src/rtl/top/zynq_gba_top.v").read_text()
        top = re.sub(r"//[^\n]*|/\*.*?\*/|\s+", "", top, flags=re.S)
        m = {k: int(v, 0) for k, v in contract["ddr_bytes"].items()}
        intervals = []
        for name, param, slots in [("STATE", "SaveState", 8), ("REWIND", "Rewind", 64)]:
            self.assertIn(f"{name}_OFFSET_BYTES=\x60PS_PL_DDR_{name}-\x60PS_PL_DDR_BASE;", top)
            self.assertIn(f".Softmap_{param}_ADDR({name}_OFFSET_BYTES/4)", top)
            for slot in range(slots):
                word = (m[name] - m["BASE"]) // 4 + slot * 0x20000
                start = m["BASE"] + (word & ((1 << 26)-1))*4
                self.assertEqual(start, m[name] + slot*m["SLOT_SIZE"])
                self.assertGreaterEqual(start, m["ROM"]+(32 << 20))
                self.assertLessEqual(start+m["SLOT_SIZE"], m["VIDEO"])
                intervals.append((start, start+m["SLOT_SIZE"]))
        self.assertTrue(all(a[1] <= b[0] for a, b in zip(intervals, intervals[1:])))

    def test_bad_layouts(self):
        values = spec.load_spec()[0]["ddr_bytes"]
        for k, v in [("STATE", "0x10100000"), ("STATE", "0x14000004"),
                     ("REWIND", "0x14080000"), ("REWIND", "0x17000000"),
                     ("REWIND", "0x20000000"), ("SLOT_SIZE", "0x20000")]:
            with self.subTest(field=k, value=v), self.assertRaises(ValueError):
                spec.validate_ddr({**values, k: v})


if __name__ == "__main__":
    unittest.main()
