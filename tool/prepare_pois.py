"""Build Maga's Sri Lanka place catalogue from the Geofabrik OSM extract."""
import gzip
import hashlib
import json
import sys
from pathlib import Path

import osmium

KEYS = ('amenity', 'shop', 'tourism', 'leisure', 'healthcare', 'office', 'craft')
SKIP = {'no', 'yes', 'vacant', 'disused', 'bench', 'waste_basket', 'parking_space', 'shelter'}
UNNAMED = {'atm', 'parking', 'fuel', 'hospital', 'pharmacy', 'toilets', 'bus_stop', 'charging_station'}


def clean(v):
    return ' '.join((v or '').split())[:240]


def build(source, target):
    rows = set()
    # Resolve way geometry before filtering out nodes without POI tags.
    reader = osmium.FileProcessor(source, osmium.osm.NODE | osmium.osm.WAY).with_locations('sparse_mem_array')
    reader.with_filter(osmium.filter.KeyFilter(*KEYS, 'highway', 'railway'))
    for obj in reader:
        tags = obj.tags
        kind = next((tags.get(k) for k in KEYS if k in tags), None)
        if not kind and tags.get('highway') == 'bus_stop':
            kind = 'bus_stop'
        if not kind and tags.get('railway') in ('station', 'halt'):
            kind = 'train_station'
        if not kind or kind in SKIP or tags.get('access') == 'private':
            continue
        names = list(dict.fromkeys(clean(tags.get(k)) for k in
                     ('name:en', 'name', 'name:si', 'name:ta', 'alt_name', 'brand') if tags.get(k)))
        if not names and kind not in UNNAMED:
            continue
        if obj.is_node():
            lat, lon = obj.location.lat, obj.location.lon
        else:
            coords = [(n.lat, n.lon) for n in obj.nodes if n.location.valid()]
            if not coords:
                continue
            ys, xs = zip(*coords)
            lat, lon = (min(ys)+max(ys))/2, (min(xs)+max(xs))/2
        if not (5.8 < lat < 10 and 79 < lon < 82.1):
            continue
        address = ', '.join(clean(tags.get('addr:'+k)) for k in
                            ('housenumber','street','suburb','city') if tags.get('addr:'+k))
        rows.add('\t'.join([f'{lat:.6f}', f'{lon:.6f}', clean(kind),
                            names[0] if names else kind.replace('_',' ').title(),
                            clean(address), clean(tags.get('opening_hours')),
                            clean(tags.get('phone') or tags.get('contact:phone')),
                            clean(' '.join(names[1:]))]))
    if len(rows) < 10000:
        raise ValueError('Incomplete extract')
    target.mkdir(exist_ok=True, parents=True)
    raw = ('\n'.join(sorted(rows))+'\n').encode()
    blob = gzip.compress(raw, compresslevel=7, mtime=0)
    (target/'pois.gz').write_bytes(blob)
    meta = dict(schema=1, rows=len(rows), size=len(blob), sha256=hashlib.sha256(blob).hexdigest())
    (target/'pois.json').write_text(json.dumps(meta)+'\n')
    print(meta)


if __name__ == '__main__':
    build(sys.argv[1], Path(sys.argv[2]))
