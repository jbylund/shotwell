# builds a self contained HTML file from /q: stats of each thumbnail against a reference and side by side pictures
import base64, collections, html, json, os, statistics as st, sys
q, out = sys.argv[1], sys.argv[2]
credits = {}
cj = q + '/credits.json'
if os.path.exists(cj):
    for c in json.load(open(cj)): credits[os.path.splitext(c['file'])[0].lower()] = c
rows = []
for l in open(q + '/refstats.tsv'):
    f = l.rstrip('\n').split('\t')
    if len(f) < 24: continue
    stem, size, srcd, refd, appd, protod = f[0], int(f[1]), f[2], f[3], f[4], f[5]
    def grp(i): return dict(mean=float(f[i+1]), p95=int(f[i+2]), p99=int(f[i+3]), mx=int(f[i+4]), psnr=float(f[i+5]))
    rows.append(dict(stem=stem, size=size, src=srcd, ref=refd, appd=appd, protod=protod, app=grp(6), proto=grp(12), ap=grp(18), q90=grp(24) if len(f) >= 30 else None))
by = collections.defaultdict(list)
for r in rows: by[r['size']].append(r)
def b64(path):
    return 'data:image/jpeg;base64,' + base64.b64encode(open(path, 'rb').read()).decode() if os.path.exists(path) else ''
def fmt(x, n=2): return ('%.' + str(n) + 'f') % x
css, cards, nimg = [], [], 0
def cls(path):
    global nimg
    nimg += 1; name = 'i%d' % nimg
    css.append('.%s{background-image:url(%s)}' % (name, b64(path))); return name
stems = sorted({r['stem'] for r in rows})
for stem in stems:
    r5 = next(r for r in rows if r['stem'] == stem and r['size'] == 512)
    r1 = next((r for r in rows if r['stem'] == stem and r['size'] == 128), None)
    cr = credits.get(stem)
    title = html.escape(cr['title'].replace('File:', '')) if cr else html.escape(stem)
    lic = (' &middot; %s &middot; %s' % (html.escape(cr['license']), html.escape(cr['artist'][:60]))) if cr else ' &middot; developed from a RAW sample'
    w, h = [int(x) for x in r5['ref'].split('x')]
    pairs = {}
    for l in open(q + '/pairs.tsv'):
        s, sz, a, p = l.rstrip('\n').split('\t')
        if s == stem: pairs[int(sz)] = (a.replace('/q', q), p.replace('/q', q))
    a512, p512 = pairs[512]
    ims = [('Reference', cls('%s/ref/%s_512.jpg' % (q, stem)), ''), ('Application', cls(a512), 'mean %s &middot; p95 %d &middot; max %d' % (fmt(r5['app']['mean']), r5['app']['p95'], r5['app']['mx'])),
           ('Prototype', cls(p512), 'mean %s &middot; p95 %d &middot; max %d' % (fmt(r5['proto']['mean']), r5['proto']['p95'], r5['proto']['mx'])),
           ('|Application &minus; reference| &times;8', cls('%s/diff/%s_512_app.jpg' % (q, stem)), ''), ('|Prototype &minus; reference| &times;8', cls('%s/diff/%s_512_proto.jpg' % (q, stem)), '')]
    small = ''
    if r1:
        a128, p128 = pairs[128]
        small = '<div class="small">' + ''.join('<figure><div class="px %s" style="width:%dpx;height:%dpx"></div><figcaption>%s</figcaption></figure>' % (cls(pth), int(r1['ref'].split('x')[0]) * 2, int(r1['ref'].split('x')[1]) * 2, nm)
            for nm, pth in (('reference 128', '%s/ref/%s_128.jpg' % (q, stem)), ('application 128', a128), ('prototype 128', p128))) + '</div>'
    zoom_x, zoom_y = 50, 45
    cells = ''.join('<figure><div class="img %s" style="aspect-ratio:%d/%d"></div><div class="img zoom %s" style="aspect-ratio:1/1;background-position:%d%% %d%%"></div><figcaption>%s<br><small>%s</small></figcaption></figure>' % (c, w, h, c, zoom_x, zoom_y, nm, d) for nm, c, d in ims)
    cards.append('<section id="%s"><h3>%s</h3><p class="meta">source %s%s &middot; thumbnails: application %s, prototype %s</p><div class="row">%s</div>%s</section>' % (stem, title, r5['src'], lic, r5['appd'], r5['protod'], cells, small))
def table():
    t = '<table><tr><th>size</th><th>photos</th><th>app vs reference<br>mean / p95 / max</th><th>prototype vs reference<br>mean / p95 / max</th><th>app vs prototype<br>mean / p95 / max</th><th>JPEG quality 90 of the reference alone<br>mean / p95 / max</th><th>PSNR dB: app / prototype</th><th>different dimensions</th></tr>'
    for sz in (512, 360, 128):
        rs = by[sz]
        if not rs: continue
        def agg(k): return '%s / %s / %d' % (fmt(st.mean(r[k]['mean'] for r in rs)), fmt(st.mean(r[k]['p95'] for r in rs), 1), max(r[k]['mx'] for r in rs)) if rs[0][k] else '-'
        nd = sum(1 for r in rs if r['appd'] != r['protod'])
        t += '<tr><td>%d px</td><td>%d</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s / %s</td><td>%d</td></tr>' % (sz, len(rs), agg('app'), agg('proto'), agg('ap'), agg('q90') if rs[0]['q90'] else '-', fmt(st.mean(r['app']['psnr'] for r in rs), 1), fmt(st.mean(r['proto']['psnr'] for r in rs), 1), nd)
    return t + '</table>'
