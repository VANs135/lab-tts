"""从 titles/moscowa/units/units.csv 导出将领事实表（18.5.1 用）。

只转录印面已核定的字段：kind=将领 且 artilleryMod 非空的条目。
artilleryMod 即印面"炮兵加成"，用于 18.5.1 的骰点修正；本脚本不做任何推断或补值。
"具有特殊能力的炮兵将领"名单专规未给出，脚本不生成该字段，运行期由 leader_facts 明确报缺。
"""
from __future__ import annotations

import csv
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CSV_PATH = ROOT / "titles" / "moscowa" / "units" / "units.csv"
OUT_PATH = ROOT / "titles" / "moscowa" / "rules" / "leader_facts.lua"


def lua_string(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main() -> int:
    rows = []
    with CSV_PATH.open(encoding="utf-8-sig", newline="") as handle:
        for row in csv.DictReader(handle):
            if row.get("kind") != "将领":
                continue
            raw = (row.get("artilleryMod") or "").strip()
            if raw in ("", "-"):
                # 表内 "-" 是"无该修正"的记号（如朱诺三项修正全为 "-"），不是数值。
                continue
            try:
                bonus = int(raw)
            except ValueError:
                print(f"artilleryMod 不是整数：{row.get('unitId')} = {raw!r}", file=sys.stderr)
                return 2
            if bonus <= 0:
                print(f"artilleryMod 必须为正：{row.get('unitId')} = {bonus}", file=sys.stderr)
                return 2
            side = (row.get("side") or "").strip()
            if side not in ("FR", "RU"):
                print(f"阵营不明：{row.get('unitId')} = {side!r}", file=sys.stderr)
                return 2
            rows.append((row["unitId"].strip(), side, (row.get("name") or "").strip(), bonus))

    rows.sort(key=lambda item: (item[1], item[0]))
    lines = [
        "-- 莫斯科瓦将领事实（18.5.1 炮兵将领协调射击）。",
        f"-- 由 tools/export_moscowa_leaders.py 从 {CSV_PATH.relative_to(ROOT).as_posix()} 生成，请勿手改。",
        "-- 只收录 kind=将领 且印面 artilleryMod 非空的条目；artillery_bonus 为印面原值。",
        "-- “具有特殊能力的炮兵将领”名单专规未给出，故本表不含该字段，运行期按缺失阻断（18.5 第 3 点）。",
        "local M = {}",
        "",
        'M.SOURCE = "titles/moscowa/units/units.csv"',
        "",
        "M.leaders = {",
    ]
    for unit_id, side, name, bonus in rows:
        lines.append(
            f"    [{lua_string(unit_id)}] = {{ side = {lua_string(side)}, name = {lua_string(name)}, artillery_bonus = {bonus} }},"
        )
    lines += [
        "}",
        "",
        "-- 依据单位 ID 取将领事实；未知 ID 或该将领没有炮兵加成时返回 nil。",
        "function M.byUnitId(unitId)",
        "    if type(unitId) ~= \"string\" then",
        "        return nil",
        "    end",
        "    return M.leaders[unitId]",
        "end",
        "",
        "-- 18.5.1 的骰点修正值；没有炮兵加成返回 nil，不当作 0。",
        "function M.artilleryBonus(unitId)",
        "    local facts = M.byUnitId(unitId)",
        "    return facts and facts.artillery_bonus or nil",
        "end",
        "",
        "-- 18.5 第 3 点要求“具有特殊能力的炮兵将领”，专规未指定名单：",
        "-- 一律按缺失返回，绝不由代码推断某位将领具有该能力。",
        "function M.specialArtilleryLeader(unitId)",
        "    local facts = M.byUnitId(unitId)",
        "    if not facts then",
        "        return nil, \"unknown_leader\"",
        "    end",
        "    return nil, \"title_special_artillery_leader_list_missing\"",
        "end",
        "",
        "return M",
        "",
    ]
    OUT_PATH.write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print(f"{OUT_PATH.relative_to(ROOT).as_posix()}: {len(rows)} 名将领")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())