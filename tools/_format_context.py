#!/usr/bin/env python3
"""Render smartThumb.inspect() output, and optionally save it as a test fixture.

Reads the JSON that `hs -c "hs.json.encode(smartThumb.inspect())"` prints on
stdin. The hs CLI returns Lua strings quoted, so unwrap one layer if present.
"""
import sys, json, argparse, pathlib

ap = argparse.ArgumentParser()
ap.add_argument("--root", required=True)
ap.add_argument("--raw", action="store_true")
ap.add_argument("--fixture")
ap.add_argument("--case")
ap.add_argument("--expect")
ap.add_argument("--rule")
a = ap.parse_args()

blob = sys.stdin.read().strip()
if not blob:
    sys.exit("no output from hs -- is Hammerspoon running with smart_thumb loaded?")
if blob.startswith('"'):
    blob = json.loads(blob)
try:
    data = json.loads(blob)
except Exception as e:
    sys.exit(f"could not parse hs output: {e}\n{blob[:400]}")

if a.raw:
    print(json.dumps(data, indent=2))
    sys.exit(0)

ctx = data.get("context") or {}
dec = data.get("decision") or {}
app = ctx.get("app") or {}
ax = ctx.get("ax") or {}
st = ctx.get("settings") or {}
prof = ctx.get("profile") or {}
clip = ctx.get("clipboard") or {}
g = ctx.get("gestures") or {}
h = ctx.get("history") or {}


def ms(v):
    return "-" if v is None else f"{v:.0f}ms"


flags = [k for k in ("noProbe", "spreadsheet", "axBlind", "browser", "pastePlain") if prof.get(k)]
print(f'app        {app.get("name")}  ({app.get("bundleID")})')
if app.get("title"):
    print(f'window     {app["title"]}')
print(f'profile    {", ".join(flags) if flags else "no special handling"}'
      + (f'   [{prof["titleRule"]}]' if prof.get("titleRule") else ""))
print(f'ax         ok={ax.get("ok")} role={ax.get("role")} subrole={ax.get("subrole")} '
      f'editable={ax.get("editable")} ({ax.get("editableSource")}) '
      f'selection={ax.get("selectionLength")} cells={ax.get("selectedCellCount")}')
if not ax.get("ok"):
    print(f'           reason: {ax.get("reason")}')
print(f'clipboard  empty={clip.get("empty")} types={",".join(clip.get("types") or [])}')
print(f'gestures   selection={ms(g.get("sinceSelectionMs"))} ({g.get("selectionKind")}) '
      f'click={ms(g.get("sinceClickMs"))} typing={ms(g.get("sinceTypingMs"))} '
      f'focus={ms(g.get("sinceFocusChangeMs"))}')
print(f'           clickAfterSelection={g.get("clickAfterSelection")} '
      f'typingAfterSelection={g.get("typingAfterSelection")}')
print(f'history    last={h.get("lastAction")} clipChanged={h.get("clipboardChangedSince")} '
      f'interacted={h.get("interactionSince")}')
print(f'settings   W={st.get("selectionWindowMs")}ms T={st.get("probeTimeoutMs")}ms '
      f'probe={st.get("probeAllowed")} spreadsheet={st.get("isSpreadsheet")}')
print(f'context built in {(ctx.get("buildMs") or 0):.1f}ms')
print()
print(f'DECISION   {str(dec.get("action","?")).upper()}  via {dec.get("rule")} '
      f'({dec.get("ruleName")}, confidence {dec.get("confidence")})')
print(f'           {dec.get("reason")}')
for t in dec.get("trace") or []:
    print(f'    {t.get("rule","?"):<4} {t.get("result",""):<9} {t.get("why") or ""}')

axd = data.get("axDetail") or {}
if axd and not axd.get("error"):
    extra = {k: v for k, v in axd.items() if k != "attributeNames" and v is not None}
    if extra:
        print("\nfocused element, in full:")
        for k in sorted(extra):
            print(f"    {k:<28} {extra[k]}")
    names = axd.get("attributeNames")
    if names:
        print(f'    {"(attributes it answers)":<28} {", ".join(sorted(names))}')

if a.fixture:
    if not a.case:
        sys.exit("--fixture needs --case")
    path = pathlib.Path(a.root) / "tests" / "fixtures" / f"{a.fixture}.json"
    doc = json.loads(path.read_text()) if path.exists() else {"cases": []}
    doc["_synthetic"] = False
    doc["_note"] = "captured live with tools/inspect_focus.sh"
    doc["app"] = {"bundleID": app.get("bundleID"), "name": app.get("name")}
    if app.get("title"):
        doc["title"] = app.get("title")
    doc.setdefault("cases", [])
    new = {
        "name": a.case,
        "expect": a.expect or dec.get("action"),
        "expectRule": a.rule or dec.get("rule"),
        "why": "captured live",
        "ax": {k: v for k, v in ax.items() if v is not None},
        "clipboard": {"empty": clip.get("empty"), "types": clip.get("types") or []},
        "gestures": {k: v for k, v in g.items() if v is not None},
        "history": {k: v for k, v in h.items() if v is not None},
    }
    doc["cases"] = [c for c in doc["cases"] if c.get("name") != a.case] + [new]
    path.write_text(json.dumps(doc, indent=2) + "\n")
    print(f'\nwrote case "{a.case}" to tests/fixtures/{a.fixture}.json '
          f'(expect {new["expect"]} via {new["expectRule"]})')
    if a.expect and a.expect != dec.get("action"):
        print(f'  NOTE: you said it should {a.expect}, but the ladder said '
              f'{dec.get("action")}. The test will fail until a rule changes -- '
              f'which is exactly the point.')
