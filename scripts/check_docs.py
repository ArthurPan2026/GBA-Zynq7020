"""Validate bilingual project documentation without network access."""
import json
import os
from pathlib import Path
import re
import subprocess
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / 'docs'


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def read(path):
    return path.read_text(encoding='utf-8')


def links(path, other):
    targets = set()
    for href in re.findall(r'\]\(([^)]+)\)', read(path)):
        if href.startswith(('https:', 'http:')):
            continue
        name, _, anchor = href.partition('#')
        dest = (path.parent / name).resolve() if name else path
        require(dest.is_relative_to(ROOT) and dest.exists(), f'{path}: broken {href}')
        if anchor:
            headings = re.findall(r'^#+ (.+)$', read(dest), re.M)
            slugs = {re.sub(r'[^\w -]', '', h.lower()).replace(' ', '-') for h in headings}
            require(anchor in slugs, f'{path}: missing #{anchor}')
        targets.add(dest)
    require(other in targets, f'{path}: missing language switch')


def check_figure(name):
    source = DOCS / 'architecture' / (name + '.drawio')
    cells = ET.parse(source).findall('.//mxCell')
    ids = {c.get('id') for c in cells}
    require(len(ids) == len(cells), f'{name}: duplicate ID')
    svg = ET.parse(source.with_suffix('.svg'))
    labels = [' '.join(t.itertext()).strip() for t in svg.findall('.//{*}text')]
    require(labels and not svg.findall('.//{*}image') and not svg.findall('.//{*}foreignObject'),
            f'{name}: use native vector text')
    require(bool(re.search(r'[\u4e00-\u9fff]', ''.join(labels))) == name.endswith('.zh-CN'),
            f'{name}: wrong figure language')
    layout = {}
    for c in cells:
        for key in ('source', 'target', 'parent'):
            if key in c.attrib:
                require(c.get(key) in ids, f'{name}: dangling {key}')
        for line in c.get('value', '').splitlines():
            require(line.strip() in labels, f'{name}: missing SVG label {line}')
        layout[c.get('id')] = (c.get('source'), c.get('target'), c.get('parent'),
                               [dict(g.attrib) for g in c.iter() if g is not c])
    return layout


