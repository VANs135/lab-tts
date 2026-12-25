# -*- coding: utf-8 -*-
"""把 OOB 的「营 → 师 → 军」归属派生成本作士气等级（通规 20.3）要用的两列：
unitId -> 士气轨上的编队名（corps）与该单位的营等值（beq）。

数据来源（都在 titles/<title>/units/ 下，随仓库入库）：
  归属派生.csv  unitId/side/kind/name/echelon/corps/corpsGroup/...
  编制树.csv    unitId/parentId/echelon  —— 用来数「团算子代表几个营」

口径：
  1. 只有步兵参与 20.3（骑兵与炮兵既不计入也不受影响，20.3 原文）。
  2. 编队名照图包士气轨（morale_track_*.json）的写法，法军近卫再细分
     Vielle Garde / Jeune Garde（图包营算子名可分：掷弹兵/猎兵＝老近卫，
     腾跃兵/狙击兵/燧发＝青年近卫，维斯瓦河营归青年近卫）。
  3. 营等值：营算子＝1；团算子＝该团下挂的营算子数；团下没挂营的（图包里
     整团一枚）＝1，并在 beqSource 标 degenerate，由面板提示玩家手调。
"""
import argparse
import collections
import csv
import os
import sys

CORPS_NAME = {
    "FR": {
        "I": "I Corps", "III": "III Corps", "IV": "IV Corps",
        "V": "V Corps", "VIII": "VIII Corps",
    },
    "RU": {
        "II": "II Corps", "III": "III Corps", "IV": "IV Corps", "V": "V Corps",
        "VI": "VI Corps", "VII": "VII Corps", "VIII": "VIII Corps",
        "MM": "Moscow Militia",
    },
}

GUARD_KEYS = ("近卫", "VG", "JG", "VL")


def guard_corps(name, corps):
    """法军近卫军细分：返回 Vielle Garde / Jeune Garde / None（说不清就不自动）。"""
    if corps in ("VL", "JG"):
        # 维斯瓦河军团与青年近卫的团/营同属青年近卫（轨表 Jeune Garde 20 营 = 14 + 6）。
        return "Jeune Garde"
    n = name or ""
    if ("燧发" in n) or ("腾跃" in n) or ("狙击" in n):
        return "Jeune Garde"
    if ("近卫掷弹兵团" in n) or ("近卫猎兵团" in n):
        return "Vielle Garde"
    return None


def track_corps(side, corps, name):
    if side == "FR":
        if corps in GUARD_KEYS:
            return guard_corps(name, corps)
        return CORPS_NAME["FR"].get(corps)
    if side == "RU":
        return CORPS_NAME["RU"].get(corps)
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--title", default="moscowa")
    ap.add_argument("--check", action="store_true", help="只核对，不写文件")
    args = ap.parse_args()

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    units_dir = os.path.join(root, "titles", args.title, "units")
    derived_path = os.path.join(units_dir, "归属派生.csv")
    tree_path = os.path.join(units_dir, "编制树.csv")
    out_path = os.path.join(units_dir, "corps_equiv.csv")
    for p in (derived_path, tree_path):
        if not os.path.exists(p):
            sys.exit("缺少数据源：" + p)

    tree = list(csv.DictReader(open(tree_path, encoding="utf-8-sig")))
    child_count = collections.Counter(
        r["parentId"] for r in tree if r["echelon"] == "营" and r["parentId"]
    )
    by_id = {r["unitId"]: r for r in tree}

    rows = list(csv.DictReader(open(derived_path, encoding="utf-8-sig")))
    out = []
    for r in rows:
        unit_id = r["unitId"]
        side, kind, name = r["side"], r["kind"], r["name"]
        echelon, corps = r["echelon"], (r["corps"] or "")
        beq, source = 0, ""
        if kind == "步兵":
            if echelon == "营":
                beq, source = 1, "battalion"
            elif echelon == "团":
                n = child_count.get(unit_id, 0)
                if n:
                    beq, source = n, "regiment_children"
                else:
                    beq, source = 1, "degenerate"
        track = track_corps(side, corps, name) if beq else None
        # 编制树里的 corps 可能只在上级（团）上写，营要向上继承一次再判。
        if beq and not track:
            pid = (by_id.get(unit_id) or {}).get("parentId") or ""
            parent = by_id.get(pid) or {}
            p_corps = parent.get("corps") or ""
            if p_corps and p_corps != corps:
                track = track_corps(side, p_corps, parent.get("name") or name)
                if track:
                    corps = p_corps
        out.append({
            "unitId": unit_id, "side": side, "kind": kind, "echelon": echelon,
            "corps": track or "", "unitCorps": corps,
            "beq": beq, "beqSource": source,
            "participates": "1" if (beq and track) else "",
        })

    bt = collections.Counter()
    reg = collections.Counter()
    for r in out:
        if r["participates"]:
            bucket = bt if r["echelon"] == "营" else reg
            bucket[(r["side"], r["corps"])] += r["beq"]
    print("参与 20.3 的编队（营算子数与团算子营等值分开列，团与营 12.1 择一，不相加）：")
    for k in sorted(set(bt) | set(reg)):
        print("   %s %-14s 营算子 %3d ｜ 团算子营等值 %3d"
              % (k[0], k[1], bt.get(k, 0), reg.get(k, 0)))
    print("   步兵单位合计", sum(1 for r in out if r["participates"]))
    print("   团代营（degenerate）步兵单位：",
          sum(1 for r in out if r["beqSource"] == "degenerate"))
    unclassified = [r for r in out
                    if r["kind"] == "步兵" and r["beq"] and not r["corps"]]
    print("  有步兵但归不到士气轨编队的：", len(unclassified))
    for r in unclassified[:10]:
        print("    ", r["unitId"], r["unitCorps"], r["echelon"], r["beq"])

    if args.check:
        return
    with open(out_path, "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(
            f, fieldnames=["unitId", "side", "kind", "echelon", "corps",
                           "unitCorps", "beq", "beqSource", "participates"])
        w.writeheader()
        w.writerows(out)
    print("写出", out_path)


if __name__ == "__main__":
    main()