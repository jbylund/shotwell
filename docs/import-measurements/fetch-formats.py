# one request at a time with pauses: a few small, freely licensed files of each format from Wikimedia Commons
import json, os, re, sys, time, urllib.parse, urllib.request
UA = 'format-sample-check/1.0 (offline test corpus, a few dozen requests)'
API = 'https://commons.wikimedia.org/w/api.php'
out = sys.argv[1]
want = {'image/png': ('png', 4), 'image/tiff': ('tif', 3), 'image/webp': ('webp', 3), 'image/gif': ('gif', 3), 'image/bmp': ('bmp', 2), 'image/x-ms-bmp': ('bmp', 2),
        'image/svg+xml': ('svg', 3), 'image/avif': ('avif', 2), 'image/heic': ('heic', 2), 'image/jxl': ('jxl', 2), 'image/jp2': ('jp2', 2),
        'video/webm': ('webm', 2), 'video/ogg': ('ogv', 2)}
def get(url, binary=False):
    for attempt in range(5):
        req = urllib.request.Request(url, headers={'User-Agent': UA})
        try:
            with urllib.request.urlopen(req, timeout=120) as r: return r.read() if binary else json.load(r)
        except urllib.error.HTTPError as e:
            if e.code not in (429, 503) or attempt == 4: raise
            wait = int(e.headers.get('Retry-After') or 0) or 30 * (attempt + 1)
            print('  rate limited, waiting', wait, flush=True); time.sleep(wait)
def clean(s): return re.sub(r'\s+', ' ', re.sub(r'<[^>]+>', '', s or '')).strip()
credits = []
for mime, (ext, n) in want.items():
    got = 0
    q = {'action': 'query', 'format': 'json', 'generator': 'search', 'gsrnamespace': '6', 'gsrlimit': '30', 'gsrsearch': 'filemime:%s' % mime,
         'prop': 'imageinfo', 'iiprop': 'url|size|mime|extmetadata'}
    try: d = get(API + '?' + urllib.parse.urlencode(q))
    except Exception as e: print('api error', mime, e); continue
    time.sleep(3)
    pages = sorted(d.get('query', {}).get('pages', {}).values(), key=lambda p: p.get('index', 0))
    print(mime, len(pages), 'candidates', flush=True)
    for page in pages:
        if got >= n: break
        ii = (page.get('imageinfo') or [{}])[0]; md = ii.get('extmetadata', {})
        if ii.get('mime') != mime or not (20_000 <= ii.get('size', 0) <= 12_000_000): continue
        lic = clean(md.get('LicenseShortName', {}).get('value'))
        if not re.match(r'(CC0|CC BY|Public domain|PD)', lic): continue
        path = '%s/%s_%02d.%s' % (out, ext, got, ext)
        try: data = get(ii['url'], binary=True)
        except Exception as e: print('  download error', page['title'], e); time.sleep(3); continue
        open(path, 'wb').write(data); time.sleep(5)
        credits.append({'file': os.path.basename(path), 'mime': mime, 'title': page['title'], 'url': ii.get('descriptionurl'), 'license': lic,
                        'artist': clean(md.get('Artist', {}).get('value'))[:100], 'bytes': len(data)})
        got += 1; print('  ', os.path.basename(path), len(data), lic, page['title'][:50], flush=True)
json.dump(credits, open(out + '/credits.json', 'w'), indent=1)
print(len(credits), 'files')
