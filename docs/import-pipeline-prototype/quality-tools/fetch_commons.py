# Downloads one large JPEG for each subject from Wikimedia Commons into /corpus/sets/scenes30/photos and writes credits.json.
# Featured pictures first (all are freely licensed); one request at a time, with a pause.
import json, os, re, sys, time, urllib.parse, urllib.request
UA = 'thumbnail-quality-check/1.0 (offline image comparison, a handful of requests)'
API = 'https://commons.wikimedia.org/w/api.php'
subjects = ["mountain lake landscape", "portrait photograph man", "portrait photograph woman", "cathedral interior", "macro insect", "night city skyline",
    "street market", "autumn forest", "beach sunset", "bird in flight", "food dish", "snow winter landscape", "flower macro",
    "fireworks", "modern architecture facade", "desert dunes", "waterfall", "old town street", "church ceiling", "railway station",
    "ocean waves", "milky way", "mammal wildlife", "eye close-up", "bridge", "fog morning", "spider web dew", "stained glass window",
    "sports action", "vintage car"]
out = '/corpus/sets/scenes30/photos'; os.makedirs(out, exist_ok=True)
def get(url, binary=False):
    for attempt in range(5):
        req = urllib.request.Request(url, headers={'User-Agent': UA})
        try:
            with urllib.request.urlopen(req, timeout=120) as r: return r.read() if binary else json.load(r)
        except urllib.error.HTTPError as e:
            if e.code not in (429, 503) or attempt == 4: raise
            wait = int(e.headers.get('Retry-After') or 0) or 20 * (attempt + 1)
            print('  rate limited, waiting', wait, 's', flush=True); time.sleep(wait)
def clean(s): return re.sub(r'\s+', ' ', re.sub(r'<[^>]+>', '', s or '')).strip()
credits = []; seen = set()
for subj in subjects:
    if len(credits) >= int(sys.argv[1]): break
    found = None
    for extra in ('incategory:"Featured pictures on Wikimedia Commons" ', ''):
        q = {'action': 'query', 'format': 'json', 'generator': 'search', 'gsrnamespace': '6', 'gsrlimit': '12',
             'gsrsearch': extra + 'filetype:bitmap -painting -drawing -engraving -illustration -map ' + subj, 'prop': 'imageinfo', 'iiprop': 'url|size|mime|extmetadata'}
        try: d = get(API + '?' + urllib.parse.urlencode(q))
        except Exception as e: print('api error', subj, e); time.sleep(2); continue
        time.sleep(2.0)
        for page in sorted(d.get('query', {}).get('pages', {}).values(), key=lambda p: p.get('index', 0)):
            ii = (page.get('imageinfo') or [{}])[0]; md = ii.get('extmetadata', {})
            if ii.get('mime') != 'image/jpeg' or page['title'] in seen: continue
            if not (3000 <= ii.get('width', 0) <= 9000 and 2000 <= ii.get('height', 0) <= 9000): continue
            if ii.get('size', 0) > 30_000_000: continue
            lic = clean(md.get('LicenseShortName', {}).get('value'))
            if not re.match(r'(CC0|CC BY|Public domain|PD)', lic): continue
            found = (page['title'], ii, lic, clean(md.get('Artist', {}).get('value')), extra != ''); break
        if found: break
    if not found: print('nothing for', subj); continue
    title, ii, lic, artist, featured = found; seen.add(title)
    path = '%s/scene_%02d.JPG' % (out, len(credits))
    try: data = get(ii['url'], binary=True)
    except Exception as e: print('download error', title, e); time.sleep(2); continue
    open(path, 'wb').write(data); time.sleep(4.0)
    credits.append({'file': os.path.basename(path), 'subject': subj, 'title': title, 'url': ii.get('descriptionurl'), 'license': lic,
                    'artist': artist[:120], 'width': ii['width'], 'height': ii['height'], 'bytes': len(data), 'featured': featured})
    print('%2d %-30s %5dx%-5d %5.1f MB  %s  %s' % (len(credits) - 1, subj, ii['width'], ii['height'], len(data) / 1e6, lic, title[:60]))
json.dump(credits, open('/corpus/sets/scenes30/credits.json', 'w'), indent=1)
print(len(credits), 'images')
