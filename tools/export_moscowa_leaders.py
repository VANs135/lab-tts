"""从 titles/moscowa/units/units.csv 导出将领事实表（18.5 / 18.5.1 用）。

两个印面/专规事实：
1. artilleryMod＝印面"炮兵加成"，用于 18.5.1 的骰点修正；只转录，不推断。
2. 专规 5.3.8 / 5.4.11 列出的"具有特殊能力的炮兵将领"（炮兵军官）名单，
   用于 18.5 第 3 项的三堆叠合并。名单是专规原文，不在名单里的将领一律不是。
"""
from __future__ import annotations

import csv
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CSV_PATH = ROOT / "titles" / "moscowa" / "units" / "units.csv"
OUT_PATH = ROOT / "titles" / "moscowa" / "rules" / "leader_facts.lua"

# 专规 5.3.8（法军）/ 5.4.11（俄军）"指挥官特殊能力"里的炮兵军官原文。
SPECIAL_LEADERS = {
    "FR": ["拿破仑", "德鲁奥", "索尔比耶", "洛里斯东"],
    "RU": ["叶尔莫洛夫", "库泰索夫", "欧拉", "勒文施特恩"],
}


def lua_string(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main() -> int:
    rows = {}
    with CSV_PATH.open(encoding="utf-8-sig", newline="") as handle:
        for row in csv.DictReader(handle):
            if row.get("kind") != "将领":
                continue
            unit_id = (row.get("unitId") or "").strip()
            side = (row.get("side") or "").strip()
            name = (row.get("name") or "").strip()
            if not unit_id or side not in ("FR", "RU"):
                print(f"将领条目缺 unitId/阵营：{unit_id!r} / {side!r}", file=sys.stderr)
                return 2
            raw = (row.get("artilleryMod") or "").strip()
            bonus = None
            if raw not in ("", "-"):
                # 表内 "-" 是"无该修正"的记号（如朱诺三项修正全为 "-"），不是数值。
                try:
                    bonus = int(raw)
                except ValueError:
                    print(f"artilleryMod 不是整数：{unit_id} = {raw!r}", file=sys.stderr)
                    return 2
                if bonus <= 0:
                    print(f"artilleryMod 必须为正：{unit_id} = {bonus}", file=sys.stderr)
                    return 2
            rows[unit_id] = {"side": side, "name": name, "artillery_bonus": bonus}

    # 专规名单落位：按姓名关键字精确匹配到棋子；匹配不到的要显式记下来，不能静默丢掉。
    missing = []
    for side, names in SPECIAL_LEADERS.items():
        for name in names:
            hits = [uid for uid, item in rows.items()
                    if item["side"] == side and name in item["name"]]
            if len(hits) == 0:
                missing.append((side, name))
                continue
            if len(hits) > 1:
                print(f"专规名单“{name}”命中多个棋子：{hits}", file=sys.stderr)
                return 2
            rows[hits[0]]["special_artillery"] = True

    # 只输出“印面有炮兵加成”或“在专规特殊能力名单里”的将领。
    picked = [(uid, item) for uid, item in rows.items()
              if item["artillery_bonus"] is not None or item.get("special_artillery")]
    picked.sort(key=lambda pair: (pair[1]["side"], pair[0]))

    lines = [
        "-- 莫斯科瓦将领事实（18.5 炮兵将领合射 / 18.5.1 骰点修正）。",
        f"-- 由 tools/export_moscowa_leaders.py 从 {CSV_PATH.relative_to(ROOT).as_posix()} 生成，请勿手改。",
        "-- artillery_bonus：印面 artilleryMod 原值，仅转录；“-”是“无该修正”，不写该字段而不是记 0。",
        "-- special_artillery：专规 5.3.8（法）/ 5.4.11（俄）“炮兵军官”名单，用于 18.5 第 3 项。",
        "local M = {}",
        "",
        'M.SOURCE = "titles/moscowa/units/units.csv"',
        'M.SPECIAL_RULE = "5.3.8 / 5.4.11"',
        "",
        "M.leaders = {",
    ]
    for unit_id, item in picked:
        fields = [f"side = {lua_string(item['side'])}", f"name = {lua_string(item['name'])}"]
        if item["artillery_bonus"] is not None:
            fields.append(f"artillery_bonus = {item['artillery_bonus']}")
        if item.get("special_artillery"):
            fields.append("special_artillery = true")
        lines.append(f"    [{lua_string(unit_id)}] = {{ {', '.join(fields)} }},")
    lines += ["}", ""]
    if missing:
        lines.append("-- 专规名单里在本作棋子表中找不到的将领（剧本无该棋子，不是数据缺失）：")
        lines.append("M.SPECIAL_NOT_IN_UNITS = {")
        for side, name in missing:
            lines.append(f"    {{ side = {lua_string(side)}, name = {lua_string(name)} }},")
        lines.append("}")
    else:
        lines.append("M.SPECIAL_NOT_IN_UNITS = {}")
    lines += [
        "",
        "-- 依据单位 ID 取将领事实；未知 ID 返回 nil。",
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
        "-- 18.5 第 3 项：是否“具有特殊能力的炮兵将领”；只认专规名单。",
        "function M.specialArtilleryLeader(unitId)",
        "    local facts = M.byUnitId(unitId)",
        "    if not facts then",
        "        return nil, \"unknown_leader\"",
        "    end",
        "    if facts.special_artillery then",
        "        return true",
        "    end",
        "    return false",
        "end",
        "",
        "return M",
        "",
    ]
    OUT_PATH.write_text("\n".join(lines), encoding="utf-8", newline="\n")
    special = sum(1 for _, item in picked if item.get("special_artillery"))
    print(f"{OUT_PATH.relative_to(ROOT).as_posix()}: {len(picked)} 名将领，其中特殊能力炮兵将领 {special} 名"
          + (f"，名单未落位 {len(missing)} 名" if missing else ""))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())