# -*- coding: utf-8 -*-
"""派生出射击节（15.5）与规则引擎要用的单位规则初值表 unit_rules.csv。

数据来源（均在仓库内）：
  titles/<title>/units/units.csv          兵种/名称/初始兵力/印刷射击值/射程
  titles/<title>/units/编制树.csv          单位层级（营/团/连/中队/单枚）
  tables/db/moscowa.fire_effect.json      核对过的射击效果表（15.5）

输出列：
  unitId,side,kind,echelon,nationality,old_guard,base,printed_fire,fire_group,fire_class

口径（全部按规则原文/表内原文，不按运行时名字猜）：
  1. base = 印刷初始兵力 initialStrength；printed_fire = 印刷射击值 fire（步兵）。
  2. echelon：营→battalion、团→regiment、连→company（炮兵→battery）、中队→squadron；
     单枚：步兵兵力>1 为 battalion（整合掷弹兵营）、兵力 1 为 company；
     其余单枚/特殊编制树没给层级，留空由规则层显式报缺。
  3. nationality：阵营造册的 FR/RU 两方（与既有测试一致）。
  4. old_guard：专规 6.2 明列的 10 个营（第 1/2/3 近卫掷弹兵团 2 营 + 第 1/2
     近卫猎兵团 2 营；第 3 近卫掷弹兵团在 OOB 里写作「第 3 荷兰近卫掷弹兵团」）。
  5. fire_group/fire_class：照 moscowa.fire_effect.json 的行原文填写（逐行校验必须
     能在表里找到）。分类按 OOB 单位名称里的兵种全称判定：
       - 工兵：表里只有「法国 / 线列步兵、工兵」一行提到工兵，故各国工兵统一归该行
         （该行与法国盟友第 3 行的横队/纵队/方阵/散兵四个格完全同效）。
       - 意大利近卫师：近卫掷弹兵团/近卫卡宾枪兵团/海军陆战队 → 意近掷弹兵/意近宪兵/
         意近陆战队行；轻装掷弹兵团/轻装卡宾枪兵团 → 意近轻步兵行；近卫候补步兵团 →
         意近后备（GR Coscritti）行。
       - 威斯特法伦线列步兵团：表里未单列；其效果与法国盟友第 3 行（波兰/巴登/葡萄牙
         线列步兵，x3/印刷值/方阵 x3/散兵 NP）同效，归该行并在 docs 登记。
       - 俄军：整合掷弹兵营（含禁卫师/掷弹兵师的整合营）按名称归「掷弹兵」；
         「近卫掷弹兵团」（第 3 军，实为陆军近卫掷弹兵团）归「掷弹兵」；
         禁卫四团为「近卫兵」，禁卫猎兵团/禁卫芬兰猎兵团为「近卫猎兵」。
"""
import argparse
import collections
import csv
import json
import os
import sys

# 射击效果表行原文（从 fire_effect.json 读取并校验，不手写错字）
ROW_FR_LINE = ("法国", "线列步兵、工兵")
ROW_FR_LIGHT = ("法国", "轻步兵")
ROW_FR_GUARD_GREN = ("法国", "近卫掷弹兵")
ROW_FR_GUARD_CHASSEUR = ("法国", "近卫猎兵")
ROW_FR_GUARD_YOUNG = ("法国", "近卫腾跃兵、狙击兵、燧发枪兵")
ROW_ALLY_GUARD = ("法国盟友", "维斯瓦河军团、意近掷弹兵、意近宪兵、意近陆战队、威斯特伐利亚近卫、符腾堡线列步兵")
ROW_ALLY_GUARD_LIGHT = ("法国盟友", "意近轻步兵、符腾堡轻步兵、威斯特伐利亚近卫猎兵、威斯特伐利亚卡宾枪兵")
ROW_ALLY_LINE = ("法国盟友", "意近后备（GR Coscritti）、约瑟夫·拿破仑团、波兰线列步兵、巴登大公国部队、葡萄牙部队")
ROW_ALLY_LIGHT = ("法国盟友", "威斯特伐利亚轻步兵、克罗地亚部队")
ROW_RU_MUSKET = ("俄国", "火枪兵")
ROW_RU_GREN = ("俄国", "掷弹兵")
ROW_RU_JAGER = ("俄国", "猎兵")
ROW_RU_GUARD = ("俄国", "近卫兵")
ROW_RU_GUARD_JAGER = ("俄国", "近卫猎兵")
ROW_RU_MILITIA = ("俄国", "民兵")

