"""Build a compact Sri Lankan road index from the Geofabrik OSM PBF."""
import gzip
import osmium
import re
import sys
from pathlib import Path

MAIN = {'motorway', 'trunk', 'primary', 'secondary', 'tertiary'}
PAVED = {'paved', 'asphalt', 'concrete', 'concrete:plates', 'concrete:lanes',
         'paving_stones', 'sett', 'cobblestone'}
UNPAVED = {'unpaved', 'gravel', 'fine_gravel', 'dirt', 'earth', 'sand', 'mud',
           'grass', 'compacted', 'ground', 'laterite'}
ROADS = MAIN | {x+'_link' for x in MAIN} | {
    'residential', 'living_street', 'service', 'unclassified', 'track', 'road'}


def key(point):
    return round(point.lat * 100000) * 1000000 + round((point.lon-79)*100000)


def varint(buf, value):
    while value > 127:
        buf.append((value & 127) | 128)
        value >>= 7
    buf.append(value)


def build(path):
    labels, crossings = {}, set()
    reader = osmium.FileProcessor(path, osmium.osm.NODE | osmium.osm.WAY)
    reader.with_locations('sparse_mem_array').with_filter(osmium.filter.KeyFilter('highway', 'railway'))
    for obj in reader:
        t = obj.tags
        if obj.is_node():
            if t.get('railway') == 'level_crossing':
                crossings.add(key(obj.location))
            continue
        h = t.get('highway')
        if h not in ROADS:
            continue
        surface = t.get('surface')
        width = re.fullmatch(r'(\d+(?:\.\d+)?)\s*m?', t.get('width','').strip())
        narrow = t.get('narrow') == 'yes' or (width and 0 < float(width[1]) < 4)
        # Each feature has complementary bits. Conflicts at junctions are unknown.
        flag = 1 if h.removesuffix('_link') in MAIN else 2
        flag |= 4 if surface in PAVED else 8 if surface in UNPAVED else 12
        flag |= 16 if narrow else 32 if width and float(width[1]) >= 4 or t.get('narrow') == 'no' else 48
        for n in obj.nodes:
            if n.location.valid():
                k = key(n)
                labels[k] = labels.get(k, 0) | flag
    buf = bytearray()
    prev = 0
    for k in sorted(labels):
        varint(buf, k-prev)
        buf.append(labels[k])
        prev = k
    print(len(labels), 'vertices,',len(crossings),'crossings')
    Path('assets/roads.gz').write_bytes(gzip.compress(buf,compresslevel=6,mtime=0))
    Path('assets/crossings.txt').write_text(''.join(f'{k//1000000/1e5:.5f},{79+k%1000000/1e5:.5f}\n' for k in sorted(crossings)))


if __name__ == '__main__':
    build(sys.argv[1])
