# recolor.py lines OUT COLOUR WIDTH SVG...   line icons in the scheme's text colour
# recolor.py tones DIR TONE...               every fixed colour of the icons in DIR to
#                                            the nearest tone by lightness, darkest first
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

# The names are the ones Breeze uses.
NAMES = {"black": (0, 0, 0), "white": (255, 255, 255), "silver": (192, 192, 192), "yellow": (255, 255, 0)}
COLOUR = re.compile(
    r"#(?:[0-9a-f]{8}|[0-9a-f]{6}|[0-9a-f]{3})\b|rgb\([^)]*\)"
    rf"|(?<=[\":\s])(?:{'|'.join(NAMES)})(?=[\";\s}}])", re.I)
# What KDE repaints by itself, references that only look like colours, and masks,
# where the lightness is the opacity.
KEEP = re.compile(
    r"\.ColorScheme-\w+\s*\{[^}]*\}|url\(#[^)]*\)|href=\"#[^\"]*\"|\bid=\"[^\"]*\""
    r"|<mask\b.*?</mask>", re.S)


def lines(svg, colour, width):
    # Qt resolves currentColor only on an element that carries the class itself, with
    # the paint written on it: rules of the file's own classes move to each element.
    ET.register_namespace("", "http://www.w3.org/2000/svg")
    root = ET.fromstring(svg)
    css = "".join(e.text or "" for e in root.iter() if e.tag.endswith("}style"))
    rules = {}
    for names, body in re.findall(r"([^{}]+)\{([^}]*)\}", css):
        for name in names.split(","):
            rules[name.strip()] = rules.get(name.strip(), "") + body + ";"
    for parent in list(root.iter()):
        for child in [c for c in parent if c.tag.endswith("}style")]:
            parent.remove(child)
    for e in root.iter():
        paint = {k: e.attrib.pop(k) for k in ("fill", "stroke", "stroke-width") if k in e.attrib}
        body = "".join(rules.get("." + c, "") for c in e.get("class", "").split()) + e.attrib.pop("style", "")
        paint.update((k.strip(), v.strip()) for k, v in (d.split(":", 1) for d in body.split(";") if ":" in d))
        for k in ("fill", "stroke"):
            if paint.get(k, "none") != "none":
                paint[k] = "currentColor"
        if "stroke" in paint or "stroke-width" in paint:
            paint["stroke-width"] = width
        e.set("class", "ColorScheme-Text")
        if paint:
            e.set("style", ";".join(f"{k}:{v}" for k, v in paint.items()))
    style = ET.Element("{http://www.w3.org/2000/svg}style", id="current-color-scheme", type="text/css")
    style.text = f".ColorScheme-Text{{color:{colour};}}"
    root.insert(0, style)
    return ET.tostring(root, encoding="unicode")


def tone(colour, tones):
    alpha = ""
    if colour[0] == "#":
        digits = colour[1:] if len(colour) > 4 else "".join(c * 2 for c in colour[1:])
        rgb, alpha = [int(digits[i:i + 2], 16) for i in (0, 2, 4)], digits[6:]
    elif colour[:4].lower() == "rgb(":
        rgb = [float(v[:-1]) * 2.55 if v.endswith("%") else float(v) for v in re.split(r"[\s,]+", colour[4:-1].strip())]
    else:
        rgb = NAMES[colour.lower()]
    lightness = (0.299 * rgb[0] + 0.587 * rgb[1] + 0.114 * rgb[2]) / 256
    return tones[int(lightness * len(tones))] + alpha


def toned(svg, tones):
    out, end = [], 0
    for keep in [*KEEP.finditer(svg), None]:
        start = keep.start() if keep else len(svg)
        out.append(COLOUR.sub(lambda m: tone(m[0], tones), svg[end:start]))
        if keep:
            out.append(keep[0])
            end = keep.end()
    return "".join(out)


def check():
    tones = ["#111111", "#222222", "#333333", "#444444"]
    svg = '<g id="abc"/>.ColorScheme-Text{color:#ffffff;}<use href="#fff"/><path fill="#fff" stroke="#3daee9"/><path fill="url(#aaa)" stroke="#000000"/>'
    assert toned(svg, tones) == '<g id="abc"/>.ColorScheme-Text{color:#ffffff;}<use href="#fff"/><path fill="#444444" stroke="#333333"/><path fill="url(#aaa)" stroke="#111111"/>'
    svg = '<mask><path fill="#fff"/></mask><path fill="white" style="fill:rgb(0%,0%,0%);stroke:#ffffff80"/>'
    assert toned(svg, tones) == '<mask><path fill="#fff"/></mask><path fill="#444444" style="fill:#111111;stroke:#44444480"/>'
    line = lines('<svg xmlns="http://www.w3.org/2000/svg"><defs><style>.a,.b{fill:none;stroke:#fff}.b{stroke-width:2px}</style></defs><path class="b" d="M0 0"/><path fill="#000" d="M1 1"/></svg>', "#abcdef", "3")
    assert '<path class="ColorScheme-Text" d="M0 0" style="fill:none;stroke:currentColor;stroke-width:3" />' in line, line
    assert '<path d="M1 1" class="ColorScheme-Text" style="fill:currentColor" />' in line, line
    assert "#abcdef" in line and "#fff" not in line


if __name__ == "__main__":
    check()
    mode, target, *args = sys.argv[1:]
    if mode == "lines":
        colour, width, *svgs = args
        for path in map(pathlib.Path, svgs):
            (pathlib.Path(target) / path.name).write_text(lines(path.read_text(), colour, width))
    else:
        for path in pathlib.Path(target).glob("*.svg"):
            if not path.is_symlink():
                old = path.read_text(errors="surrogateescape")
                new = toned(old, args)
                if new != old:
                    path.write_text(new, errors="surrogateescape")
