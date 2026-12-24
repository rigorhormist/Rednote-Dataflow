"""Refresh the local, offline city index from a GeoNames cities15000.zip on macOS.

Source and credit: https://www.geonames.org/ (CC BY 4.0). This script filters
names/columns and adds Chinese spelling variants. No user data is required.
"""
import gzip
import json
from pathlib import Path
import re
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parent.parent
source = zipfile.ZipFile(sys.argv[1]).read("cities15000.txt").decode().splitlines()
rows, han, countries = [], set(), set()
for line in source:
    a = line.split("\t")
    if len(a)<19 or not a[8] or not a[17] or abs(float(a[4]))>=85:
        continue
    # Native and ASCII names, plus non-Roman local or translated names.
    aliases = {name for name in a[3].split(",") if 2<=len(name)<=45 and
               (re.search(r"[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]",name)
                or name in ('New York','NYC','Bangkok','Athens','Venice','Florence','Copenhagen','Vienna',
                            'Munich','Prague','Lisbon','Naples','Brussels','Cologne','Rome','Milan'))}
    aliases |= {a[1],a[2]}
    aliases |= {s[:-1] for s in aliases if len(s)>=3 and s.endswith('市')}
    if a[7]=='PPLC':
        aliases |= {s.removesuffix('特区') for s in aliases if s.endswith('特区')}
        aliases |= {s.removesuffix('特區') for s in aliases if s.endswith('特區')}
    if a[7]=='PPLA' and a[8]=='JP':
        aliases |= {s+'府' for s in aliases if s in ('京都','大阪')}
    # Localized spellings absent from this extract, tied to a single
    # GeoNames record rather than every town with the same name.
    aliases.update({'2643123':['曼城'],'1151254':['普吉岛','普吉島'],
                    '6691831':['梵蒂冈','梵蒂岡'],'1609350':['กรุงเทพ','กรุงเทพมหานคร']}.get(a[0],[]))
    if a[2].endswith(" City"):
        aliases.add(a[2][:-5])
    countries.add(a[8])
    han.update(s for s in aliases if re.search(r"[\u3400-\u9fff]",s))
    rows.append((a[2],a[8],a[17],int(a[14]),float(a[4]),float(a[5]),aliases))
code = r'''
import Foundation
let input = try JSONDecoder().decode([[String]].self, from:FileHandle.standardInput.readDataToEndOfFile())
let locales = ["en_US", "zh_CN", "zh_TW"].map { Locale(identifier:$0) }
let names = input[0].map { code in locales.compactMap { $0.localizedString(forRegionCode:code) } }
let aliases = input[1].map { text in ["Traditional-Simplified", "Simplified-Traditional"].compactMap {
    text.applyingTransform(.init($0),reverse:false)
} }
FileHandle.standardOutput.write(try JSONEncoder().encode([names,aliases]))
'''
keys = [sorted(countries),sorted(han)]
translated = json.loads(subprocess.run(['swift','-e',code],input=json.dumps(keys).encode(),
                                       stdout=subprocess.PIPE,check=True).stdout)
regions,variants = [dict(zip(k,v)) for k,v in zip(keys,translated)]
cities = [[*row,sorted(names.union(*(variants.get(n,[]) for n in names)))] for *row,names in rows]
out=ROOT/"Resources/WorldCities.json.gz"
out.write_bytes(gzip.compress(json.dumps([regions,cities],ensure_ascii=False,separators=(',',':')).encode(),mtime=0))
print(f"{len(cities)} cities, {len(regions)} regions, {out.stat().st_size} bytes")
