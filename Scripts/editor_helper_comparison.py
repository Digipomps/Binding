"""Build the WP5 gallery from xcresulttool export attachments and G1-GUI PNGs."""
import argparse
import hashlib
import html
import json
from pathlib import Path
import re

SCENES = ("tom", "forslag", "sjekkfunn", "uten-modell")
NAME = re.compile(r"wp5-(380|360)-(tom|forslag|sjekkfunn|uten-modell)")


def entries(node):
    if isinstance(node, list):
        for element in node:
            yield from entries(element)
    if isinstance(node, dict):
        if "exportedFileName" in node:
            yield node
        else:
            for value in node.values():
                yield from entries(value)


def collect(folder):
    manifest = json.loads((folder / "manifest.json").read_text())
    images = {}
    for item in entries(manifest):
        match = NAME.search(" ".join(str(v) for v in item.values() if isinstance(v, str)))
        if not match:
            continue
        name = match.group() + ".png"
        data = (folder / Path(item["exportedFileName"]).name).read_bytes()
        if not data.startswith(b"\x89PNG\r\n\x1a\n") or name in images:
            raise ValueError(f"Invalid or duplicate snapshot {name}")
        images[name] = data
    return images


def render(pdd, sha, images):
    out = pdd / "handoff" / "modellhjelp-binding-r1"
    out.mkdir(parents=True, exist_ok=True)
    report = ["""<!doctype html><html lang="nb"><meta charset="utf-8">
<title>WP5 · Hjelper i Binding</title>
<style>body{font:16px system-ui;max-width:1500px;margin:auto;padding:24px;background:#eff3fa;color:#142441}
section{display:grid;grid-template-columns:minmax(0,2fr) minmax(300px,1fr);gap:20px}
figure{margin:0}img{width:100%;height:auto}figcaption{padding:10px 0}
h2{border-top:1px solid #b7c4d5;padding-top:20px}a{color:#184bb7}</style>
<h1>WP5 · Hjelper i Binding</h1>
<p>G1-GUI til venstre. SwiftUI-panelet med simulerte brosvar til høyre.
Begge bredder testes på macOS. 360 punkter er en breddeprøve uten iPhone-ramme.
Bare panelet er med i opptaket. Klikk på et bilde for originalstørrelse.</p>""",
              f"<p>Binding <code>{html.escape(sha)}</code> · {len(images)} av 8 opptak</p>"]
    hashes = {}
    for width in (380, 360):
        for scene in SCENES:
            reference = ("app" if width == 380 else "iphone") if scene == "forslag" else scene
            label = f"{scene.capitalize()} · {width} pt"
            name = f"wp5-{width}-{scene}.png"
            ref = f"hjelper-{reference}-v1.png"
            if not (pdd / "images" / ref).is_file():
                raise FileNotFoundError(ref)
            report.append(f'<h2>{label}</h2><section><figure><figcaption>G1-GUI · {reference}</figcaption>'
                          f'<a href="../../images/{ref}"><img src="../../images/{ref}" alt="Godkjent {reference}"></a></figure>')
            if name in images:
                (out / name).write_bytes(images[name])
                hashes[name] = hashlib.sha256(images[name]).hexdigest()
                report.append(f'<figure><figcaption>SwiftUI · {label}</figcaption>'
                              f'<a href="{name}"><img src="{name}" alt="{label}"></a></figure>')
            else:
                report.append("<p>Mangler XCTest-opptak.</p>")
            report.append("</section>")
    report.append("</html>")
    (out / "sammenligning.html").write_text("\n".join(report))
    (out / "sha256.json").write_text(json.dumps({"binding": sha, "png": hashes}, indent=2) + "\n")
    print(out / "sammenligning.html")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("pdd", type=Path)
    parser.add_argument("sha")
    parser.add_argument("--attachments", type=Path)
    args = parser.parse_args()
    images = collect(args.attachments) if args.attachments else {}
    render(args.pdd, args.sha, images)
    if args.attachments and len(images) != 8:
        raise SystemExit(f"WP5: {len(images)} of 8 snapshots exported")
