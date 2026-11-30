import re, json, sys
src = open("mainline/patches/0044-media-i2c-add-a-driver-for-the-Samsung-S5K3P8-image-.patch").read()
out = {}
for name, key in (("s5k3p8_a_global", "front"), ("s5k3p8_b_global", "rear")):
    m = re.search(r"static const struct s5k3p8_reg %s\[\] = \{(.*?)\n\+\};" % name, src, re.S)
    ents = [(int(a, 16), int(b, 16)) for a, b in re.findall(r"\{\s*(0x[0-9A-Fa-f]+),\s*(0x[0-9A-Fa-f]+)\s*\}", m.group(1))]
    page = addr = None; runs = []; other = []
    for reg, val in ents:
        if reg == 0x6028: page = val
        elif reg == 0x602A: addr = val; runs.append({"page": page, "addr": addr, "words": []})
        elif reg == 0x6F12:
            runs[-1]["words"].append(val)
        else: other.append((hex(reg), hex(val)))
    out[key] = {"runs": runs, "other": other, "total_entries": len(ents)}
    print(key, "entries", len(ents), "runs", len(runs), "words", sum(len(r["words"]) for r in runs), "pages", sorted({hex(r["page"]) for r in runs}), "other", other[:8])
json.dump(out, open(sys.argv[1], "w"))
