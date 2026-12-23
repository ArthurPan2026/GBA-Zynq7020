"""Build a local, reviewed subset of the GBA 2.0.0 archive. No FPGA tools."""
import argparse, hashlib, json, zipfile
from pathlib import Path

def sha(data):
    return hashlib.sha256(data).hexdigest()

def excerpt(lines, needle, count):
    start=next(i for i,x in enumerate(lines) if x.startswith(needle[0]) and needle[1] in x)
    return "\n".join(lines[start:start+count])+"\n"

def pack(reports, output):
    base=Path(__file__).resolve().parent
    facts=json.loads((base/"evidence/routed.json").read_text(encoding="utf8"))
    if facts["release"]!=json.loads((base/"evidence/verification-summary.json").read_text(encoding="utf8"))["release"]:
        raise ValueError("Stale release data")
    data={"routed.json":(base/"evidence/routed.json").read_bytes()}
    for name,info in facts.items():
        if name=="release":
            continue
        raw=(reports/(name+".rpt")).read_bytes()
        if sha(raw)!=info["sha256"]:
            raise ValueError(name)
        lines=raw.decode("utf8").splitlines()
        if name=="hold_util_after":
            text="\n".join(info[k]["row"] for k in ("lut","ff","bram","dsp"))+"\n"
            if not all(x in lines for x in text.splitlines()):
                raise ValueError("Resource row mismatch")
        else:
            text=excerpt(lines,("    WNS(ns)","WPWS(ns)"),3)
            if text.splitlines()[2].strip()!=info["row"]:
                raise ValueError("Timing mismatch")
            if name=="720p60":
                text+=excerpt(lines,("Slack (MET)","0.503ns"),11)
            if name=="1080p60":
                text+=excerpt(lines,("Min Period","-0.320"),1)
        data["reports/"+name+".txt"]=text.encode()
    for name in ("verification","v2-preview"):
        original=(base/f"zh-CN/{name}.md").read_text(encoding="utf8")
        section=original.split("## v2.0.0 · Zybo Z7-20" if name=="verification" else "## 2026-12-23 实板记录",1)[1].split("\n## ",1)[0].strip()
        data["summaries/"+name+".md"]=(section+"\n").encode()
    data["README.txt"]=b"""GBA-Zynq7020 v2.0.0 / review only
Sources: baa789dabf7d3e860efebd59517af8583ec47c72
Vivado reports: hardware run 20261223T034809Z-2518d299c5
work/vivado/hardware/reports/post-route/
Profile files are profile-scenarios/<mode>/timing_summary.rpt.
The selected lines are excerpts. SHA-256 inside routed.json identifies complete original reports.
The board summaries are excerpts of project notes, not raw UART recordings.
No independent SD/QSPI cold boot trace. No formal certification.
"""
    for content in data.values():
        if any(x in content for x in (b"/home/",b"Users\\",b"@github.com")):
            raise ValueError("Local path or credential")
    data["SHA256SUMS"]="".join(f"{sha(v)}  {k}\n" for k,v in sorted(data.items())).encode()
    with zipfile.ZipFile(output,"w") as z:
        for key,value in sorted(data.items()):
            z.writestr(zipfile.ZipInfo(key),value,compress_type=zipfile.ZIP_DEFLATED)
    with zipfile.ZipFile(output) as z:
        if z.testzip() or any(z.read(k)!=v for k,v in data.items()):
            raise ValueError("Archive check failed")
    print(len(data),sha(output.read_bytes()))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("reports",type=Path)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    pack(a.reports,a.output)