verdict = []
findings = []
for sz in (512, 360, 128):
    rs = by[sz]
    if rs and rs[0]['q90']:
        q = st.mean(r['q90']['mean'] for r in rs); a = st.mean(r['app']['mean'] for r in rs); p = st.mean(r['proto']['mean'] for r in rs)
        findings.append('%d px: encoding the perfect reference as a quality 90 JPEG alone is %s off on average, so what is left for the application is %s and for the prototype %s (of 255)' % (sz, fmt(q), fmt(a - q), fmt(p - q)))
nd = sum(1 for r in rows if r['appd'] != r['protod'])
for sz in (512, 360, 128):
    rs = by[sz]
    if rs:
        a = st.mean(r['app']['mean'] for r in rs); p = st.mean(r['proto']['mean'] for r in rs)
        verdict.append('%d px: the %s is closer to the reference (mean difference %s against %s of 255)' % (sz, 'prototype' if p < a else 'application', fmt(min(a, p)), fmt(max(a, p))))
page = '''<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Thumbnail quality check</title>
<style>
:root{--bg:#fff;--fg:#1d1d1f;--mut:#666;--line:#ddd;--card:#f6f6f7}@media (prefers-color-scheme:dark){:root{--bg:#161618;--fg:#eee;--mut:#9a9a9f;--line:#333;--card:#202023}}
body{font:15px/1.5 system-ui,sans-serif;background:var(--bg);color:var(--fg);margin:0 auto;max-width:1500px;padding:16px 20px 60px}
h1{font-size:24px;margin:8px 0}h2{font-size:18px;margin-top:28px}h3{font-size:15px;margin:0}small,.meta{color:var(--mut)}.meta{margin:2px 0 8px;font-size:12px}
table{border-collapse:collapse;margin:10px 0}td,th{border:1px solid var(--line);padding:6px 10px;text-align:left;font-size:13px}th{background:var(--card)}
section{background:var(--card);border-radius:8px;padding:12px;margin:14px 0}.row{display:flex;gap:10px;flex-wrap:wrap}figure{margin:0;width:calc(20% - 8px);min-width:180px}
.img{background-size:contain;background-repeat:no-repeat;width:100%;background-color:#000}.zoom{background-size:400%;image-rendering:pixelated;margin-top:4px}figcaption{font-size:12px;margin-top:3px}
.small{display:flex;gap:14px;margin-top:8px}.px{background-size:100% 100%;image-rendering:pixelated}.small figure{width:auto;min-width:0}
ul{margin:6px 0}code{background:var(--card);padding:1px 5px;border-radius:4px}
''' + '\n'.join(css) + '''
</style></head><body>
<h1>Thumbnail quality check: the import prototype against the application</h1>
<p>The same %d photos (large JPEGs of different scenes) were imported by the application (<code>wip/full</code> with the <code>SortedList</code> change, the thumbnails it writes to its cache) and by the prototype of <code>docs/import-pipeline-prototype</code> (one scaled libjpeg decode, area averaging 512 &rarr; 360 &rarr; 128, libjpeg-turbo quality 90). The <b>reference</b> is made from the full size image with no DCT scaling, by area averaging to the thumbnail size, and is not JPEG compressed. Differences are in 8 bit values (of 255) per colour channel, over every pixel of the thumbnail, <i>mean</i> being the mean absolute difference and <i>p95</i> the value that 95%% of the samples are below. Both thumbnails are JPEG compressed at about the same quality, which by itself adds a difference of a few units.</p>
<h2>Summary</h2>%s<ul>%s</ul><h2>What it shows</h2><ul>%s<li>The application and the prototype are about as far from the reference as each other, and differ from each other by about as much as either does from it; neither is systematically better. Which one is closer depends on the photo (look at the numbers under each picture).</li><li>The thumbnails are not identical to the pixel: the application and the prototype differ by one pixel in the short side for %d of the %d thumbnails (for example a 5496&times;3670 photo at 360 px is 360&times;241 in the application and 360&times;240 in the prototype). The application's rule is not plain rounding of the exact size (it gives 241 for 240.39); the prototype rounds each size from the previous thumbnail. A rewrite that keeps the sizes of the application has to read its rule out of its code first.</li><li>The largest single differences (up to about 150 of 255) are at sharp edges of fine detail, in both, in the same places.</li></ul>
<h2>Each photo</h2><p class="meta">Under each picture, a 4&times; crop of its centre with the pixels left square. The &times;8 images show the difference to the reference made 8 times brighter: black is identical.</p>
%s
</body></html>''' % (len(stems), table(), ''.join('<li>%s</li>' % v for v in verdict), ''.join('<li>%s</li>' % v for v in findings), nd, len(rows), '\n'.join(cards))
open(out, 'w').write(page)
print(out, '%.1f MB' % (os.path.getsize(out) / 1e6), len(stems), 'photos')
