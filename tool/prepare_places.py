"""Build the searchable Sri Lankan gazetteer from GeoNames LK.zip (CC BY 4.0)."""
import sys
import zipfile
from pathlib import Path

with zipfile.ZipFile(sys.argv[1]) as archive:
    rows = [line.split("\t") for line in archive.read("LK.txt").decode().splitlines()]

districts = {r[11]: r[1] for r in rows if r[7] == "ADM2"}
# Prioritize settlements over administrative areas and physical features.
rows.sort(key=lambda r: (r[6] != "P", -int(r[14] or 0)))
selected = []
for r in rows:
    if r[8] != "LK" or r[7] in {"PPLQ", "PPLH", "TRIG", "ESTX", "PPLW"}:
        continue
    names = dict.fromkeys([r[1], r[2], *r[3].split(",")])
    aliases = "|".join(n for n in names if n and n.lower() != r[1].lower())
    selected.append("\t".join([r[1], aliases, districts.get(r[11], "Sri Lanka"), r[4], r[5], r[6]]))
Path("assets/lk.tsv").write_text("\n".join(selected)+"\n", encoding="utf-8")
print(len(selected), "Sri Lankan entries")