def check():
    evidence = json.loads(read(DOCS / 'evidence/verification-summary.json'))
    version = 'v' + evidence['release']['version']
    baseline = 'v' + evidence['release_1_1_8']['version']
    for lang in ('en', 'zh-CN'):
        page = read(DOCS / lang / 'verification.md')
        require(('## ' + version) in page, f'{lang}: missing current verification')
        section = page.split('## ' + version, 1)[1].split('\n## ', 1)[0]
        for key in ('app_sha256', 'boot_sha256', 'bitstream_sha256', 'app_run', 'boot_run', 'hardware_run'):
            require(evidence['release'][key] in section, f'{lang}: wrong {key}')
        require(evidence['release']['boot_sha256'] in read(DOCS / lang / 'getting-started.md'),
                f'{lang}: invalid boot checksum')
    pairs = [(ROOT / name, ROOT / name.replace('.md', '.zh-CN.md'))
             for name in ('README.md', 'CHANGELOG.md', 'LICENSES/README.md')]
    names = {p.name for lang in ('en', 'zh-CN') for p in (DOCS / lang).glob('*.md')}
    require(len(names) >= 7, 'Missing topic')
    pairs.extend((DOCS / 'en' / n, DOCS / 'zh-CN' / n) for n in sorted(names))
    base = os.getenv('BASE', '')
    changed = set()
    if re.fullmatch('[0-9a-f]{40}', base) and int(base, 16):
        changed = set(subprocess.check_output(
            ['git', 'diff', '--name-only', base, 'HEAD'], cwd=ROOT, text=True).splitlines())
    for a, b in pairs:
        require(a.is_file() and b.is_file(), f'Missing translation: {a} or {b}')
        links(a, b)
        links(b, a)
        for pattern in (r'```(?:sh|toml)\n[\s\S]*?```', r'0x[0-9A-Fa-f]+',
                        r'https://github.com/[^ )]+/releases/[^ )]+', r'\b[a-f0-9]{64}\b'):
            require(sorted(re.findall(pattern, read(a))) == sorted(re.findall(pattern, read(b))),
                    f'{a}: translations differ for {pattern}')
        if (a.relative_to(ROOT).as_posix() in changed) != (b.relative_to(ROOT).as_posix() in changed):
            print(f'::warning::Review translation pair {a.name} and {b.name}')
    for path in pairs[1]:
        require(read(path).split('## ')[1].startswith(version), f'{path}: stale changelog')
    records = [(DOCS / lang / 'verification.md') for lang in ('en', 'zh-CN')]
    run_ids = [dict(re.findall(r'^\| (\d+p\d+) \| .*?\| (\d+T\d+Z-\w+) \|$', read(doc).split('## ' + baseline, 1)[1].split('\n## ', 1)[0], re.M))
               for doc in records]
    require(run_ids[0] == evidence['release_1_1_8']['mode_runs'], 'Incorrect release sessions')
    require(run_ids[0] == run_ids[1] and len(run_ids[0]) == 4, 'Check mode run IDs')
    for path in pairs[0]:
        require('/releases/tag/' + version + ')' in read(path), f'{path}: stale release')
        rows = re.findall(r'^\| (\d+p\d+) \| (.+)$', read(path), re.M)
        require(len(rows) == 4 and len(dict(rows)) == 4, f'{path}: missing mode')
        for mode, cells in rows:
            require(mode in run_ids[0], f'{path}: unknown mode {mode}')
            w, = (x for x in evidence['windows'] if x['series'] == run_ids[0][mode]
                  and x['mode'] == mode and x['window'] == 1)
            m, t = w['cycles_missing_delta'], w['target_cycles_delta']
            require(w['passed'] and w['valid'] and w['game'] and w['budget_ok']
                    and w['faults'] == w['dma_errors'] == 0 and 0 <= m * 10000 < t * 6
                    and w['cycles_missing_ppm'] == m * 1000000 // t,
                    f'{path}: invalid measurement for {mode}')
            rates = [format(w[k], '.2f') for k in (
                'capture_seq_fps', 'ps_frame_submit_fps', 'evip_input_sof_fps')]
            for doc in records:
                require(f"| {mode} | {cells} {run_ids[0][mode]} |" in read(doc), f'{doc}: table mismatch')
            require(cells == ' | '.join(rates + [f'{m} / {t}', str(m * 1000000 // t)]) + ' |',
                    f'{path}: incorrect measurement for {mode}')
    for name in ('gba-overview', 'frame-handoff'):
        require(check_figure(name) == check_figure(name + '.zh-CN'), f'{name}: layouts differ')
        for index, (lang, suffix) in enumerate((('en', ''), ('zh-CN', '.zh-CN'))):
            page = read(DOCS / lang / 'architecture.md')
            stem = f'architecture/{name}{suffix}'
            for ext in ('svg', 'drawio'):
                require(f'](../{stem}.{ext})' in page, f'{lang}: missing {stem}.{ext}')
            if name == 'gba-overview':
                require(f'](docs/{stem}.svg)' in read(pairs[0][index]), f'{lang}: wrong README figure')
    chart = ET.parse(DOCS / 'architecture/resource-use.svg')
    labels = [''.join(node.itertext()) for node in chart.findall('.//{*}text')]
    for name, (old, new, available) in evidence['release']['resources'].items():
        start = labels.index(name)
        require(labels[start+1:start+5] == [f'{old/available:.2%}', f'{new/available:.2%}',
                                            f'{old:,}', f'{new:,}'], f'{name}: outdated chart')
    print(f'Checked {len(pairs)} pairs, 4 measurements, 2 figure pairs and resource chart')


if __name__ == '__main__':
    check()
