#!/usr/bin/env python3
"""Write the Roadmap poster as a PNG (2560 x 1440): the 'roadmap at a glance' composition of the Roadmap page.

    python3 -I tools/community/roadmap_poster.py                       # the committed state
    python3 -I tools/community/roadmap_poster.py --out <file.png>      # somewhere else
    python3 -I tools/community/roadmap_poster.py --preview-reached --out <file.png>
                                                                       # the reached look; a preview, not the state

The poster is built from the same state as the page (docs/community/roadmap-state.json, or the state roadmap.py
derives with --preview-reached), so it cannot disagree with the page. Every item of every group is shown as a chip
with its state icon; the poster never shows counts. It is one self-contained HTML page with no external fonts, images
or scripts. The PNG is a build artefact: by default it goes to apps/bezgelor_portal/priv/static/roadmap-poster.png,
which the portal serves as the page's "Download as image" link; that file is git-ignored and not committed.

The browser is the first of chromium, chromium-browser, google-chrome or chrome found on PATH.
"""
import html
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import roadmap as rm  # noqa: E402

ROOT = rm.ROOT
DEFAULT_OUT = os.path.join(ROOT, 'apps', 'bezgelor_portal', 'priv', 'static', 'roadmap-poster.png')
WIDTH, HEIGHT, SCALE = 1280, 720, 2  # CSS pixels and device scale: 2560 x 1440 pixels

CSS = """
*{box-sizing:border-box}
html,body{margin:0;background:#0a0a1a;color:#d9dce6;font-family:system-ui,-apple-system,"Segoe UI",Roboto,Helvetica,Arial,sans-serif}
.poster{width:%dpx;height:%dpx;padding:12px 20px 10px;position:relative;overflow:hidden;
  background:radial-gradient(60%% 55%% at 88%% 0%%,rgba(0,240,255,.16),transparent 70%%),
             radial-gradient(55%% 50%% at 0%% 100%%,rgba(255,0,170,.12),transparent 70%%),
             linear-gradient(180deg,#0e0e24,#0a0a1a);display:flex;flex-direction:column}
.head{display:flex;justify-content:space-between;align-items:flex-end;gap:14px}
.kicker{margin:0;font-size:10px;font-weight:800;letter-spacing:.24em;text-transform:uppercase;color:#00f0ff}
.title{margin:0;font-size:28px;font-weight:800;letter-spacing:-.02em;line-height:1.05;color:#fff}
.status{text-align:right;font-size:11px;color:rgba(255,255,255,.7)}
.status b{color:#34d399;font-size:13px}
.working{margin:6px 0 0;font-size:12px;font-weight:700;color:#fff}
.band{display:flex;gap:8px;margin:8px 0 6px;padding:4px 0;border-top:1px solid rgba(255,255,255,.14);border-bottom:1px solid rgba(255,255,255,.14)}
.band div{flex:var(--w) 1 0;text-align:center;font-size:9.5px;font-weight:800;letter-spacing:.2em;text-transform:uppercase;color:var(--c)}
.cols{display:flex;gap:8px;align-items:stretch;flex:1;min-height:0}
.col{flex:var(--w) 1 0;min-width:0;display:flex;flex-direction:column;border-radius:10px;overflow:hidden;
  border:1px solid color-mix(in srgb,var(--c) 50%%,transparent);background:color-mix(in srgb,var(--c) 7%%,rgba(255,255,255,.03))}
.col.later{opacity:.7}
.colhead{height:44px;padding:6px 8px;display:flex;flex-direction:column;justify-content:center;text-align:center;background:color-mix(in srgb,var(--c) 26%%,transparent)}
.colhead svg{width:16px!important;height:16px!important;display:block;margin:0 auto}
.stage{font-size:8.5px;font-weight:800;letter-spacing:.2em;text-transform:uppercase;color:var(--c)}
.ctitle{font-size:13px;font-weight:800;color:#fff;line-height:1.2}
.cband{font-size:9.5px;font-weight:700;color:rgba(255,255,255,.66)}
.body{padding:5px 6px;display:grid;gap:4px;align-content:start;flex:1}
.gtitle{display:flex;align-items:center;gap:5px;margin-bottom:2px;font-size:11px;font-weight:800;letter-spacing:0;text-transform:none;color:#ffffff}
.chips{display:flex;flex-wrap:wrap;align-items:center;gap:3px;list-style:none;margin:0 0 0 10px;padding:0}
.chips>li{display:flex}
.colhead .bar{margin:4px 0 0}
.sub{margin:4px 0 0;max-width:420px;font-size:11px;line-height:1.4;color:rgba(255,255,255,.66)}
.chip{box-sizing:border-box;height:18px;display:flex;align-items:center;vertical-align:middle;gap:3px;margin:0;padding:0 5px;border-radius:4px;font-size:8px;line-height:1;color:#e8eaf2;
  background:color-mix(in srgb,var(--a) 8%%,rgba(255,255,255,.02));border:1px solid color-mix(in srgb,var(--a) 40%%,transparent)}
.chip.lvl{min-width:18px;justify-content:center;font-weight:700}
.ring{width:9px;height:9px;flex:none;border-radius:50%%;border:1.5px solid var(--a);box-sizing:border-box;display:grid;place-items:center}
.ring svg{display:block;width:6px;height:6px;visibility:hidden}
.ring.v{background:#34d399;border-color:#34d399;color:#04140c}.ring.v svg{visibility:visible}
.ring.s{background:transparent;border-color:#60a5fa;color:#60a5fa}.ring.s svg{visibility:visible}
.ring.t{background:transparent;border-color:#34d399;color:#34d399}.ring.t svg{visibility:visible}
.ring.p{background:linear-gradient(90deg,#00f0ff 50%%,transparent 50%%);border-color:#00f0ff}
.ring.u{border-color:rgba(255,255,255,.4)}
.foot{margin-top:auto;padding:5px 8px 6px;border-top:1px solid rgba(255,255,255,.14)}
.bar{position:relative;height:5px;border-radius:99px;background:rgba(127,127,127,.22);overflow:hidden}
.bar i{position:absolute;left:0;top:0;bottom:0;background:linear-gradient(90deg,#34d399,#00f0ff)}
.bar em{position:absolute;top:0;bottom:0;background:repeating-linear-gradient(135deg,#60a5fa 0 3px,rgba(96,165,250,.45) 3px 6px)}
.lane{margin-top:6px;padding-top:6px;border-top:1px dashed rgba(255,255,255,.18);display:grid;grid-template-columns:repeat(3,1fr);gap:8px}
.lane .label{grid-column:1/-1;font-size:9px;font-weight:800;letter-spacing:.18em;text-transform:uppercase;color:#b06bff}
.pv{border:1px solid color-mix(in srgb,var(--c) 45%%,transparent);border-radius:8px;padding:5px 7px;background:color-mix(in srgb,var(--c) 7%%,transparent)}
.pv .pt{font-size:10px;font-weight:800;color:#fff;margin-bottom:3px}
.pv .gtitle{margin:2px 0 1px}
.legend{display:flex;gap:14px;margin-top:6px;font-size:9px;color:rgba(255,255,255,.7);align-items:center}
.legend span{display:inline-flex;align-items:center;gap:4px}
.note{margin:4px 0 0;font-size:9px;color:rgba(255,255,255,.6)}
"""

