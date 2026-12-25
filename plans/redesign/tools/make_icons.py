import re, sys, os, json
md, out, ref = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(md).read()
blocks = re.split(r'^## ', text, flags=re.M)[1:]
os.makedirs(out, exist_ok=True)
json.dump({"info": {"author": "xcode", "version": 1}, "properties": {"provides-namespace": True}}, open(os.path.join(out, "Contents.json"), "w"), indent=2)
mismatch = 0; count = 0
for b in blocks:
    name = b.split('\n', 1)[0].strip()
    for weight in ("regular", "bold", "fill"):
        m = re.search(r'^' + weight + r': `(.*?)`$', b, flags=re.M)
        assert m, (name, weight)
        paths = re.findall(r'<path d="([^"]+)"', m.group(1))
        assert paths, (name, weight)
        asset = name if weight == "regular" else f"{name}-{weight}"
        svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" fill="currentColor">' + ''.join(f'<path d="{d}"/>' for d in paths) + '</svg>'
        d = os.path.join(out, asset + ".imageset"); os.makedirs(d, exist_ok=True)
        open(os.path.join(d, asset + ".svg"), "w").write(svg)
        json.dump({"images": [{"filename": asset + ".svg", "idiom": "universal"}], "info": {"author": "xcode", "version": 1},
                   "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"}},
                  open(os.path.join(d, "Contents.json"), "w"), indent=2)
        count += 1
        rf = os.path.join(ref, asset + ".imageset", asset + ".svg")
        if not os.path.exists(rf) or re.findall(r'd="([^"]+)"', open(rf).read()) != paths:
            mismatch += 1; print("differs from Phosphor original:", asset)
print(count, "assets,", mismatch, "differ")
