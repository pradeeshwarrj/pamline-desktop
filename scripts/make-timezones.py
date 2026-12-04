"""
Write src/lib/timeZoneList.ts: the time zones the Project step suggests while you type.

    python scripts/make-timezones.py <zone.tab> <iso3166.tab> [<out.ts>]

Both tables come with the IANA time zone database (tzdata); the bundled engine has them in
runtime/.pixi/envs/default/share/zoneinfo/. zone.tab lists one entry per place that has its own clock
history (about 420 zones) with its country and, where a country has several zones, a short note
("Eastern (most areas)"). Names such as "Asia/Calcutta" that older software uses are not listed, but
pamline still accepts them when typed. Only the Python standard library is used.
"""
import sys
from pathlib import Path


def read_tab(path):
    rows = []
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            if line.startswith("#") or not line.strip():
                continue
            rows.append(line.rstrip("\n").split("\t"))
    return rows


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    countries = {code: name for code, name in (r[:2] for r in read_tab(argv[2]))}
    zones = []
    for r in read_tab(argv[1]):
        code, _coords, name = r[0], r[1], r[2]
        note = r[3] if len(r) > 3 else ""
        zones.append((name, countries.get(code, code), note))
    zones.sort()
    out = Path(argv[3]) if len(argv) > 3 else Path(__file__).resolve().parent.parent / "src" / "lib" / "timeZoneList.ts"
    q = lambda s: "'" + s.replace("\\", "\\\\").replace("'", "\\'") + "'"
    lines = [
        "/**",
        " * The time zones suggested on the Project step: [zone name, country, note]. The IANA time zone database,",
        " * one entry for each zone in its zone.tab. Made by scripts/make-timezones.py; do not edit by hand.",
        " */",
        "export const TIME_ZONES: readonly (readonly [string, string, string])[] = [",
    ]
    lines += [f"  [{q(n)}, {q(c)}, {q(note)}]," for n, c, note in zones]
    lines += ["];", ""]
    out.write_text("\n".join(lines), encoding="utf-8")
    print(f"{len(zones)} zones written to {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