COLOURS = {'reached': '#34d399', 'done': '#34d399', 'release candidate': '#fbbf24', 'current': '#00f0ff',
           'next': '#ff00aa', 'later': '#8a8fa3', 'parallel': '#b06bff'}
ICON_STATE = {rm.VALIDATED: 'v', rm.PLAYED_THROUGH: 't', rm.SIMULATED: 's', rm.PROGRESS: 'p', rm.UNTESTED: 'u'}
ICON_COLOUR = {rm.VALIDATED: '#34d399', rm.PLAYED_THROUGH: '#34d399', rm.SIMULATED: '#60a5fa', rm.PROGRESS: '#00f0ff',
               rm.UNTESTED: '#8a8fa3'}
TICK = ('<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="2.8" stroke-linecap="round" '
        'stroke-linejoin="round"><path d="M3.2 8.4l3 3 6.4-6.6"/></svg>')
TROPHY = ('<svg viewBox="0 0 48 48" width="22" height="22" fill="none" stroke="#f5c451" stroke-width="2.4" '
          'stroke-linejoin="round"><path d="M14 8h20v12a10 10 0 0 1-20 0V8z"/><path d="M14 12H8a6 6 0 0 0 6 10M34 '
          '12h6a6 6 0 0 1-6 10"/><path d="M24 30v7M16 40h16M19 37h10"/></svg>')