ALL_ROWS = [
    ROW_FR_LINE, ROW_FR_LIGHT, ROW_FR_GUARD_GREN, ROW_FR_GUARD_CHASSEUR, ROW_FR_GUARD_YOUNG,
    ROW_ALLY_GUARD, ROW_ALLY_GUARD_LIGHT, ROW_ALLY_LINE, ROW_ALLY_LIGHT,
    ROW_RU_MUSKET, ROW_RU_GREN, ROW_RU_JAGER, ROW_RU_GUARD, ROW_RU_GUARD_JAGER, ROW_RU_MILITIA,
]

# 专规 6.2 老近卫军：十个营（按 units.csv 里的名称）
OLD_GUARD_NAMES = {
    "第 1 近卫掷弹兵团1营", "第 1 近卫掷弹兵团2营",
    "第 2 近卫掷弹兵团1营", "第 2 近卫掷弹兵团2营",
    "第 3 荷兰近卫掷弹兵团1营", "第 3 荷兰近卫掷弹兵团2营",
    "第 1 近卫猎兵团1营", "第 1 近卫猎兵团2营",
    "第 2 近卫猎兵团1营", "第 2 近卫猎兵团2营",
}

# 意大利近卫师（IV 军）单枚/团级全称 -> 表行
ITALIAN_GUARD_ROWS = {
    "近卫掷弹兵团": ROW_ALLY_GUARD,
    "近卫卡宾枪兵团": ROW_ALLY_GUARD,
    "意大利近卫海军陆战队": ROW_ALLY_GUARD,
    "轻装掷弹兵团": ROW_ALLY_GUARD_LIGHT,
    "轻装卡宾枪兵团": ROW_ALLY_GUARD_LIGHT,
}


def classify_fire(side, name):
    """返回 (fire_group, fire_class) 的 (行组, 行名) 元组；无法分类返回 None。"""
    n = name or ""
    if side == "FR":
        if "工兵" in n:
            return ROW_FR_LINE
        if n in ITALIAN_GUARD_ROWS:
            return ITALIAN_GUARD_ROWS[n]
        if "维斯瓦河团" in n:
            return ROW_ALLY_GUARD
        if "近卫候补步兵团" in n:
            return ROW_ALLY_LINE
        if n.startswith("波兰") and "线列步兵团" in n:
            return ROW_ALLY_LINE
        if "巴登" in n:
            return ROW_ALLY_LINE
        if n.startswith("威斯特法伦"):
            if "近卫掷弹兵" in n:
                return ROW_ALLY_GUARD
            if "近卫猎兵" in n or "卡宾枪猎兵" in n:
                return ROW_ALLY_GUARD_LIGHT
            if "轻步兵" in n:
                return ROW_ALLY_LIGHT
            if "步兵团" in n:
                return ROW_ALLY_LINE
            return None
        if "符腾堡" in n:
            if "Komb. Lei." in n:
                return ROW_ALLY_GUARD_LIGHT
            if "Kombiniert" in n:
                return ROW_ALLY_GUARD
            return None
        if "克罗地亚" in n:
            return ROW_ALLY_LIGHT
        if "约瑟夫·拿破仑团" in n or "葡萄牙军团" in n:
            return ROW_ALLY_LINE
        if "近卫掷弹兵团" in n:
            return ROW_FR_GUARD_GREN
        if "近卫猎兵团" in n:
            return ROW_FR_GUARD_CHASSEUR
        if any(k in n for k in ("近卫腾跃兵团", "近卫狙击兵团", "燧发掷弹兵团", "燧发猎兵团")):
            return ROW_FR_GUARD_YOUNG
        if "轻步兵团" in n:
            return ROW_FR_LIGHT
        if "线列步兵团" in n:
            return ROW_FR_LINE
        return None
    if side == "RU":
        if "民兵" in n:
            return ROW_RU_MILITIA
        if "禁卫芬兰猎兵团" in n or "禁卫猎兵团" in n:
            return ROW_RU_GUARD_JAGER
        if n.startswith("禁卫"):
            return ROW_RU_GUARD
        if "猎兵团" in n:
            return ROW_RU_JAGER
        if "掷弹兵" in n:
            return ROW_RU_GREN
        if "步兵团" in n or "色楞金斯克团" in n:
            return ROW_RU_MUSKET
        return None
    return None


