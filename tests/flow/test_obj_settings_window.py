"""Finite clock-edge model for the normal 256x3 OBJ settings memory, not reachability proof."""
import hashlib
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[2] / "src/rtl"
HASHES = {
    "gba_gpu_drawer.vhd": "4a9376843c87691bc28e7131f28f271155c0c9f92d4d281786e2b5c57f219cd9",
    "gba_drawer_obj.vhd": "2009b4dbf1ca56294c6ae5fcbb4bb26d9b9007ae0014e4d454a2c382029d3da6",
    "gba_drawer_merge.vhd": "23f7a6f0c7c3d0c2332af5a3f34cacda5cd2f45b8c2167c3200ebbc485f17d23",
    "SyncRamDual.vhd": "126a9e71eace640ba6ca0957397617399421e1e25258b2fb1bac069205bd3f32",
    "gba_top.vhd": "91ff2a51743370e12250494babba6cb8b250b558c7c9a30b676d0e59566e17b6",
    "gba_gpu.vhd": "89b70dca4a187cb155e27439f9ddcfa1f915eca7514ff5e21767563721e11dae",
    # v2 pause level handshake leaves the running OBJ clock and draw controls intact.
    "zynq_gba_top.v": "e247ed3f1a1fc1e0884a806c996db4d3db12a670a62889fe71597829cf89047d",
}


def verify_sources(root=ROOT):
    for name, digest in HASHES.items():
        path = root / ("top" if name.endswith(".v") else "gba-core/rtl") / name
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError(f"Review model against changed RTL: {name}")


def clear_window(bg, obj):
    """Edge 0 is the first DRAWING edge with busy_allmod=0. No next line in this window."""
    hd = bg or obj
    merge = mult = trigger = trigger1 = clearing = False
    x = clear = a = 0
    we = False
    reads, writes, collisions = [], [], []
    for t in range(730):
        # MEM.SyncRamDual sees pre-edge A and B. The merge stage samples B at t+1
        # with the corresponding registered enable and x (drawer:2204-5,2285,2362).
        if merge and not obj:
            reads.append((t,x))
        if we:
            writes.append((t,a))
            if a == x:
                collisions.append((t,x,bool(merge and not obj)))

        # Consume pre-edge clear controls and register memory A. During the HD tail
        # (240..479) pixel_x_obj retains 239 but the write enable stays asserted.
        we = clearing
        if clearing:
            if clear <= 239:
                a = clear
            if clear < (479 if hd else 239):
                clear += 1
            else:
                clearing = False
        elif trigger1:
            clearing, clear = True, 0
        trigger1, trigger = trigger, False
        if t == 0:
            merge, mult, trigger, x = True, False, not hd, 0
        elif merge:
            if mult or not hd:
                if x < 239:
                    trigger = hd and x == 120
                    x += 1
                else:
                    merge = False
            mult = not mult
    return reads, writes, collisions


def stop_tail(*, delay, issue, x, output=True, window=False, old_transparent=True,
              higher=False, transparent=False, sample_new_output=False):
    """Conditional last-pixel model, hblank edge -1. Delay counts additional busy cycles."""
    # gba_drawer_obj:687,700,715,764,788-811. Nonmosaic model.
    pipe = [False]*4
    for edge in range(-10, 1):
        enable_merge = pipe[-1]
        pipe = [edge == issue] + pipe[:-1]
        permitted = output and not (sample_new_output and edge == -1)
        write = enable_merge and permitted and not window and (old_transparent or higher)
        if edge == -1:
            output = False
        if write:
            # Producer register, drawer mux register, then RAM. WAITHBLANK -> DRAWING
            # at -1. Earliest busy_allmod=0 at 0. Address 0 sampled on edge +1.
            ram_edge = edge + 2
            return {"producer_edge":edge,"write_edge":ram_edge,"x":x,
                    "also_color":not transparent,
                    "same_address_active":1+delay <= ram_edge <= 240+delay and ram_edge-1-delay == x}
    return None