STAR = ('<svg viewBox="0 0 48 48" width="22" height="22" fill="none" stroke="#00f0ff" stroke-width="2.4" '
        'stroke-linejoin="round"><path d="M24 6l5 12 13 1-10 8 4 13-12-8-12 8 4-13-10-8 13-1z"/></svg>')


def stage_word(m):
    if m['stage'] == 'release':
        return 'Release 1.0' if m['status'] == 'reached' else 'Release 1.0 candidate'
    return {'done': 'Done', 'current': 'Now', 'next': 'Next', 'later': 'Later', 'parallel': 'In parallel'}[m['stage']]


def colour(m):
    return COLOURS.get(m['status'], COLOURS['later'])


def ring(state, cls='ring'):
    key = ICON_STATE[state]
    return '<span class="%s %s" style="--a:%s">%s</span>' % (cls, key, ICON_COLOUR[state], TICK)


def chip(item):
    level = item['label'].isdigit()
    return '<li><span class="chip%s" style="--a:%s">%s<span>%s</span></span></li>' % (
        ' lvl' if level else '', ICON_COLOUR[item['state']], ring(item['state']), html.escape(item['label']))


def group(g):
    chips = ''.join(chip(i) for i in g['items'])
    return ('<div><div class="gtitle">%s<span>%s</span></div><ul class="chips">%s</ul></div>') % (
        ring(g['state']), html.escape(g['name']), chips)


def bar(m):
    p = m['progress']
    total = p['total'] or 1
    v = round(p['validated'] * 100 / total)
    s = round((p['simulated'] + p['played through']) * 100 / total)
    return '<div class="bar"><i style="width:%d%%"></i><em style="left:%d%%;width:%d%%"></em></div>' % (v, v, s)


def weight(m, release_id):
    """The relative width of a column: the release column is widest (it lists every level and system), the current
    stage wider than the later ones."""
    if m['id'] == release_id:
        return '3'
    return {'current': '1.3', 'next': '1.1'}.get(m['stage'], '0.9')


def column(m, release_id):
    """A milestone's column: its heading (title, level band and the progress bar, which carries no numbers), then its
    groups with their items indented under each heading. The stage is named only by the band above the columns."""
    cls = 'col' + (' later' if m['stage'] == 'later' else '')
    weight_value = weight(m, release_id)
    groups = ''.join(group(g) for g in m['poster'])
    return ('<div class="%s" style="--w:%s;--c:%s"><div class="colhead">'
            '<div class="ctitle">%s</div>%s</div>'
            '<div class="body">%s</div></div>') % (
        cls, weight_value, colour(m), html.escape(m['title']), bar(m), groups)


def lane_item(m):
    groups = ''.join(group(g) for g in m['poster'])
    return '<div class="pv" style="--c:%s"><div class="pt">%s</div>%s</div>' % (
        colour(m), html.escape(m['title']), groups)


# Run in the browser after the poster is laid out. It reports the height the poster needs (its natural height) and every
# column whose content is clipped by the frame, so the export can be sized to fit and can fail when it does not.
REPORT_JS = """<script>(function(){
var poster=document.querySelector('.poster');
var over=[];
document.querySelectorAll('.col').forEach(function(c){
  if(c.scrollHeight>c.clientHeight+1){ over.push(c.querySelector('.ctitle').textContent); }
});
var saved=poster.style.height; poster.style.height='auto';
var needed=poster.scrollHeight; poster.style.height=saved;
var rep=document.createElement('div'); rep.id='rm-report';
rep.setAttribute('data-needed', String(needed));
rep.setAttribute('data-overflow', JSON.stringify(over));
document.body.appendChild(rep);
})();</script>"""


