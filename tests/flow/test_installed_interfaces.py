"""Check the saved design against the exact consumer and distribution locks."""
import hashlib
import json
from pathlib import Path
import tomllib
import unittest

ROOT = Path(__file__).resolve().parents[2]


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def load(file):
    return json.loads((ROOT / file).read_text(encoding="utf-8"))


class InstalledInterfaces(unittest.TestCase):
    def test_installed_trees_and_interfaces(self):
        bd, = ROOT.glob("vivado/*.srcs/sources_1/bd/*/*.bd")
        d = load(bd)["design"]
        packages = load("fpga-flow.lock")["packages"]
        deps = tomllib.loads((ROOT / "fpga-ip.toml").read_text())["dependencies"]
        self.assertEqual(set(packages), {"EmbeddedVideoIP", "EmbeddedAudioIP"})
        self.assertEqual(set(packages), set(deps))
        for prefix, name, instance, version in [
            ("embedded-video-ip", "EmbeddedVideoIP", "hdmi_video_pipeline", "3.0.0"),
            ("embedded-audio-ip", "EmbeddedAudioIP", "audio", "1.2.0"),
            ("led-controller", None, "led_ctrl", "1.0.0"),
        ]:
            lock = load(f"ip-repo/{prefix}-DEPENDENCY-LOCK.json")
            cell = d["components"][instance]
            self.assertEqual(version, lock["version"])
            self.assertEqual(cell["vlnv"], lock["vlnv"])
            for root, expected in lock["installed_trees"].items():
                base = ROOT / root
                hashes = {p.relative_to(base).as_posix(): digest(p)
                          for p in base.rglob("*") if p.is_file()}
                raw = json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode()
                self.assertEqual(hashlib.sha256(raw).hexdigest(), expected, root)
            if name:
                package = packages[name]
                self.assertEqual(deps[name]["version"], version)
                self.assertEqual(package["spec"]["expected_vlnv"], lock["vlnv"])
                self.assertEqual(int(cell["ip_revision"]), lock["core_revision"])
                for kind in ("ip", "ps"):
                    self.assertEqual(lock[kind + "_archive"]["sha256"], package["spec"][kind + "_hash"])
                for key, value in deps[name]["parameters"].items():
                    self.assertEqual(package["settings"][key], value)
                    self.assertEqual(int(cell["parameters"][key]["value"]), value)
            else:
                self.assertEqual(digest(ROOT / "src/ps/app/src/Led/Lib/led_controller.h"), lock["header_sha256"])
        self.assertEqual(d["interface_ports"]["tmds_tx"]["vlnv"], "ArthurPanFPGA:interface:tmds_rtl:1.0")
        self.assertEqual(d["ports"]["leds"]["left"], "9")
        addr = d["addressing"]["/ps_core"]["address_spaces"]["Data"]["segments"]["SEG_led_ctrl"]
        self.assertEqual(addr["offset"], load("config/ps-pl-contract.json")["led_controller"]["base"])
        self.assertEqual(addr["range"], "4K")
        pairs = [set(n["interface_ports"]) for n in d["interface_nets"].values()]
        self.assertIn({"pcm_split/hdmi_axis", "hdmi_video_pipeline/s_axis_audio_pcm"}, pairs)
        self.assertIn({"pcm_split/hp_axis", "audio/s_axis_pcm_tx"}, pairs)
        self.assertIn({"gba_pl_top_0/audio_pcm", "pcm_split/s_axis"}, pairs)
        ticks = set(d["nets"]["pcm_split_sample_ce"]["ports"])
        self.assertEqual(ticks, {"pcm_split/sample_ce", "gba_pl_top_0/audio_sample_ce",
                                 "hdmi_video_pipeline/audio_ref_ce"})