def analyze():
    verify_sources()
    cases = []
    for bg,obj in ((0,0),(1,0),(0,1),(1,1)):
        reads, writes, hits = clear_window(bg,obj)
        check = dict(hd_bg=bg,hd_obj=obj,reads_selected=len(reads),writes=len(writes),
                     first_last_write=[writes[0],writes[-1]],collisions=len(hits),
                     active_collisions=sum(active for _,_,active in hits),
                     first_last_collision=[hits[0],hits[-1]])
        if reads:
            last = {addr:t for t,addr in reads}
            check.update(first_last_read=[reads[0],reads[-1]],first_last_consume=[reads[0][0]+1,reads[-1][0]+1],
                         min_clear_after_read=min(t-last[addr] for t,addr in writes))
        cases.append(check)

    witnesses, count = [], 0
    for issue in range(-10,1):
        for delay in range(9):
            for x in range(240):
                count += 1
                w = stop_tail(delay=delay,issue=issue,x=x)
                if w and w["same_address_active"]:
                    witnesses.append(dict(w,issue_edge=issue,delay=delay,consume_edge=w["write_edge"]+1))
    return {"scope":"hash-pinned finite edge model only","signoff":False,"safe_to_replace_ram":False,
            "rtl_sha256":HASHES,"current_top_hd":[0,0],"clear_windows":cases,"tail_combinations":count,
            "conditional_witnesses":witnesses,"old_new_data_pairs_differ":sum(i!=j for i in range(8) for j in range(8)),
            "assumptions":["Stable mode, one isolated scanline; initial clear pipeline empty.",
                "At HBlank -1 lockspeed=1 forces busy and output_ok low; old output_ok=1.",
                "One nonmosaic, nonwindow eligible target; all other renderers idle after delay 0..8.",
                "A selected, aligned merge sample is potential consumption, not necessarily a visible pixel."],
            "unresolved":["Whether the pixel issue and OAM states can coincide with that HBlank and busy vector.",
                "Interline overlap, speed and reset transitions, actual XPM cross-port data and pixel visibility."],
            "evidence":["gba_gpu_drawer.vhd:1551,1614-1694,1998-2019,2151-2205,2276,2285,2353,2362",
                "gba_drawer_obj.vhd:268-293,687,700,715,764,786-811",
                "gba_drawer_merge.vhd:342-352,406-409,589-627","SyncRamDual.vhd:51-61,91-114",
                "zynq_gba_top.v:1611,1629-1630"]}


class ObjSettingsWindowTests(unittest.TestCase):
    def test_clear(self):
        verify_sources()
        for bg,obj in ((0,0),(1,0),(0,1),(1,1)):
            reads,writes,hits = clear_window(bg,obj)
            self.assertEqual([x for _,x in reads],[] if obj else [x for x in range(240) for _ in range(1+bg)])
            self.assertEqual([x for _,x in writes],list(range(240))+([239]*240 if bg or obj else []))
            self.assertTrue(hits and all(x==239 and not used for _,x,used in hits))
            self.assertEqual(writes[0][0],246 if bg or obj else 4)

    def test_locked_stop(self):
        w = analyze()["conditional_witnesses"]
        self.assertEqual(len(w),1)
        self.assertEqual((w[0]["issue_edge"],w[0]["delay"],w[0]["x"],w[0]["consume_edge"]),(-5,0,0,2))
        for opts in (dict(delay=1),dict(issue=-4),dict(x=1),dict(window=True),dict(output=False),
                     dict(old_transparent=False),dict(sample_new_output=True)):
            row = stop_tail(**(dict(delay=0,issue=-5,x=0)|opts))
            self.assertFalse(row and row["same_address_active"])

    def test_settings_are_not_color(self):
        w = stop_tail(delay=0,issue=-5,x=0,transparent=True)
        self.assertTrue(w["same_address_active"])
        self.assertFalse(w["also_color"])


if __name__ == "__main__":
    print(json.dumps(analyze(),indent=2))
