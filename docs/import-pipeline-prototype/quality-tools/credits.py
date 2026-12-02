# the credits of the images already downloaded (metadata only; no image is fetched)
import json, re, time, urllib.parse, urllib.request
UA = 'thumbnail-quality-check/1.0 (offline image comparison, a handful of requests)'
logged = [("mountain lake landscape", "File:Λίμνη Στυμφαλίας 5.jpg"), ("portrait photograph man", "File:Bearded man smoking pipe-3013924.jpg"),
    ("portrait photograph woman", "File:Frances Benjamin Johnston, Self-Portrait (as \"New Woman"), ("cathedral interior", "File:Salford Cathedral Memorial Chapel.jpg"),
    ("macro insect", "File:Hummel Cosmea-20231018-RM-170758.jpg"), ("night city skyline", "File:2024-11-17-Lower Manhattan-0593.jpg")]
clean = lambda s: re.sub(r'\s+', ' ', re.sub(r'<[^>]+>', '', s or '')).strip()
out = []
for i, (subj, title) in enumerate(logged):
    q = {'action': 'query', 'format': 'json', 'generator': 'prefixsearch', 'gpssearch': title[:50], 'gpsnamespace': '6', 'gpslimit': '5', 'prop': 'imageinfo', 'iiprop': 'url|size|extmetadata'}
    req = urllib.request.Request('https://commons.wikimedia.org/w/api.php?' + urllib.parse.urlencode(q), headers={'User-Agent': UA})
    d = json.load(urllib.request.urlopen(req, timeout=60)); time.sleep(3)
    pages = [p for p in d.get('query', {}).get('pages', {}).values() if p['title'].startswith(title[:48])]
    p = pages[0]; ii = p['imageinfo'][0]; md = ii['extmetadata']
    out.append({'file': 'scene_%02d.JPG' % i, 'subject': subj, 'title': p['title'], 'url': ii['descriptionurl'], 'license': clean(md.get('LicenseShortName', {}).get('value')),
                'artist': clean(md.get('Artist', {}).get('value'))[:120], 'width': ii['width'], 'height': ii['height']})
    print(i, out[-1]['title'][:50], '|', out[-1]['license'], '|', out[-1]['artist'][:40])
json.dump(out, open('/corpus/sets/scenes30/credits.json', 'w'), indent=1)
