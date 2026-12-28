#!/usr/bin/env python3
"""Refresh Sources/SearSwiftXNGKit/Assets/ from a SearXNG checkout: import_upstream.py <searxng-dir>

Everything written here is taken from SearXNG (AGPL-3.0-or-later).
"""
import ast, json, pathlib, re, shutil, subprocess, sys

src = pathlib.Path(sys.argv[1]) / "searx"
out = pathlib.Path(__file__).resolve().parent.parent / "Sources/SearSwiftXNGKit/Assets"
data = src / "data"
load = lambda name: json.loads((data / name).read_text("utf-8"))


def dump(name, value):
    (out / name).write_text(json.dumps(value, ensure_ascii=False, separators=(",", ":")), "utf-8")


def english(value):
    return value if isinstance(value, str) else value.get("en")


# the readable source of the minified JavaScript and CSS is in client/simple of this commit
commit = subprocess.check_output(["git", "-C", str(src), "log", "-1", "--format=%H %cs"], text=True).strip()
(out / "UPSTREAM.txt").write_text(f"https://github.com/searxng/searxng/tree/{commit}\n")

# theme: CSS, JS and images, without source maps and the right-to-left variant
theme = out / "static/themes/simple"
shutil.rmtree(out / "static", ignore_errors=True)
shutil.copytree(src / "static/themes/simple", theme, ignore=shutil.ignore_patterns("*.map", "*-rtl*", "*rss*"))
shutil.copy(src / "templates/simple/searxng-wordmark.min.svg", out / "wordmark.svg")
shutil.copy(src.parent / "LICENSE", out.parents[2] / "LICENSE")

icons = (src / "templates/simple/icons.html").read_text("utf-8")
dump("icons.json", dict(re.findall(r"^\s*'([\w-]+)' ?: ?'(<svg.*?</svg>)'", icons, re.M)))

module = ast.parse((src / "sxng_locales.py").read_text("utf-8")).body
dump("locales.json", next(ast.literal_eval(n.value) for n in module if isinstance(n, ast.Assign) and n.targets[0].id == "sxng_locales"))

shutil.copy(data / "external_bangs.json", out)

traits = load("engine_traits.json")
used = ["duckduckgo", "startpage", "bing", "wikipedia", "dailymotion", "sepiasearch"]
keep = ("all_locale", "languages", "regions", "custom")
dump("traits.json", {name: {k: traits[name][k] for k in keep} for name in used})

currencies = load("currencies.json")
dump("currencies.json", {
    # Wikidata is open to everyone: somebody has entered an account number as the name of a currency
    "names": {k: v if isinstance(v, str) else v[-1] for k, v in currencies["names"].items() if sum(c.isdigit() for c in k) < 10},
    "iso4217": {k: v.get("en", k) for k, v in currencies["iso4217"].items()},
})

dump("wikidata_labels.json", {k: english(v) for k, v in load("wikidata_properties.json").items() if english(v)})
dump("wikidata_units.json", [
    [u["symbol"], u["si_name"], u["to_si_factor"]]
    for u in load("wikidata_units.json").values() if u["to_si_factor"] and u["symbol"]
])
dump("osm_labels.json", {k: english(v) for k, v in load("osm_keys_tags.json")["keys"].items() if isinstance(v, dict) and english(v)})
descriptions = load("engine_descriptions.json")


def describe(value):
    if isinstance(value, list) and value[1] == "ref":
        name, lang = value[0].split(":")
        value = descriptions[lang][name]
    return [value, "wikipedia"] if isinstance(value, str) else value


dump("engine_descriptions.json", {k: describe(v) for k, v in descriptions["en"].items()})
