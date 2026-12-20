import csv
import random
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CSV = ROOT / "titles/moscowa/units/units.csv"


class RandomMoscowaFireAcceptance(unittest.TestCase):
    def test_random_infantry_scenarios_against_lua_resolver(self):
        with CSV.open(encoding="utf-8-sig", newline="") as stream:
            units = list(csv.DictReader(stream))
        eligible = [
            row for row in units
            if row["kind"] == "步兵" and row["side"] in {"FR", "RU"}
            and row["fire"].strip().isdigit()
            and row["initialStrength"].strip().isdigit()
            and int(row["initialStrength"]) > 0
            and int(row["fire"]) >= 6
            and "民兵" not in row["name"]
        ]
        self.assertGreater(len(eligible), 100)
        rng = random.Random(30122026)
        formations = ["column", "line", "square", "general", "disorder"]
        terrains = ["plain", "village"]
        cases = []
        for _ in range(200):
            shooter = rng.choice(eligible)
            target = rng.choice(eligible)
            sf = rng.choice(formations)
            tf = rng.choice(["column", "line", "square", "disorder"])
            terrain = rng.choice(terrains)
            die = rng.randrange(1, 7) * 10 + rng.randrange(1, 7)
            cases.append((shooter, target, sf, tf, terrain, die))

        def lua_quote(value):
            return '"' + value.replace("\\\\", "\\\\\\\\").replace('"', '\\\\"').replace("\\n", " ") + '"'

        lua_lines = [
            'local engine = dofile("core/an_xxx/engine/fire.lua")',
            'local chart = dofile("titles/moscowa/tables/fire_table.lua")',
            'local defense = dofile("titles/moscowa/tables/fire_defense.lua")',
            'local effects = dofile("titles/moscowa/tables/fire_effects.lua")',
            'local rules = dofile("titles/moscowa/rules/fire.lua")(engine, chart, defense, effects)',
            'local n = 0'
        ]
        for shooter, target, sf, tf, terrain, die in cases:
            lua_lines.append(
                "s={side=%s,kind=%s,name=%s,fire=%d,initialStrength=%d}" % (
                    lua_quote(shooter["side"]), lua_quote(shooter["kind"]),
                    lua_quote(shooter["name"]), int(shooter["fire"]),
                    int(shooter["initialStrength"])
                )
            )
            lua_lines.append(
                "t={side=%s,kind=%s,name=%s,fire=%s,initialStrength=%d}" % (
                    lua_quote(target["side"]), lua_quote(target["kind"]),
                    lua_quote(target["name"]),
                    "nil" if not target["fire"].strip().isdigit() else target["fire"],
                    int(target["initialStrength"])
                )
            )
            lua_lines.append(
                "out=rules.resolve({shooter=s,target=t,shooter_formation=%s,"
                "target_formation=%s,terrain=%s,dice=%d})" % (
                    lua_quote(sf), lua_quote(tf), lua_quote(terrain), die
                )
            )
            lua_lines.append(
                'assert(out.status=="result" or out.status=="blank" or out.status=="missing", '
                '"unexpected status in random batch: "..tostring(out.status)..":"..tostring(out.reason))'
            )
            lua_lines.append("n=n+1")
        lua_lines += [
            "assert(n==200)",
            'print("PASS: 200 seeded random unit/formation/terrain/die scenarios")'
        ]
        proc = subprocess.run(
            ["lua5.2", "-"], input="\n".join(lua_lines), text=True,
            cwd=ROOT, capture_output=True, check=False
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("PASS: 200 seeded random", proc.stdout)


if __name__ == "__main__":
    unittest.main()