def derive_echelon(kind, raw_echelon, strength):
    raw = (raw_echelon or "").strip()
    if raw == "营":
        return "battalion"
    if raw == "团":
        return "regiment"
    if raw == "连":
        return "battery" if kind == "炮兵" else "company"
    if raw == "中队":
        return "squadron"
    if raw == "单枚":
        if kind == "步兵":
            return "battalion" if strength > 1 else "company"
        return ""
    return ""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--title", default="moscowa")
    ap.add_argument("--check", action="store_true", help="只核对，不写文件")
    args = ap.parse_args()

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    units_dir = os.path.join(root, "titles", args.title, "units")
    units_path = os.path.join(units_dir, "units.csv")
    tree_path = os.path.join(units_dir, "编制树.csv")
    table_path = os.path.join(root, "tables", "db", "moscowa.fire_effect.json")
    out_path = os.path.join(units_dir, "unit_rules.csv")
    for p in (units_path, tree_path, table_path):
        if not os.path.exists(p):
            sys.exit("缺少数据源：" + p)

    table = json.load(open(table_path, encoding="utf-8"))
    rows_in_table = {(r.get("group"), r.get("unit")) for r in table.get("rows", [])}
    for row in ALL_ROWS:
        if row not in rows_in_table:
            sys.exit("射击效果表里找不到行：%r" % (row,))

    tree = {}
    with open(tree_path, encoding="utf-8-sig", newline="") as fh:
        for r in csv.DictReader(fh):
            uid = (r.get("unitId") or "").strip()
            if uid:
                tree[uid] = r

    out = []
    unresolved = []
    with open(units_path, encoding="utf-8-sig", newline="") as fh:
        for r in csv.DictReader(fh):
            uid = (r.get("unitId") or "").strip()
            if not uid:
                continue
            try:
                strength = int(float((r.get("initialStrength") or "0").strip() or 0))
            except ValueError:
                continue
            if strength <= 0:
                continue
            side = (r.get("side") or "").strip()
            kind = (r.get("kind") or "").strip()
            name = (r.get("name") or "").strip()
            t = tree.get(uid, {})
            echelon = derive_echelon(kind, t.get("echelon"), strength)
            fire = None
            if kind == "步兵":
                try:
                    fire = int(float((r.get("fire") or "0").strip() or 0))
                except ValueError:
                    fire = 0
                if fire <= 0:
                    fire = None
                row = classify_fire(side, name)
                if row is None:
                    unresolved.append((uid, side, name))
                    fg, fc = "", ""
                else:
                    fg, fc = row
            else:
                fg, fc = "", ""
            old_guard = "1" if (kind == "步兵" and name in OLD_GUARD_NAMES and (t.get("echelon") == "营")) else "0"
            out.append({
                "unitId": uid,
                "side": side,
                "kind": kind,
                "echelon": echelon,
                "nationality": side,
                "old_guard": old_guard,
                "base": strength,
                "printed_fire": "" if fire is None else fire,
                "fire_group": fg,
                "fire_class": fc,
            })

    if unresolved:
        print("有 %d 个步兵单位无法按名称归入射击效果表：" % len(unresolved))
        for uid, side, name in unresolved:
            print("  %s %s %s" % (uid, side, name))
        sys.exit(1)

    old_guard_hits = [r["unitId"] for r in out if r["old_guard"] == "1"]
    if len(old_guard_hits) != 10:
        sys.exit("老近卫军应为 6.2 的 10 个营，实际 %d 个：%r" % (len(old_guard_hits), old_guard_hits))

    fields = ["unitId", "side", "kind", "echelon", "nationality", "old_guard",
              "base", "printed_fire", "fire_group", "fire_class"]
    headings = ["unitId", "side", "kind", "echelon", "nationality", "old_guard",
                "base", "printed_fire", "fire_group", "fire_class"]
    lines = [",".join(headings)]
    for row in out:
        lines.append(",".join('"%s"' % str(row[f]).replace('"', '""') if "," in str(row[f]) or '"' in str(row[f]) else str(row[f]) for f in fields))
    text = "\n".join(lines) + "\n"

    if args.check:
        current = open(out_path, encoding="utf-8").read() if os.path.exists(out_path) else ""
        if current != text:
            sys.exit("unit_rules.csv 与派生结果不一致，请重新运行 derive_unit_rules.py")
    else:
        with open(out_path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text)

    by_kind = collections.Counter((r["kind"], r["echelon"]) for r in out)
    by_row = collections.Counter((r["fire_group"], r["fire_class"]) for r in out if r["fire_group"])
    print("写出 %d 个单位（%s）" % (len(out), out_path if not args.check else "check ok"))
    print("兵种/层级：", dict(by_kind))
    for (g, c), n in sorted(by_row.items()):
        print("  %2d  %s | %s" % (n, g, c))


if __name__ == "__main__":
    main()