def poster_html(state, height=HEIGHT):
    release_id = state['release']['milestone']
    pve = [m for m in state['milestones'] if m['track'] == 'pve']
    pvp = [m for m in state['milestones'] if m['track'] == 'pvp']
    band = ''.join('<div style="--w:%s;--c:%s">%s</div>' % (
        weight(m, release_id), colour(m), html.escape(stage_word(m))) for m in pve)
    preview = ' Preview of the reached state, not the published page.' if state.get('preview') else ''
    legend = ('<div class="legend"><span>%s validated</span><span>%s played through</span><span>%s simulated</span><span>%s in progress</span>'
              '<span>%s untested</span></div>') % (
        ring(rm.VALIDATED), ring(rm.PLAYED_THROUGH), ring(rm.SIMULATED), ring(rm.PROGRESS), ring(rm.UNTESTED))
    return """<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Roadmap at a glance</title>
<style>%s</style></head><body><div class="poster">
<div class="head"><div><p class="kicker">Bezgelor</p><h1 class="title">Roadmap at a glance</h1></div>
<p class="sub">Stages, not dates. Each column is a milestone; select one to read its checklist.</p></div>
<div class="band">%s</div>
<div class="cols">%s</div>
<div class="lane"><div class="label">PvP, in parallel</div>%s</div>
%s
<p class="note">Content and timing subject to change.%s</p>
</div></body></html>""" % (
        CSS % (WIDTH, height), band, ''.join(column(m, release_id) for m in pve),
        ''.join(lane_item(m) for m in pvp), legend, html.escape(preview)) + REPORT_JS


def measure(page):
    """Load the poster in a headless browser and return (the height its content needs, the columns clipped by its
    frame). The page's own report (REPORT_JS) gives both, so the numbers are what the browser lays out."""
    dom = subprocess.run([browser(), '--headless', '--no-sandbox', '--disable-gpu', '--hide-scrollbars',
                          '--window-size=%d,%d' % (WIDTH, HEIGHT), '--virtual-time-budget=2000', '--dump-dom',
                          'file://%s' % page], check=True, capture_output=True, text=True, timeout=180,
                         env=browser_env()).stdout
    needed = re.search(r'id="rm-report" data-needed="(\d+)"', dom)
    over = re.search(r'id="rm-report"[^>]*data-overflow="([^"]*)"', dom)
    if not needed or not over:
        raise SystemExit('roadmap_poster: the browser did not report the poster layout')
    return int(needed.group(1)), json.loads(html.unescape(over.group(1)))


def browser_env():
    """The environment for the browser. Chromium keeps a socket under TMPDIR, and a long TMPDIR (a worktree path) makes
    that socket path too long for the kernel: the browser then aborts. It therefore gets /tmp."""
    return dict(os.environ, TMPDIR='/tmp')


def browser():
    for name in ('chromium', 'chromium-browser', 'google-chrome', 'chrome'):
        path = shutil.which(name)
        if path:
            return path
    raise SystemExit('roadmap_poster: no chromium, chromium-browser, google-chrome or chrome on PATH')


def main(argv):
    out = argv[argv.index('--out') + 1] if '--out' in argv else None
    preview = '--preview-reached' in argv
    if preview and out is None:
        print('roadmap_poster: --preview-reached writes a preview only: give --out <file>', file=sys.stderr)
        return 2
    out = out or DEFAULT_OUT
    try:
        if preview:
            state = rm.build(rm.load_source(), rm.Derive(), preview=True)
        else:
            with open(rm.OUT, encoding='utf8') as f:
                state = json.load(f)
    except rm.RoadmapError as e:
        print('roadmap_poster: %s' % e, file=sys.stderr)
        return 1
    workdir = tempfile.mkdtemp(prefix='roadmap-poster-')
    try:
        page = os.path.join(workdir, 'poster.html')
        with open(page, 'w', encoding='utf8') as f:
            f.write(poster_html(state, HEIGHT))
        # First pass: how tall the poster needs to be. The frame is at least 16:9 (2560 x 1440 pixels) and grows
        # when the content needs more height; nothing is cropped.
        needed, _ = measure(page)
        height = max(HEIGHT, math.ceil(needed))
        with open(page, 'w', encoding='utf8') as f:
            f.write(poster_html(state, height))
        needed, overflow = measure(page)
        if overflow:
            print('roadmap_poster: content is clipped by the poster frame in: %s' % ', '.join(overflow),
                  file=sys.stderr)
            return 1
        os.makedirs(os.path.dirname(out), exist_ok=True)
        cmd = [browser(), '--headless', '--no-sandbox', '--disable-gpu', '--hide-scrollbars',
               '--force-device-scale-factor=%d' % SCALE, '--window-size=%d,%d' % (WIDTH, height),
               '--virtual-time-budget=2000', '--screenshot=%s' % os.path.abspath(out),
               'file://%s' % page]
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=180,
                       env=browser_env())
    finally:
        shutil.rmtree(workdir, ignore_errors=True)
    print('wrote %s, %dx%d pixels (%s)' % (
        out, WIDTH * SCALE, height * SCALE,
        'preview of the reached state, not the committed state' if preview else 'the committed state'))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
