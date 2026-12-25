# -*- coding: utf-8 -*-
"""Build the table database from the table files found in the
La Bataille de la Moscowa TTS workshop package (WorkshopID 3597387521).

Sources are original scans/images kept locally under private/ (not committed):
  * d_BC9F34.pdf  — Chinese 4-page auxiliary chart card (辅助表卡)
  * MK-139..150   — Chinese/English counter-sheet chart tiles (30年规则 / 30 Years Rules)
  * x_4896CCD0 / x_2C808327 — French / Russian Morale Level Tracks

Outputs:
  * db/<table_id>.json  — one file per table (strict, explicit kinds)
  * index.json          — index of every table with provenance
  * tables.sqlite       — generic queryable copy

All values were transcribed from the scanned/original cards found in the mod
package and have been proofread against those cards (2026-12-22); status is
"proofread". The JSON/SQLite outputs in this directory are committed text
data; raw scans/images are not.
"""
import json
import os
import sqlite3

from review_overrides import apply_reviews

HERE = os.path.dirname(os.path.abspath(__file__))
DB_DIR = os.path.join(HERE, "db")
RAW = os.path.join(HERE, "raw")
os.makedirs(DB_DIR, exist_ok=True)

EDITION_CARD = "30年规则（Réglement des Marie-Louise）· 莫斯科瓦中文图包辅助表卡"
EDITION_30 = "30年规则（Réglement des Marie-Louise）· 中文战斗结算表"
EDITION_EN = "30年规则（Réglement des Marie-Louise）· 英文原版表卡"
EDITION_MOD = "莫斯科瓦（La Bataille de la Moscowa）· 图包内游戏配件"
STATUS = "proofread"

TABLES = []


def src(raw_file, page=None, card=None, rules=None, marker=None, note=None):
    out = {"raw": f"raw/{raw_file}"}
    if page is not None:
        out["page"] = page
    if card:
        out["card"] = card
    if marker:
        out["marker"] = marker
    if rules:
        out["rules"] = rules
    if note:
        out["note"] = note
    return out


def add(table_id, title, kind, source, rows, columns=None, title_en=None,
        edition="", notes=None, footnotes=None, extra=None):
    table = {
        "id": table_id,
        "title": title,
        "title_en": title_en or "",
        "edition": edition,
        "kind": kind,
        "status": STATUS,
        "source": source,
    }
    if columns is not None:
        table["columns"] = columns
    table["rows"] = rows
    if footnotes:
        table["footnotes"] = footnotes
    if notes:
        table["notes"] = notes
    if extra:
        table.update(extra)
    TABLES.append(table)


# ---------------------------------------------------------------------------
# 1. 辅助表卡 Page 1 of 4（中文 PDF）
# ---------------------------------------------------------------------------
add(
    "moscowa.fire_effect", "射击效果表", "matrix",
    src("d_BC9F34.pdf", 1, "辅助表卡 Page 1 of 4", ["15.0", "12.4", "12.6", "12.9", "12.10"]),
    columns=["横队", "纵队", "方阵", "通用阵型", "散兵状态"],
    title_en="Fire Effect Chart",
    edition=EDITION_CARD,
    rows=[
        {"group": "法国", "unit": "线列步兵、工兵", "cells": {"横队": "x3", "纵队": "印刷值", "方阵": "x3", "通用阵型": "印刷值", "散兵状态": "NP"}},
        {"group": "法国", "unit": "轻步兵", "cells": {"横队": "x3", "纵队": "印刷值", "方阵": "x3", "通用阵型": "印刷值", "散兵状态": "x3"}},
        {"group": "法国", "unit": "近卫掷弹兵", "cells": {"横队": "x5", "纵队": "印刷值", "方阵": "x5", "通用阵型": "印刷值", "散兵状态": "NP"}},
        {"group": "法国", "unit": "近卫猎兵", "cells": {"横队": "x5", "纵队": "印刷值", "方阵": "x5", "通用阵型": "印刷值", "散兵状态": "x5"}},
        {"group": "法国", "unit": "近卫腾跃兵、狙击兵、燧发枪兵", "cells": {"横队": "x4", "纵队": "印刷值", "方阵": "x4", "通用阵型": "印刷值", "散兵状态": "x4"}},
        {"group": "法国盟友", "unit": "维斯瓦河军团、意近掷弹兵、意近宪兵、意近陆战队、威斯特伐利亚近卫、符腾堡线列步兵", "cells": {"横队": "x4", "纵队": "印刷值", "方阵": "x4", "通用阵型": "印刷值", "散兵状态": "NP"}},
        {"group": "法国盟友", "unit": "意近轻步兵、符腾堡轻步兵、威斯特伐利亚近卫猎兵、威斯特伐利亚卡宾枪兵", "cells": {"横队": "x4", "纵队": "印刷值", "方阵": "x4", "通用阵型": "印刷值", "散兵状态": "x3"}},
        {"group": "法国盟友", "unit": "意近后备（GR Coscritti）、约瑟夫·拿破仑团、波兰线列步兵、巴登大公国部队、葡萄牙部队", "cells": {"横队": "x3", "纵队": "印刷值", "方阵": "x3", "通用阵型": "印刷值", "散兵状态": "NP"}},
        {"group": "法国盟友", "unit": "威斯特伐利亚轻步兵、克罗地亚部队", "cells": {"横队": "x3", "纵队": "印刷值", "方阵": "x3", "通用阵型": "印刷值", "散兵状态": "x3"}},
        {"group": "俄国", "unit": "火枪兵", "cells": {"横队": "x3", "纵队": "印刷值", "方阵": "x3", "通用阵型": "印刷值", "散兵状态": "NP"}},
        {"group": "俄国", "unit": "掷弹兵", "cells": {"横队": "x4", "纵队": "印刷值", "方阵": "x3", "通用阵型": "印刷值", "散兵状态": "NP"}},
        {"group": "俄国", "unit": "猎兵", "cells": {"横队": "x3", "纵队": "印刷值", "方阵": "x3", "通用阵型": "印刷值", "散兵状态": "x3"}},
        {"group": "俄国", "unit": "近卫兵", "cells": {"横队": "x4", "纵队": "印刷值", "方阵": "x4", "通用阵型": "印刷值", "散兵状态": "NP"}},
        {"group": "俄国", "unit": "近卫猎兵", "cells": {"横队": "x4", "纵队": "印刷值", "方阵": "x4", "通用阵型": "印刷值", "散兵状态": "x4"}},
        {"group": "俄国", "unit": "民兵", "cells": {"横队": "NP", "纵队": "印刷值", "方阵": "NP", "通用阵型": "印刷值", "散兵状态": "NP"}},
    ],
    notes=["NP = 不可用/无该阵型射击值；印刷值 = 使用算子印刷射击值。", "xN = 印刷射击值乘以 N。"],
)

add(
    "moscowa.fire_defense", "射击防御表", "matrix",
    src("d_BC9F34.pdf", 1, "辅助表卡 Page 1 of 4", ["15.7", "E4.2.9", "E4.1.6"]),
    columns=["平地", "村庄、农庄、果园、耕地、灌木", "森林、沼泽", "特殊建筑", "土垒", "大多面堡"],
    title_en="Fire Defense Chart",
    edition=EDITION_CARD,
    rows=[
        {"group": "步兵", "formation": "纵队", "cells": {"平地": "6", "村庄、农庄、果园、耕地、灌木": "7"}},
        {"group": "步兵", "formation": "横队", "cells": {"平地": "9", "村庄、农庄、果园、耕地、灌木": "9"}},
        {"group": "步兵", "formation": "方阵", "cells": {"平地": "6^5", "村庄、农庄、果园、耕地、灌木": "7"}, "note": "脚注5"},
        {"group": "步兵", "formation": "散兵状态", "cells": {"平地": "14", "村庄、农庄、果园、耕地、灌木": "15", "森林、沼泽": "16"}},
        {"group": "步兵", "formation": "通用阵型", "cells": {"森林、沼泽": "10", "特殊建筑": "12", "土垒": "12", "大多面堡": "16/12"}},
        {"group": "步兵", "formation": "混乱", "cells": {"平地": "8", "村庄、农庄、果园、耕地、灌木": "10", "森林、沼泽": "12", "特殊建筑": "14", "土垒": "12", "大多面堡": "16/12"}},
        {"group": "步兵", "formation": "大混乱PGD", "cells": {"平地": "14", "村庄、农庄、果园、耕地、灌木": "16", "森林、沼泽": "16", "特殊建筑": "16", "土垒": "12", "大多面堡": "16/12"}},
        {"group": "骑兵", "formation": "纵队", "cells": {"平地": "6", "村庄、农庄、果园、耕地、灌木": "7"}},
        {"group": "骑兵", "formation": "横队", "cells": {"平地": "8", "村庄、农庄、果园、耕地、灌木": "8"}},
        {"group": "骑兵", "formation": "散兵状态", "cells": {"平地": "12", "村庄、农庄、果园、耕地、灌木": "13", "森林、沼泽": "14"}, "note": "脚注8"},
        {"group": "骑兵", "formation": "通用阵型", "cells": {"森林、沼泽": "12"}},
        {"group": "骑兵", "formation": "混乱", "cells": {"平地": "8", "村庄、农庄、果园、耕地、灌木": "8", "森林、沼泽": "12"}},
        {"group": "骑兵", "formation": "大混乱PGD", "cells": {"平地": "14", "村庄、农庄、果园、耕地、灌木": "14", "森林、沼泽": "14"}},
        {"group": "炮兵", "formation": "牵引状态", "cells": {"平地": "6", "村庄、农庄、果园、耕地、灌木": "8", "土垒": "12", "大多面堡": "16/12"}},
        {"group": "炮兵", "formation": "架设状态", "cells": {"平地": "8", "村庄、农庄、果园、耕地、灌木": "10", "土垒": "12", "大多面堡": "16/12"}},
        {"group": "炮兵", "formation": "伴随步兵", "cells": {"平地": "6", "村庄、农庄、果园、耕地、灌木": "8", "土垒": "12", "大多面堡": "16/12"}, "note": "脚注7"},
    ],
    notes=["空白单元格 = 表上未列该组合，不得推断为任何数值。"],
    footnotes=[
        "1. 见通规射击防御修正表。",
        "2. 进入该地形会使单位强制变为通用阵型。",
        "3. 仅当单位自土垒正面格遭到射击时使用该列。如果单位自非正面格遭到射击则使用该格原本地形。（E4.2.9）",
        "4. 当单位自大多面堡正面遭到射击时使用斜杠左侧数字；当单位自大多面堡侧面格遭到射击或同时遭到自正面格和侧面格的射击时使用斜杠右侧数字。但当单位遭到自另一个大多面堡格的射击时，使用在平地上的纵队防御值（E4.1.6）。",
        "5. 当方阵兵力超过9点时防御力减少到4。",
        "6. 本表中炮兵只会处于牵引或架设状态中的一种。",
        "7. 当步兵和炮兵堆叠在一起时使用该行。",
        "8. 仅当玩家使用30年规则才会存在骑兵散兵阵型。",
    ],
)

# ---------------------------------------------------------------------------
# 2. 辅助表卡 Page 2 of 4
# ---------------------------------------------------------------------------
add(
    "moscowa.movement", "移动表", "matrix",
    src("d_BC9F34.pdf", 2, "辅助表卡 Page 2 of 4", ["E4.1", "E4.3", "E4.9", "E4.34"]),
    columns=["步兵", "骑兵", "炮兵", "散兵状态、步兵连", "将领"],
    title_en="Movement Chart",
    edition=EDITION_CARD,
    rows=[
        {"terrain": "平地", "cells": {"步兵": "1", "骑兵": "1", "炮兵": "1", "散兵状态、步兵连": "1", "将领": "1"}},
        {"terrain": "灌木", "cells": {"步兵": "2", "骑兵": "4", "炮兵": "5", "散兵状态、步兵连": "1", "将领": "1"}},
        {"terrain": "森林、沼泽^3", "cells": {"步兵": "3", "骑兵": "7", "炮兵": "NP^7", "散兵状态、步兵连": "2", "将领": "2"}},
        {"terrain": "果园、耕地、城镇", "cells": {"步兵": "1", "骑兵": "2", "炮兵": "2", "散兵状态、步兵连": "1", "将领": "1"}},
        {"terrain": "斜坡上行格子边（棕色）^6", "cells": {"步兵": "-", "骑兵": "+1", "炮兵": "+2", "散兵状态、步兵连": "-", "将领": "-"}},
        {"terrain": "斜坡下行格子边（棕色）^6", "cells": {"步兵": "-", "骑兵": "+2", "炮兵": "+2", "散兵状态、步兵连": "-", "将领": "-"}},
        {"terrain": "陡坡上行格子边（黑色）^6", "cells": {"步兵": "+4", "骑兵": "+8", "炮兵": "NP", "散兵状态、步兵连": "+2", "将领": "+2"}},
        {"terrain": "陡坡下行格子边（黑色）^6", "cells": {"步兵": "+3", "骑兵": "+9", "炮兵": "NP", "散兵状态、步兵连": "+1", "将领": "+1"}},
        {"terrain": "教堂、水车^3,4", "cells": {"步兵": "2", "骑兵": "NP^7,9", "炮兵": "NP^7", "散兵状态、步兵连": "1", "将领": "1"}},
        {"terrain": "道路^5", "cells": {"步兵": "1/2", "骑兵": "1/2", "炮兵": "1/2", "散兵状态、步兵连": "1/2", "将领": "1/2"}},
        {"terrain": "小路^5", "cells": {"步兵": "1", "骑兵": "1", "炮兵": "3/4", "散兵状态、步兵连": "1/2", "将领": "1/2"}},
        {"terrain": "干河床^8", "cells": {"步兵": "OT", "骑兵": "OT", "炮兵": "OT", "散兵状态、步兵连": "OT", "将领": "OT"}},
        {"terrain": "溪流格子边（沃伊纳溪）^6", "cells": {"步兵": "+1", "骑兵": "+2", "炮兵": "+5", "散兵状态、步兵连": "-", "将领": "-"}},
        {"terrain": "科洛恰河^6", "cells": {"步兵": "+2", "骑兵": "+2/+5^10", "炮兵": "NP", "散兵状态、步兵连": "-", "将领": "-"}},
        {"terrain": "科洛恰河浅滩^6", "cells": {"步兵": "+1", "骑兵": "+2", "炮兵": "+3", "散兵状态、步兵连": "-", "将领": "-"}},
        {"terrain": "土垒（通过正面格）^3", "cells": {"步兵": "2", "骑兵": "NP^9", "炮兵": "4", "散兵状态、步兵连": "1", "将领": "1"}},
        {"terrain": "土垒（通过非正面格）^3", "cells": {"步兵": "1", "骑兵": "NP^9", "炮兵": "1", "散兵状态、步兵连": "1", "将领": "1"}},
        {"terrain": "大多面堡（通过正面格）^3", "cells": {"步兵": "3", "骑兵": "NP^9", "炮兵": "NP", "散兵状态、步兵连": "2", "将领": "1"}},
        {"terrain": "大多面堡（通过非正面格）^3", "cells": {"步兵": "2", "骑兵": "NP^9", "炮兵": "2", "散兵状态、步兵连": "1", "将领": "1"}},
        {"terrain": "莫斯科河、水库、大坝", "cells": {"步兵": "NP", "骑兵": "NP", "炮兵": "NP", "散兵状态、步兵连": "NP", "将领": "NP"}},
    ],
    notes=["OT = 仅限道路/小路纵队通过，详见脚注8。", "带 ^N 的标签见脚注。"],
    footnotes=[
        "1. 当步兵连和骑兵处于散兵状态时分别以步兵和骑兵方式消耗移动力。",
        "2. 处于散兵状态的步兵连使用本列。",
        "3. 进入该种地形需要单位变为通用阵型。",
        "4. 视该种地形为特殊建筑。",
        "5. 如果单位沿道路和小路移动，且处于道路纵队队形下，则道路和小路抵销了格子内的其他地形，单位使用该行数字支付移动力消耗无视原本地形。",
        "6. 仅当单位跨越该地形时适用该行数字，且该行数字为单位进入该格所需花费的其他所有成本之外的额外成本。",
        "7. 如果该地形被道路或小路所穿过，则单位可以以指定的移动力消耗通过该格，但在移动结束时不得停留在该格内。",
        "8. 视该格内其他地形消耗移动力。",
        "9. 骑兵单位可以向该格冲锋并进入近战，但不得进入或冲锋结束推进进入该格。",
        "10. 见专规E4.4.1科洛恰河部分。当单位以道路纵队通过科洛恰河上的桥梁时无视跨越河流的移动力消耗。",
        "注意：仅当玩家使用30年规则才会存在骑兵散兵阵型。",
    ],
)

add(
    "moscowa.square_formation", "方阵结成表", "mixed",
    src("d_BC9F34.pdf", 2, "辅助表卡 Page 2 of 4", ["12.9", "19.7"]),
    title_en="Square Formation Chart",
    edition=EDITION_CARD,
    rows=[
        {"table": "square_dice", "nationality": "法国", "distance": "4格", "形成方阵": "11-64", "混乱": "65-66", "大混乱": "-"},
        {"table": "square_dice", "nationality": "法国", "distance": "3格", "形成方阵": "11-61", "混乱": "62-65", "大混乱": "66"},
        {"table": "square_dice", "nationality": "法国", "distance": "2格", "形成方阵": "11-51", "混乱": "52-63", "大混乱": "64-66"},
        {"table": "square_dice", "nationality": "法国", "distance": "临格", "形成方阵": "11-33", "混乱": "34-52", "大混乱": "53-66"},
        {"table": "square_dice", "nationality": "俄国", "distance": "4格", "形成方阵": "11-65", "混乱": "66", "大混乱": "-"},
        {"table": "square_dice", "nationality": "俄国", "distance": "3格", "形成方阵": "11-56", "混乱": "61-66", "大混乱": "-"},
        {"table": "square_dice", "nationality": "俄国", "distance": "2格", "形成方阵": "11-46", "混乱": "51-63", "大混乱": "64-66"},
        {"table": "square_dice", "nationality": "俄国", "distance": "临格", "形成方阵": "11-36", "混乱": "41-56", "大混乱": "61-66"},
        {"table": "modifiers", "condition": "如果是葡萄牙部队、克罗地亚部队或约瑟夫·拿破仑团", "modifier": "+3"},
        {"table": "modifiers", "condition": "如果是法国近卫军、维斯瓦河军团、意大利近卫军或俄罗斯禁卫", "modifier": "-3"},
        {"table": "modifiers", "condition": "如果有将领在同格", "modifier": "-6"},
        {"table": "modifiers", "condition": "如果冲锋的骑兵堆叠中包括枪骑兵的", "modifier": "+6^1"},
        {"table": "modifiers", "condition": "如果处于骑兵大冲锋区域的，该规则仅在玩家使用30年规则时生效", "modifier": "+6^1"},
    ],
    notes=["掷骰为修正后的有序双骰 11-66。", "当修正后骰点超过66的按66处理。", "该修正仅计算一次，不累计。"],
    footnotes=["1. 该修正仅计算一次，不累计。"],
)

# ---------------------------------------------------------------------------
# 3. 辅助表卡 Page 3 of 4
# ---------------------------------------------------------------------------
add(
    "moscowa.stacking", "堆叠表", "matrix",
    src("d_BC9F34.pdf", 3, "辅助表卡 Page 3 of 4", ["11.3", "12.6", "12.9", "12.10"]),
    columns=["平地、耕地、城镇、果园、灌木", "森林、沼泽", "特殊建筑", "土垒、大多面堡"],
    title_en="Stacking Chart",
    edition=EDITION_CARD,
    rows=[
        {"unit_type": "步兵", "cells": {
            "平地、耕地、城镇、果园、灌木": "任意1个团或18点纵队、横队、方阵或3点散兵^1,2",
            "森林、沼泽": "任意1个营或10点通用阵型或3点散兵^1,2",
            "特殊建筑": "任意1个营或6点通用阵型^7",
            "土垒、大多面堡": "任意1个营或6点步兵加1个炮连^10"}},
        {"unit_type": "骑兵", "cells": {
            "平地、耕地、城镇、果园、灌木": "任意1个团或18点纵队^3、横队、方阵或3点散兵^1,2",
            "森林、沼泽": "任意1个团或10点通用阵型或3点散兵^1,2",
            "特殊建筑": "禁止进入^5,8",
            "土垒、大多面堡": "禁止进入"}},
        {"unit_type": "炮兵^4", "cells": {
            "平地、耕地、城镇、果园、灌木": "3点牵引炮兵或3点架设炮兵，与步兵堆叠时1点炮兵视作6点",
            "森林、沼泽": "禁止进入^6",
            "特殊建筑": "禁止进入^5,8",
            "土垒、大多面堡": "任意1个营或6点步兵加1个炮连^10"}},
    ],
    footnotes=[
        "1. 对处于散兵状态超过6点兵力而延展为两格的步兵营，无视每格超过3点兵力的部分。处于散兵状态的骑兵单位，无论其单位兵力点数，总是延展为两格。该规则仅在玩家使用30年规则时生效，玛丽-露易丝规则下散兵状态的单位总是部署在一个格子内无视其兵力规模。",
        "2. 处于散兵状态的单位可以移动通过其他单位或被其他单位移动通过所在格，但不能与之堆叠。",
        "3. 30年规则下处于连纵队的骑兵每格仅能堆叠4点兵力。",
        "4. 当与步兵堆叠时，每点炮兵兵力视为6点步兵兵力。",
        "5. 骑兵和炮兵可以以移动表所列数字经道路或小路通过该格，但移动结束时不可以停留在该格。",
        "6. 单位可以经道路或小路以道路纵队进入该格。但炮兵不得在该格架设。",
        "7. 如果位于该格的步兵超过6点，则仅有6点兵力可以被用于近战。",
        "8. 骑兵单位可以向该格发动冲锋并近战，但不得在冲锋后推进入该格。",
        "9. 包括箭堡、月牙堡和多面堡。",
        "10. 可以堆叠任意1个步兵营或6点兵力的步兵加1个炮连，无视单位规模。",
    ],
)

add(
    "moscowa.depot_locations", "补给站位置", "text_values",
    src("d_BC9F34.pdf", 3, "辅助表卡 Page 3 of 4", ["18.14"]),
    title_en="Depot Locations",
    edition=EDITION_CARD,
    rows=[
        {"key": "法国", "value": "地图西侧边缘的新斯摩棱斯克大道与南地图边缘的旧斯摩棱斯克大道。"},
        {"key": "俄国", "value": "地图东侧的新斯摩棱斯克大道与旧斯摩棱斯克大道。"},
    ],
)

add(
    "moscowa.command_span", "指挥半径表", "matrix",
    src("d_BC9F34.pdf", 3, "辅助表卡 Page 3 of 4", ["5.x", "19.x"]),
    columns=["指挥链", "半径"],
    title_en="Command Span Chart",
    edition=EDITION_CARD,
    rows=[
        {"chain": "军团司令对一翼的指挥官或军长", "radius": "10"},
        {"chain": "一翼的指挥官对军长", "radius": "10"},
        {"chain": "军长对师长或旅长", "radius": "6^1"},
        {"chain": "师长对旅长", "radius": "3"},
        {"chain": "师长对单位", "radius": "3^2"},
        {"chain": "旅长对单位", "radius": "2^2"},
        {"chain": "大炮连指挥官", "radius": "3"},
        {"chain": "普拉托夫对哥萨克骑兵旅长", "radius": "6"},
        {"chain": "卡尔波夫的单位", "radius": "6"},
    ],
    footnotes=[
        "1. 当军长直接指挥旅长且该旅不隶属于某一师时使用该数字。",
        "2. 轻骑兵指挥官使用他们的骑兵近战掷骰修正值作为其生成轻骑兵主动行动MU时的指挥范围。",
    ],
)

# ---------------------------------------------------------------------------
# 4. 辅助表卡 Page 4 of 4
# ---------------------------------------------------------------------------
add(
    "moscowa.cavalry_recall", "骑兵召回表", "mixed",
    src("d_BC9F34.pdf", 4, "辅助表卡 Page 4 of 4", ["19.x"]),
    title_en="Cavalry Recall Chart",
    edition=EDITION_CARD,
    rows=[
        {"table": "success_range", "nationality": "法国及其盟友（除了萨克森）", "range": "1-4"},
        {"table": "success_range", "nationality": "萨克森", "range": "1-5"},
        {"table": "success_range", "nationality": "俄罗斯", "range": "1-4"},
        {"table": "modifier", "condition": "如果是近卫骑兵单位^1", "modifier": "-1"},
        {"table": "modifier", "condition": "如果与有骑兵近战掷骰修正值的将领堆叠", "modifier": "-1"},
        {"table": "modifier", "condition": "如果与有特殊能力的骑兵将领堆叠", "modifier": "-2"},
    ],
    footnotes=[
        "1. 近卫骑兵包括法国近卫骑兵师、萨克森近卫军、俄罗斯近卫轻骑兵旅、近卫哥萨克旅和俄罗斯第一胸甲骑兵师。",
    ],
)

add(
    "moscowa.artillery_limber", "炮兵牵引表", "mixed",
    src("d_BC9F34.pdf", 4, "辅助表卡 Page 4 of 4", ["18.2"]),
    title_en="Artillery Limbering Chart",
    edition=EDITION_CARD,
    rows=[
        {"table": "limber", "nationality": "法国及其盟友", "unit": "近卫步炮兵", "range": "1-5"},
        {"table": "limber", "nationality": "法国及其盟友", "unit": "近卫骑炮兵", "range": "1-6"},
        {"table": "limber", "nationality": "法国及其盟友", "unit": "线列步炮兵", "range": "1-4"},
        {"table": "limber", "nationality": "法国及其盟友", "unit": "线列骑炮兵", "range": "1-5"},
        {"table": "limber", "nationality": "俄国", "unit": "近卫骑炮兵", "range": "1-5"},
        {"table": "limber", "nationality": "俄国", "unit": "近卫重炮兵", "range": "1-4"},
        {"table": "limber", "nationality": "俄国", "unit": "近卫轻炮兵", "range": "1-5"},
        {"table": "limber", "nationality": "俄国", "unit": "线列骑炮兵", "range": "1-4"},
        {"table": "limber", "nationality": "俄国", "unit": "线列重炮兵", "range": "1-3"},
        {"table": "limber", "nationality": "俄国", "unit": "线列轻炮兵", "range": "1-4"},
        {"table": "modifier", "condition": "与具有炮兵火力修正的将领堆叠", "modifier": "-1"},
        {"table": "modifier", "condition": "与具有炮兵特殊能力的将领堆叠", "modifier": "-2"},
    ],
)

add(
    "moscowa.roll_to_close_mods", "额外掷骰接近修正表", "modifier_list",
    src("d_BC9F34.pdf", 4, "辅助表卡 Page 4 of 4", ["E4.1.7.3", "E4.2.10", "E4.9.1", "E4.9.2"]),
    columns=["情况", "修正"],
    title_en="Roll to Close Modifiers (Moscowa special)",
    edition=EDITION_CARD,
    rows=[
        {"condition": "如果突击目标位于大多面堡内且突击自大多面堡正面发起（E4.1.7.3）", "modifier": "-3"},
        {"condition": "如果突击目标位于土垒内且突击自土垒正面发起（E4.2.10）", "modifier": "-3"},
        {"condition": "如果突击堆叠穿过陡坡发起突击（E4.9.1）", "modifier": "-6^1"},
        {"condition": "如果突击堆叠穿过普通斜坡发起突击（E4.9.2）", "modifier": "-3^1"},
    ],
    footnotes=["1. 该修正取代通规中关于自高处发起突击的修正。"],
)

add(
    "moscowa.roll_to_stand_mods", "额外掷骰抵抗修正表", "modifier_list",
    src("d_BC9F34.pdf", 4, "辅助表卡 Page 4 of 4", ["E4.9.1"]),
    columns=["情况", "修正"],
    title_en="Roll to Stand Modifiers (Moscowa special)",
    edition=EDITION_CARD,
    rows=[
        {"condition": "如果所有突击单位皆为自下而上穿越陡坡发动突击（E4.9.1）", "modifier": "+6^1"},
    ],
    footnotes=["1. 该修正取代通规中关于自高处发起突击的修正。"],
)

add(
    "moscowa.melee_mods", "额外近战修正表", "modifier_list",
    src("d_BC9F34.pdf", 4, "辅助表卡 Page 4 of 4", ["E4.1.7.5", "E4.2.11", "E6.8", "E4.1.7.3", "E4.4.3"]),
    columns=["情况", "修正"],
    title_en="Additional Melee Modifiers (Moscowa special)",
    edition=EDITION_CARD,
    rows=[
        {"condition": "骑兵自大多面堡正面向大多面堡发动冲锋（E4.1.7.5）", "modifier": "x1/3^1"},
        {"condition": "骑兵自大多面堡侧面向大多面堡发动冲锋（E4.1.7.5）", "modifier": "x1/2^1"},
        {"condition": "骑兵自土垒正面向土垒发动冲锋（E4.2.11）", "modifier": "x1/3^2"},
        {"condition": "骑兵于夜晚发动冲锋（E6.8）", "modifier": "x1/2"},
        {"condition": "步兵自大多面堡正面向大多面堡发动突击时（E4.1.7.3）", "modifier": "Disorder", "note": "译者注：在进攻射击前突击方自动混乱，不会导致PGD，同时掷骰接近修正-3"},
        {"condition": "步兵或骑兵跨过科洛恰河发动近战（E4.4.3）", "modifier": "Disorder", "note": "译者注：同上条，但无掷骰修正"},
    ],
    footnotes=[
        "1. 该修正取代通规中关于单位以通用阵型发动冲锋；短距离冲锋；向目标侧翼或背后冲锋的修正。不要应用这三项修正。",
        "2. 该修正取代通规中关于单位以通用阵型发动冲锋；短距离冲锋的修正。",
    ],
)

add(
    "moscowa.cavalry_skirmish_harass", "骑兵散兵骚扰表", "mixed",
    src("d_BC9F34.pdf", 4, "辅助表卡 Page 4 of 4", ["12.10.7"]),
    title_en="Cavalry Skirmish Harassment Table",
    edition=EDITION_CARD,
    rows=[
        {"table": "defense_by_terrain", "terrain": "平地", "defense": "2"},
        {"table": "defense_by_terrain", "terrain": "耕地、果园", "defense": "3"},
        {"table": "defense_by_terrain", "terrain": "沼泽、灌木、城镇", "defense": "4"},
        {"table": "modifier", "condition": "被骚扰单位本身处于骑兵散兵状态", "modifier": "+1"},
        {"table": "modifier", "condition": "单位在战斗前撤退", "modifier": "+2"},
        {"table": "modifier", "condition": "单位正进行非主动移动", "modifier": "+1"},
    ],
)

# ---------------------------------------------------------------------------
# 5. 战斗结算表 ~5~（MK-143）：射击相关
# ---------------------------------------------------------------------------
add(
    "anxxx.fire_combat", "射击表", "dice_range_matrix",
    src("MK-143_战斗结算表A.png", marker="MK-143", card="战斗结算表 ~5~", rules=["15.4", "8.2", "18.14"]),
    columns=[{"id": "1", "label": "损失1"}, {"id": "2", "label": "损失2"}, {"id": "3", "label": "损失3"}, {"id": "4", "label": "损失4"}, {"id": "5", "label": "损失5"}],
    title_en="Fire Combat Table (Combat à Feu Chart)",
    edition=EDITION_30,
    rows=[
        {"odds": "1-3", "cells": {"1": "65-66"}},
        {"odds": "1-2.5", "cells": {"1": "64-66"}},
        {"odds": "1-2", "cells": {"1": "62-66"}},
        {"odds": "1-1.5", "cells": {"1": "55-66"}},
        {"odds": "1-1", "cells": {"1": "51-66"}},
        {"odds": "1.5-1", "cells": {"1": "42-66"}},
        {"odds": "2-1", "cells": {"1": "33-66"}},
        {"odds": "2.5-1", "cells": {"1": "26-63", "2": "64-66"}},
        {"odds": "3-1", "cells": {"1": "22-55", "2": "56-66"}},
        {"odds": "4-1", "cells": {"1": "13-53", "2": "54-66"}},
        {"odds": "5-1", "cells": {"1": "11-44", "2": "45-65", "3": "66"}},
        {"odds": "6-1", "cells": {"1": "11-32", "2": "33-61", "3": "62-66"}},
        {"odds": "7-1", "cells": {"1": "11-22", "2": "23-51", "3": "52-66"}},
        {"odds": "8-1", "cells": {"1": "11-14", "2": "15-44", "3": "45-65", "4": "66"}},
        {"odds": "9-1", "cells": {"1": "-", "2": "11-41", "3": "42-62", "4": "63-66"}},
        {"odds": "10-1", "cells": {"1": "-", "2": "11-25", "3": "26-54", "4": "55-64", "5": "65-66"}},
    ],
    notes=[
        "单元格为该损失档对应的有序双骰掷骰范围；未覆盖的骰值无损失。",
        "- 表示该损失档在该比例下不可能出现（原文如此）。",
        "注：原始(修正前)掷骰为65-66则发生指挥官受伤(8.2)。查阅指挥官伤亡表。",
        "注：包含火炮的射击，如果原始(修正前)掷骰为65-66则目标火炮发生弹药爆炸，如果原始(修正前)掷骰为61-66则目标弹药车爆炸。",
        "注：榴弹炮向城镇或村庄格射击，如果原始(修正前)掷骰为65-66，则目标格着火。",
    ],
)

add(
    "anxxx.fire_value_mods", "射击值修正", "modifier_list",
    src("MK-143_战斗结算表A.png", marker="MK-143", card="战斗结算表 ~5~", rules=["18.8", "16.4", "16.5", "19.6", "17.2.1", "15.6", "12.10.12", "17.2.3"]),
    columns=["条件", "修正"],
    title_en="Fire Value Modifiers",
    edition=EDITION_30,
    rows=[
        {"condition": "火炮射击相邻目标（18.8）", "modifier": "射击表偏移 +2 列"},
        {"condition": "接近掷骰(16.4)/抵抗掷骰通过后的攻击/防御射击(16.5, 19.6)", "modifier": "x2"},
        {"condition": "单位为纵队、一般队形且只剩下1点军力，或者混乱(17.2.1)", "modifier": "x1/2"},
        {"condition": "临机射击(15.6)", "modifier": "x1/2"},
        {"condition": "两格距离的散兵射击(12.10.12)", "modifier": "x1/2^1"},
        {"condition": "炮兵军力损失(17.2.3)", "modifier": "-%"},
    ],
    footnotes=["1. 装备来复枪的单位对两格距离目标射击时，射击值不需 x 1/2。"],
)

add(
    "anxxx.fire_value", "射击值表", "matrix",
    src("MK-143_战斗结算表A.png", marker="MK-143", card="战斗结算表 ~5~", rules=["12.4.3", "12.6.5", "12.7.3", "12.10.12", "12.9.6", "12.11.3", "12.12.3", "12.8.4", "12.10.8", "15.3.1", "8.5.2", "17.2.2"]),
    columns=["阵形", "射击值"],
    title_en="Fire Value Chart",
    edition=EDITION_30,
    rows=[
        {"formation": "步兵纵队(12.4.3)", "value": "印刷值"},
        {"formation": "步兵横队(12.6.5)", "value": "至多4点军力 x 射击系数^1"},
        {"formation": "一般队形(12.7.3)", "value": "印刷值"},
        {"formation": "步兵散兵(12.10.12)", "value": "至多3点军力 x 射击系数"},
        {"formation": "方阵(12.9.6)", "value": "(至多9点军力 x 射击系数 + 炮兵)/3"},
        {"formation": "混乱(12.11.3)", "value": "印刷值 x 1/2"},
        {"formation": "PGD(12.12.3)", "value": "不可射击"},
        {"formation": "公路纵队(12.8.4)", "value": "不可射击"},
        {"formation": "散兵骑兵(12.10.8)", "value": "散兵射击值^2"},
        {"formation": "横队或纵队的骑兵", "value": "不可射击"},
        {"formation": "首次射击(15.3.1)", "value": "射击乘数加1"},
    ],
    footnotes=[
        "1. 横队时，每格中最多4点兵力可以射击。如果与炮堆叠，则该格内步兵可以射击的兵力点数为4减去火炮的兵力点数（8.5.2）。",
        "2. 每损失3点兵力则减1（17.2.2）。",
    ],
)

add(
    "anxxx.fire_defense_mods", "射击防御修正(15.7)", "modifier_list",
    src("MK-143_战斗结算表A.png", marker="MK-143", card="战斗结算表 ~5~", rules=["15.7", "12.13.6"]),
    columns=["条件", "修正"],
    title_en="Fire Defense Modifiers (15.7)",
    edition=EDITION_30,
    rows=[
        {"condition": "纵射(15.7)", "modifier": "射击防御视同纵队"},
        {"condition": "单格6点以上兵力横队(15.7)", "modifier": "射击防御视同纵队"},
        {"condition": "9点以上兵力的方阵(15.7)", "modifier": "射击防御为4"},
        {"condition": "卧倒单位(12.13.6)", "modifier": "+2^1"},
    ],
    footnotes=["1. 只有散兵和火炮可以射击卧倒单位。卧倒单位不会受到跳弹的攻击。"],
)

add(
    "anxxx.fire_roll_mods", "射击表的掷骰修正表", "modifier_list",
    src("MK-143_战斗结算表A.png", marker="MK-143", card="战斗结算表 ~5~"),
    columns=["情况", "修正"],
    title_en="Fire Table Dice Roll Modifiers",
    edition=EDITION_30,
    rows=[
        {"condition": "指挥官军官给炮兵射击的加成", "modifier": "+/-N"},
        {"condition": "目标格堆叠的军力在10-12点", "modifier": "+3"},
        {"condition": "目标格堆叠的军力在13-15点", "modifier": "+6"},
        {"condition": "目标格堆叠的军力在16-18点", "modifier": "+12"},
        {"condition": "目标格堆叠的军力>18点", "modifier": "+18"},
    ],
)

# ---------------------------------------------------------------------------
# 6. 战斗结算表 ~4~（MK-144）
# ---------------------------------------------------------------------------
add(
    "anxxx.morale_mods", "一般士气检定修正表", "modifier_list",
    src("MK-144_战斗结算表B.png", marker="MK-144", card="战斗结算表 ~4~", rules=["20.1", "20.3", "12.7.6", "19.16.2", "8.2.2", "16.3.5", "19.4", "12.8.5", "12.11.4", "12.12.4", "17.3.3", "17.3.4", "11.3", "13.3.4", "11.1.3", "21.1.1", "21.1.2", "20.1.2"]),
    columns=["情况", "修正"],
    title_en="General Morale Check Modifiers Chart",
    edition=EDITION_30,
    rows=[
        {"condition": "堆叠违反结果表", "modifier": "-N"},
        {"condition": "一方的士气等级(20.3)", "modifier": "-N"},
        {"condition": "为方阵(12.7.6)或在特殊建筑格内（如果是接近掷骰时，不适用）", "modifier": "+6"},
        {"condition": "当战斗单位堆叠中，其上方单位通过检定时(20.1.1)", "modifier": "+3/+6/+9"},
        {"condition": "指挥官士气加成（每个参与大冲锋的骑兵可以获得该加成(19.16.2)）", "modifier": "+N"},
        {"condition": "指挥官士气加成（除非其为负向修正），当指挥官被杀伤(8.2.2)或者其使用突击（冲锋）前撤退(16.3.5)(19.4)，离开当前格的", "modifier": "-N"},
        {"condition": "为公路纵队(12.8.5)", "modifier": "-12^1"},
        {"condition": "为混乱状态(12.11.4)", "modifier": "-3"},
        {"condition": "为PGD状态(12.12.4)", "modifier": "-6"},
        {"condition": "一个营或团损失半数及以上的初始兵力(17.3.3)", "modifier": "-6"},
        {"condition": "一个营或团在当次战斗中损失半数及以上的当前兵力(17.3.4)", "modifier": "-6"},
        {"condition": "与其他国家或者军的战斗单位堆叠(11.3)", "modifier": "-6^2"},
        {"condition": "非老近卫军单位堆叠在老近卫步兵单位下方(11.3)", "modifier": "+6^2"},
        {"condition": "在急行军中的(13.3.4)", "modifier": "-3"},
        {"condition": "单格内堆叠单位个数多于一个且没有指挥官，则每多一个单位(11.1.3)", "modifier": "-3^3"},
        {"condition": "黄昏(21.1.1)", "modifier": "-3"},
        {"condition": "夜晚(21.1.2)", "modifier": "-6"},
    ],
    footnotes=[
        "1. 不适用于组成集结方阵时。",
        "2. 如果两种情况都符合，则老近卫军规则优先。",
        "3. 例外：步兵小于一个营。骑兵小于一个团。",
        "注：负修正不应用于精英单位(20.1.2)。",
        "注：所有士气检定修正都累计，除非有特别注明。",
    ],
)

add(
    "anxxx.stacking_violation", "堆叠违反结果表(11.1.4)", "matrix",
    src("MK-144_战斗结算表B.png", marker="MK-144", card="战斗结算表 ~4~", rules=["11.1.4", "11.1.5"]),
    columns=["情况", "结果"],
    title_en="Stacking Violation Results Chart (11.1.4)",
    edition=EDITION_30,
    rows=[
        {"condition": "良好秩序与良好秩序，或混乱与混乱", "result": "转移^1,2"},
        {"condition": "良好秩序与混乱", "result": "转移^1,2"},
        {"condition": "良好秩序与PGD(溃退)", "result": "士气检定^2 且有掷骰修正-12"},
        {"condition": "混乱与PGD(溃退)", "result": "PGD(溃退)"},
        {"condition": "PGD(溃退)与PGD(溃退)", "result": "PGD(溃退)^3"},
    ],
    notes=[
        "1. 由于被动移动引起的堆叠违反，所有在该格的单位执行一次士气检定，修正见上表。若检定后，该格仍违反堆叠规则，则转移(11.1.5)。",
        "2. 一般士气检定修正表的修正也适用。",
        "3. 溃退单位若不处于空地且离最近的敌方单位超过15格，则不受此堆叠规则限制。",
    ],
)

add(
    "anxxx.artillery_fire_range", "火炮射击表(18.7)", "matrix",
    src("MK-144_战斗结算表B.png", marker="MK-144", card="战斗结算表 ~4~", rules=["18.7", "18.9"]),
    columns=["范围", "距离（格子）"],
    title_en="Artillery Fire Range Chart (18.7)",
    edition=EDITION_30,
    rows=[
        {"band": "近距", "distance": "1-2"},
        {"band": "中距^1", "distance": "3-5"},
        {"band": "远距^1", "distance": "6-射程"},
    ],
    footnotes=["1. 目标位于中或远距离时，发生跳弹（18.9）。"],
)

add(
    "anxxx.artillery_ammo", "火炮弹药汇总表(18.14)", "mixed",
    src("MK-144_战斗结算表B.png", marker="MK-144", card="战斗结算表 ~4~", rules=["18.14", "18.14.3"]),
    title_en="Artillery Ammunition Summary (18.14)",
    edition=EDITION_30,
    rows=[
        {"table": "wagon_supply_range", "unit_type": "步兵炮", "range": "3格"},
        {"table": "wagon_supply_range", "unit_type": "骑兵炮", "range": "5格"},
        {"table": "initial_ammo", "unit_type": "法国帝国近卫军", "ammo": "16"},
        {"table": "initial_ammo", "unit_type": "所有其他兵种", "ammo": "12"},
    ],
    notes=["弹药再补给(18.14.3)：如骰值为5或6，则成功再补给。"],
)

add(
    "anxxx.formation_change_cost", "阵形改变消耗表(12.2)", "matrix",
    src("MK-144_战斗结算表B.png", marker="MK-144", card="战斗结算表 ~4~", rules=["12.2", "18.2", "12.3.7"]),
    columns=["单位类型", "消耗移动点数"],
    title_en="Formation Change Cost Chart (12.2)",
    edition=EDITION_30,
    rows=[
        {"unit_type": "步兵", "cost": "1"},
        {"unit_type": "炮兵(18.2)", "cost": "2^1"},
        {"unit_type": "骑兵", "cost": "3^2"},
    ],
    footnotes=[
        "1. 炮兵变为牵引时，须掷1骰并查炮兵牵引表。",
        "2. 骑兵使用90度回旋的，消耗1MP（12.3.7）。",
        "注：特殊规则中可能会有其他的修正。",
    ],
)

add(
    "anxxx.howitzer_drift", "榴弹炮偏移表(18.15)", "mixed",
    src("MK-144_战斗结算表B.png", marker="MK-144", card="战斗结算表 ~4~", rules=["18.15"]),
    title_en="Howitzer Drift Chart (18.15)",
    edition=EDITION_30,
    rows=[
        {"table": "drift", "dice": "0-3", "drift_hexes": "0"},
        {"table": "drift", "dice": "4-6", "drift_hexes": "1"},
        {"table": "drift", "dice": "7-8", "drift_hexes": "2"},
        {"table": "drift", "dice": "9", "drift_hexes": "3"},
        {"table": "modifier", "condition": "如果任一射击单位到目标格无LOS", "modifier": "+2"},
        {"table": "modifier", "condition": "任一射击单位的射距为6格或更多", "modifier": "+1"},
        {"table": "modifier", "condition": "如果任一射击单位与有特殊能力的炮兵指挥官堆叠", "modifier": "-1"},
    ],
)

# ---------------------------------------------------------------------------
# 7. 战斗结算表 ~3~（MK-145）
# ---------------------------------------------------------------------------
add(
    "anxxx.cavalry_charge_zone", "骑兵冲锋区域汇总表", "matrix",
    src("MK-145_战斗结算表C.png", marker="MK-145", card="战斗结算表 ~3~", rules=["19.2.1", "19.17.1", "19.18.2", "19.16.3"]),
    columns=["冲锋", "骑兵就绪状态（格子数）", "疲劳（格子数）"],
    title_en="Cavalry Charge Zone Summary",
    edition=EDITION_30,
    rows=[
        {"charge": "冲锋(19.2.1)", "ready": "5", "fatigue": "不可^1"},
        {"charge": "轻骑兵反应冲锋(19.17.1)", "ready": "5", "fatigue": "3"},
        {"charge": "重骑兵反应冲锋(19.17.1)", "ready": "3", "fatigue": "3"},
        {"charge": "临机冲锋(19.18.2)", "ready": "2", "fatigue": "2"},
        {"charge": "大冲锋(19.16.3)", "ready": "MP^2", "fatigue": "不可^1"},
    ],
    footnotes=[
        "1. 不可-骑兵在疲劳状态下，不可发起冲锋或大冲锋，因为这会导致其超过力竭状态。",
        "2. 该冲锋区域，为所有参与大冲锋的骑兵中，MP最低的骑兵可达的所有格子。",
    ],
)

add(
    "anxxx.cavalry_reaction_mods", "骑兵反应和临机冲锋修正表", "modifier_list",
    src("MK-145_战斗结算表C.png", marker="MK-145", card="战斗结算表 ~3~"),
    columns=["情况", "修正"],
    title_en="Cavalry Reaction and Opportunistic Charge Modifiers",
    edition=EDITION_30,
    rows=[
        {"condition": "兵力小于等于2点的骑兵尝试反应或临机冲锋，目标为4点或以上兵力的骑兵时", "modifier": "-9"},
        {"condition": "一般士气修正检定表的修正", "modifier": "+/-N"},
    ],
)

add(
    "anxxx.cavalry_skirmish_reform", "骑兵散兵整队表(12.10.9.1)", "modifier_list",
    src("MK-145_战斗结算表C.png", marker="MK-145", card="战斗结算表 ~3~", rules=["12.10.9.1"]),
    columns=["情况", "修正"],
    title_en="Cavalry Skirmish Reform Table (12.10.9.1)",
    edition=EDITION_30,
    rows=[
        {"condition": "如果敌方骑兵为轻骑兵", "modifier": "-6"},
        {"condition": "距离冲锋骑兵4格", "modifier": "0"},
        {"condition": "距离冲锋骑兵3格", "modifier": "-2"},
        {"condition": "距离冲锋骑兵2格", "modifier": "-4"},
        {"condition": "距离冲锋骑兵2格", "modifier": "-6", "note": "中文表卡（MK-145）最后两行均印“距离冲锋骑兵 2 格”（-4 / -6），照录未擅改"},
    ],
    notes=["流程：骑兵散兵位于敌方骑兵冲锋区域内，希望“整队”时，要先进行士气检定，并适用本表的修正。如果检定通过，他们可以组成和之前相同朝向，相同格数的横队（如果兵力可以组成2格横队的话）。"],
)

add(
    "anxxx.reformed_square", "组成集结方阵表(19.7.2)", "mixed",
    src("MK-145_战斗结算表C.png", marker="MK-145", card="战斗结算表 ~3~", rules=["19.7.2"]),
    title_en="Reformed Square Table (19.7.2)",
    edition=EDITION_30,
    rows=[
        {"table": "dice", "distance": "4格", "modifier": "-3", "failure": "混乱"},
        {"table": "dice", "distance": "3格", "modifier": "-6", "failure": "混乱"},
        {"table": "dice", "distance": "2格", "modifier": "-9", "failure": "混乱"},
        {"table": "dice", "distance": "邻格", "modifier": "-12", "failure": "PGD（溃败）"},
        {"table": "modifier", "condition": "道路纵队的单位，每1个布置格", "modifier": "-1"},
    ],
    notes=["流程：单位进行士气检定，适用本表及其他相应的修正。如通过，则组成方阵；如占据多格，则合并至1格。如失败，则适用失败结果，冲锋继续。"],
)

add(
    "anxxx.spike_guns", "刺塞火炮表(18.12)", "matrix",
    src("MK-145_战斗结算表C.png", marker="MK-145", card="战斗结算表 ~3~", rules=["18.12"]),
    columns=["条件", "掷骰"],
    title_en="Spiking Guns Table (18.12)",
    edition=EDITION_30,
    rows=[
        {"condition": "步兵突击", "dice": "1-2"},
        {"condition": "骑兵冲锋", "dice": "1"},
    ],
    notes=["注：对于因为突击或冲锋，而发生畏缩或溃败的火炮单位掷骰，以检定该炮是否被刺塞。"],
)

add(
    "anxxx.movement_cost_mods", "移动力点数消耗修正表", "modifier_list",
    src("MK-145_战斗结算表C.png", marker="MK-145", card="战斗结算表 ~3~", rules=["12.6.4", "12.9.2", "12.11.2", "12.12.2", "19.15.4", "19.15.5", "21.1.1", "21.1.2"]),
    columns=["单位类型&阵形", "修正"],
    title_en="Movement Point Cost Modifiers Chart",
    edition=EDITION_30,
    rows=[
        {"condition": "步兵横队(12.6.4)", "modifier": "+1MP 每格^1"},
        {"condition": "方阵(12.9.2)", "modifier": "+1MP 每格"},
        {"condition": "多格横队的骑兵(12.6.4)", "modifier": "+1MP 每2格"},
        {"condition": "混乱单位(12.11.2)", "modifier": "MP x1/2"},
        {"condition": "PGD单位(12.12.2)", "modifier": "MP x3/2"},
        {"condition": "疲劳的骑兵(19.15.4)", "modifier": "MP x1/2"},
        {"condition": "力竭的骑兵(19.15.5)", "modifier": "MP x1/3"},
        {"condition": "黄昏时的骑兵(21.1.1)", "modifier": "MP -4"},
        {"condition": "夜晚时的骑兵(21.1.2)", "modifier": "MP -6"},
        {"condition": "黄昏时的骑炮(21.1.1)", "modifier": "MP -2"},
        {"condition": "夜晚时的骑炮(21.1.1)", "modifier": "MP -3"},
    ],
    footnotes=["1. 老近卫军步兵每进入2格才额外多消耗1MP。"],
)

add(
    "anxxx.leader_casualty", "指挥官伤亡表(8.2)", "dice_lookup",
    src("MK-145_战斗结算表C.png", marker="MK-145", card="战斗结算表 ~3~", rules=["8.2"]),
    columns=["掷骰", "结果"],
    title_en="Leader Casualty Table (8.2)",
    edition=EDITION_30,
    rows=[
        {"dice": "1", "result": "头部受伤(致命)"},
        {"dice": "2", "result": "身躯受伤(致命)"},
        {"dice": "3", "result": "腿部受伤(两骰加总=脱离战线小时数)"},
        {"dice": "4", "result": "手臂受伤(一般=脱离战线小时数)"},
        {"dice": "5", "result": "击晕(一般=脱离战线回合数)"},
        {"dice": "6", "result": "皮肉伤(无影响)"},
    ],
)

# ---------------------------------------------------------------------------
# 8. 战斗结算表 ~2~（MK-146）
# ---------------------------------------------------------------------------
add(
    "anxxx.cavalry_melee_mods", "骑兵近战修正表(19.12)", "modifier_list",
    src("MK-146_战斗结算表D.png", marker="MK-146", card="战斗结算表 ~2~", rules=["19.12", "19.14.3", "19.14.5", "19.12.6", "19.14.1", "19.14.2", "12.10.9", "19.15.4", "19.15.5", "12.7.4", "12.9.7", "19.15.2", "12.11.3", "19.14.4", "19.14.7", "19.5.3.4", "19.2.8", "19.2.9", "17.2.4", "21.1.1", "21.1.2", "17.2.2"]),
    columns=["情况", "修正"],
    title_en="Cavalry Melee Modifiers Chart (19.12)",
    edition=EDITION_30,
    rows=[
        {"condition": "枪骑兵以横队进攻(19.14.3)", "modifier": "每有一个部署的格子，+长枪加成 x2^1"},
        {"condition": "枪骑兵以横队或纵队防御(19.14.3)", "modifier": "+长枪加成^1"},
        {"condition": "枪骑兵排成连纵队(19.14.3)", "modifier": "+长枪加成^1"},
        {"condition": "向目标侧翼冲锋(19.14.5)", "modifier": "x2"},
        {"condition": "向目标背后冲锋(19.12.6)", "modifier": "X3/2"},
        {"condition": "重骑兵 VS 轻骑兵(19.14.1)", "modifier": "x2"},
        {"condition": "多格横队，且部署格数多于目标单位(19.14.2)", "modifier": "X3/2"},
        {"condition": "骑兵处于散兵阵形(12.10.9)", "modifier": "x1/2"},
        {"condition": "疲劳状态(19.15.4)", "modifier": "x1/2"},
        {"condition": "力竭状态(19.15.5)", "modifier": "x1/3"},
        {"condition": "骑兵为一般队形(12.7.4)", "modifier": "x1/3"},
        {"condition": "目标为一般队形(12.7.4)", "modifier": "x1/3"},
        {"condition": "目标为方阵(12.9.7)", "modifier": "x1/3"},
        {"condition": "保留就绪状态(19.15.2)", "modifier": "x1/3"},
        {"condition": "单位为混乱(12.11.3)", "modifier": "x1/2"},
        {"condition": "短距离冲锋(19.14.4)", "modifier": "x1/2"},
        {"condition": "重骑对步兵或者炮冲锋时，直线冲锋距离大于等于3格的(19.14.4)", "modifier": "x2"},
        {"condition": "骑兵被突击或冲锋时，选择原地抵抗的(19.14.7)", "modifier": "x1/2"},
        {"condition": "冲锋前撤退后的骑兵近战(19.5.3.4)", "modifier": "x1/2"},
        {"condition": "多格阵形单位，部分格参与战斗的。包括横队(19.2.8)，连纵队(19.2.9)，散兵(12.10.9)", "modifier": "近战值/部署的格子数"},
        {"condition": "兵力损失百分比(17.2.4)", "modifier": "-近战值%"},
        {"condition": "黄昏(21.1.1)", "modifier": "x1/2"},
        {"condition": "夜晚(21.1.2)", "modifier": "x1/3"},
    ],
    footnotes=["1. 每3点军力损失减少1长枪加成(17.2.2)；夜晚无长枪加成。"],
)

add(
    "anxxx.assault_melee_mods", "突击近战修正表", "modifier_list",
    src("MK-146_战斗结算表D.png", marker="MK-146", card="战斗结算表 ~2~"),
    columns=["情况", "修正"],
    title_en="Assault & Melee Table Modifiers Chart",
    edition=EDITION_30,
    rows=[
        {"condition": "防御方因进攻射击遭受的每点军力损失", "modifier": "+6"},
        {"condition": "进攻方因防御射击遭受的每点军力损失", "modifier": "-6"},
        {"condition": "指挥官给予步兵或骑兵的近战加成", "modifier": "+/-N"},
    ],
    footnotes=["1. 如果骑兵以连纵队方式冲锋的，则防御射击损失的修正，仅适用于第一波冲锋。"],
)

add(
    "anxxx.melee_defense_column_shifts", "近战防御数据列偏移表", "dice_lookup",
    src("MK-146_战斗结算表D.png", marker="MK-146", card="战斗结算表 ~2~", rules=["16.6", "19.9"]),
    columns=["掷骰", "结果"],
    title_en="Melee Defensive Column Shifts Chart",
    edition=EDITION_30,
    rows=[
        {"dice": "1-3", "result": "无偏移"},
        {"dice": "4-5", "result": "左移一列"},
        {"dice": "6", "result": "左移两列"},
    ],
)

add(
    "anxxx.assault_melee_results", "突击近战结果表", "matrix",
    src("MK-146_战斗结算表D.png", marker="MK-146", card="战斗结算表 ~2~", rules=["19.9.3", "18.4", "18.10.4", "10.5", "16.5.4"]),
    columns=["结果", "说明"],
    title_en="Assault & Melee Table Results Chart",
    edition=EDITION_30,
    rows=[
        {"result": "空白", "explanation": "步兵突击——“互射”；骑兵冲锋——骑兵反弹(19.9.3)"},
        {"result": "AD#/DD#", "explanation": "攻击或防御单位成为混乱状态，且畏缩指定格。若攻击堆叠已混乱则变为溃退"},
        {"result": "AR/DR", "explanation": "攻击或防御单位溃退"},
        {"result": "AS/DS", "explanation": "攻击或防御单位投降，移出游戏"},
    ],
    notes=[
        "1. 原始（修正前）掷骰为11或12表示进攻部队的指挥官受伤。原始（修正前）掷骰为64或65或66表示防御部队的指挥官受伤(8.2)。",
        "2. 卸下状态的炮兵单位有发生溃退或畏缩的，则直接被消灭(18.4, 18.10.4)。",
        "3. 因溃退，畏缩或反弹而撤退的单位，每退出一个敌方ZOC，损失1点军力(10.5)。",
        "4. 特殊建筑中进行防御的单位不会因畏缩而撤退(16.5.4)。",
        "5. 突击互射-第1轮结果为空白的步兵，回到第4步，开始第2轮战斗。如果第2轮的突击还是空白结果，则结束，没有第3轮。",
    ],
)

# Keep the separate user-scan matrix's committed provenance and values intact.
TABLES.append(json.loads(r'''{
  "id": "anxxx.assault_melee_matrix",
  "title": "突击近战结果矩阵",
  "title_en": "Assault Melee Results Matrix",
  "edition": "30年规则（Réglement des Marie-Louise）· 用户提供的中文战斗结算表",
  "kind": "ratio_dice_matrix",
  "status": "transcribed_needs_proofread",
  "source": {
    "raw": "raw/_proofread/战斗结算表6_矩阵_图包tile42.jpg",
    "card": "战斗结算表 ~6~（Mêlée Results Chart）· 图包内 ObjectStates[42]",
    "marker": "无（~6~ 页未印 MK 编号）",
    "rules": [
      "16.1.1",
      "16.6"
    ],
    "note": "矩阵格值已用图包内 ~6~ 页原卡逐格复读（324 格 + 36 个 Fire-Fight 格），并以规则书战例与行/列单调性双路校验，取证见 review_overrides.json。"
  },
  "columns": [
    "1:3",
    "1:2",
    "1:1.5",
    "1:1",
    "1.5:1",
    "2:1",
    "3:1",
    "4:1",
    "5:1"
  ],
  "ratio_columns": [
    {
      "id": "1:3",
      "numerator": 1,
      "denominator": 3
    },
    {
      "id": "1:2",
      "numerator": 1,
      "denominator": 2
    },
    {
      "id": "1:1.5",
      "numerator": 2,
      "denominator": 3
    },
    {
      "id": "1:1",
      "numerator": 1,
      "denominator": 1
    },
    {
      "id": "1.5:1",
      "numerator": 3,
      "denominator": 2
    },
    {
      "id": "2:1",
      "numerator": 2,
      "denominator": 1
    },
    {
      "id": "3:1",
      "numerator": 3,
      "denominator": 1
    },
    {
      "id": "4:1",
      "numerator": 4,
      "denominator": 1
    },
    {
      "id": "5:1",
      "numerator": 5,
      "denominator": 1
    }
  ],
  "rows": [
    {
      "dice": "11",
      "fire_fight": "AD3",
      "cells": {
        "1:3": "AS",
        "1:2": "AR",
        "1:1.5": "AR",
        "1:1": "AR",
        "1.5:1": "AD3",
        "2:1": "AD2",
        "3:1": "AD2",
        "4:1": "AD1",
        "5:1": "blank"
      }
    },
    {
      "dice": "12",
      "fire_fight": "AD2",
      "cells": {
        "1:3": "AS",
        "1:2": "AR",
        "1:1.5": "AR",
        "1:1": "AR",
        "1.5:1": "AD3",
        "2:1": "AD2",
        "3:1": "AD1",
        "4:1": "blank",
        "5:1": "blank"
      }
    },
    {
      "dice": "13",
      "fire_fight": "AD2",
      "cells": {
        "1:3": "AR",
        "1:2": "AR",
        "1:1.5": "AR",
        "1:1": "AR",
        "1.5:1": "AD2",
        "2:1": "AD2",
        "3:1": "AD1",
        "4:1": "blank",
        "5:1": "DD1"
      }
    },
    {
      "dice": "14",
      "fire_fight": "AD2",
      "cells": {
        "1:3": "AR",
        "1:2": "AR",
        "1:1.5": "AR",
        "1:1": "AD3",
        "1.5:1": "AD2",
        "2:1": "AD1",
        "3:1": "blank",
        "4:1": "blank",
        "5:1": "DD1"
      }
    },
    {
      "dice": "15",
      "fire_fight": "AD2",
      "cells": {
        "1:3": "AR",
        "1:2": "AR",
        "1:1.5": "AD3",
        "1:1": "AD3",
        "1.5:1": "AD2",
        "2:1": "AD1",
        "3:1": "blank",
        "4:1": "blank",
        "5:1": "DD2"
      }
    },
    {
      "dice": "16",
      "fire_fight": "AD1",
      "cells": {
        "1:3": "AR",
        "1:2": "AR",
        "1:1.5": "AD3",
        "1:1": "AD3",
        "1.5:1": "AD1",
        "2:1": "blank",
        "3:1": "blank",
        "4:1": "blank",
        "5:1": "DD2"
      }
    },
    {
      "dice": "21",
      "fire_fight": "AD1",
      "cells": {
        "1:3": "AR",
        "1:2": "AR",
        "1:1.5": "AD3",
        "1:1": "AD2",
        "1.5:1": "AD1",
        "2:1": "blank",
        "3:1": "blank",
        "4:1": "blank",
        "5:1": "DD3"
      }
    },
    {
      "dice": "22",
      "fire_fight": "AD1",
      "cells": {
        "1:3": "AR",
        "1:2": "AD3",
        "1:1.5": "AD2",
        "1:1": "AD2",
        "1.5:1": "AD1",
        "2:1": "blank",
        "3:1": "blank",
        "4:1": "DD1",
        "5:1": "DD3"
      }
    },
    {
      "dice": "23",
      "fire_fight": "AD1",
      "cells": {
        "1:3": "AR",
        "1:2": "AD3",
        "1:1.5": "AD2",
        "1:1": "AD1",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "blank",
        "4:1": "DD1",
        "5:1": "DD3"
      }
    },
    {
      "dice": "24",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AR",
        "1:2": "AD3",
        "1:1.5": "AD2",
        "1:1": "AD1",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "blank",
        "4:1": "DD2",
        "5:1": "DR"
      }
    },
    {
      "dice": "25",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AR",
        "1:2": "AD3",
        "1:1.5": "AD1",
        "1:1": "AD1",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "blank",
        "4:1": "DD2",
        "5:1": "DR"
      }
    },
    {
      "dice": "26",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AR",
        "1:2": "AD3",
        "1:1.5": "AD1",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "blank",
        "4:1": "DD2",
        "5:1": "DR"
      }
    },
    {
      "dice": "31",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AR",
        "1:2": "AD2",
        "1:1.5": "AD1",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "blank",
        "4:1": "DD3",
        "5:1": "DR"
      }
    },
    {
      "dice": "32",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AR",
        "1:2": "AD2",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "DD1",
        "4:1": "DD3",
        "5:1": "DR"
      }
    },
    {
      "dice": "33",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AD3",
        "1:2": "AD1",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "DD1",
        "4:1": "DD3",
        "5:1": "DR"
      }
    },
    {
      "dice": "34",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AD3",
        "1:2": "AD1",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "DD1",
        "4:1": "DD3",
        "5:1": "DR"
      }
    },
    {
      "dice": "35",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AD3",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "DD2",
        "4:1": "DD3",
        "5:1": "DR"
      }
    },
    {
      "dice": "36",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AD3",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "DD2",
        "4:1": "DD3",
        "5:1": "DR"
      }
    },
    {
      "dice": "41",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AD2",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "DD2",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "42",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AD2",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "blank",
        "3:1": "DD3",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "43",
      "fire_fight": "blank",
      "cells": {
        "1:3": "AD2",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "DD1",
        "3:1": "DD3",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "44",
      "fire_fight": "blank",
      "cells": {
        "1:3": "blank",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "DD1",
        "3:1": "DD3",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "45",
      "fire_fight": "blank",
      "cells": {
        "1:3": "blank",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "blank",
        "2:1": "DD1",
        "3:1": "DD3",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "46",
      "fire_fight": "blank",
      "cells": {
        "1:3": "blank",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "DD1",
        "2:1": "DD2",
        "3:1": "DD3",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "51",
      "fire_fight": "blank",
      "cells": {
        "1:3": "blank",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "DD1",
        "2:1": "DD2",
        "3:1": "DR",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "52",
      "fire_fight": "blank",
      "cells": {
        "1:3": "blank",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "DD1",
        "2:1": "DD2",
        "3:1": "DR",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "53",
      "fire_fight": "blank",
      "cells": {
        "1:3": "blank",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "blank",
        "1.5:1": "DD2",
        "2:1": "DD3",
        "3:1": "DR",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "54",
      "fire_fight": "DD1",
      "cells": {
        "1:3": "blank",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "DD1",
        "1.5:1": "DD2",
        "2:1": "DD3",
        "3:1": "DR",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "55",
      "fire_fight": "DD1",
      "cells": {
        "1:3": "blank",
        "1:2": "blank",
        "1:1.5": "blank",
        "1:1": "DD1",
        "1.5:1": "DD2",
        "2:1": "DD3",
        "3:1": "DR",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "56",
      "fire_fight": "DD1",
      "cells": {
        "1:3": "blank",
        "1:2": "blank",
        "1:1.5": "DD1",
        "1:1": "DD1",
        "1.5:1": "DD2",
        "2:1": "DD3",
        "3:1": "DR",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "61",
      "fire_fight": "DD1",
      "cells": {
        "1:3": "blank",
        "1:2": "blank",
        "1:1.5": "DD1",
        "1:1": "DD2",
        "1.5:1": "DD3",
        "2:1": "DR",
        "3:1": "DR",
        "4:1": "DR",
        "5:1": "DR"
      }
    },
    {
      "dice": "62",
      "fire_fight": "DD2",
      "cells": {
        "1:3": "blank",
        "1:2": "DD1",
        "1:1.5": "DD1",
        "1:1": "DD2",
        "1.5:1": "DD3",
        "2:1": "DR",
        "3:1": "DR",
        "4:1": "DR",
        "5:1": "DS"
      }
    },
    {
      "dice": "63",
      "fire_fight": "DD2",
      "cells": {
        "1:3": "blank",
        "1:2": "DD1",
        "1:1.5": "DD2",
        "1:1": "DD2",
        "1.5:1": "DD3",
        "2:1": "DR",
        "3:1": "DR",
        "4:1": "DR",
        "5:1": "DS"
      }
    },
    {
      "dice": "64",
      "fire_fight": "DD2",
      "cells": {
        "1:3": "DD1",
        "1:2": "DD1",
        "1:1.5": "DD2",
        "1:1": "DD3",
        "1.5:1": "DR",
        "2:1": "DR",
        "3:1": "DR",
        "4:1": "DR",
        "5:1": "DS"
      }
    },
    {
      "dice": "65",
      "fire_fight": "DD2",
      "cells": {
        "1:3": "DD1",
        "1:2": "DD2",
        "1:1.5": "DD2",
        "1:1": "DD3",
        "1.5:1": "DR",
        "2:1": "DR",
        "3:1": "DR",
        "4:1": "DS",
        "5:1": "DS"
      }
    },
    {
      "dice": "66",
      "fire_fight": "DD3",
      "cells": {
        "1:3": "DD2",
        "1:2": "DD2",
        "1:1.5": "DD3",
        "1:1": "DR",
        "1.5:1": "DR",
        "2:1": "DR",
        "3:1": "DR",
        "4:1": "DS",
        "5:1": "DS"
      }
    }
  ],
  "notes": [
    "标记为 blank 的单元格是原表明确空白，不是缺失数据。",
    "双方均未投入预备队时使用 Fire-Fight 栏（16.1.1）。",
    "赔率经防御偏移与 Huzzah 偏移后查表，范围限制为 1:3 至 5:1（16.6）。"
  ],
  "footnotes": [
    "原始未修正掷骰为 11 或 12：进攻方指挥官受伤；原始掷骰为 64、65 或 66：防御方指挥官受伤（8.2）。",
    "卸下状态的炮兵单位发生溃退或畏缩时直接被消灭（18.4、18.10.4）。",
    "溃退/畏缩每离开一个敌方 ZOI 格，每堆叠损失 1 点军力（10.5）。",
    "特殊建筑中的防御单位不会因畏缩而撤退（16.5.4）。",
    "第一轮步兵互射结果为空白时进入第二轮；第二轮仍为空白则结束，不进行第三轮。"
  ]
}'''))

add(
    "anxxx.infantry_artillery_melee_mods", "步兵和炮兵近战修正表", "modifier_list",
    src("MK-146_战斗结算表D.png", marker="MK-146", card="战斗结算表 ~2~", rules=["12.11.3", "18.10.1", "16.6.3", "16.6.4", "12.9.7.2", "12.8.4.1", "17.2.4", "19.2.8", "19.2.9", "12.10.9", "16.6.2"]),
    columns=["情况", "修正"],
    title_en="Melee Modifiers for Infantry and Artillery Chart",
    edition=EDITION_30,
    rows=[
        {"condition": "处于混乱状态(12.11.3)", "modifier": "x1/2"},
        {"condition": "处于牵引状态的非道路纵队的炮（不可发起突击）(18.10.1)", "modifier": "x1/2"},
        {"condition": "突击敌方的侧翼(16.6.3)", "modifier": "x2"},
        {"condition": "突击敌方的背后(16.6.4)", "modifier": "X3/2"},
        {"condition": "突击目标为方阵(12.9.7.2)", "modifier": "x3/2"},
        {"condition": "处于散兵阵形(12.8.4.1)", "modifier": "x1/2"},
        {"condition": "兵力损失(17.2.4)", "modifier": "-%"},
        {"condition": "多格阵形单位，部分格参与战斗的。包括横队(19.2.8)，连纵队(19.2.9)，散兵(12.10.9)", "modifier": "近战值/部署的格子数"},
    ],
    notes=["注：当突击或防御一个特殊建筑格，攻方或守方部队至多各使用6点军力于近战结算。当工兵突击且处于堆叠顶部，其突击近战数据偏移1列(16.6.2)。"],
)

add(
    "anxxx.assault_advance", "突击冲进表(16.9.3)", "dice_lookup",
    src("MK-146_战斗结算表D.png", marker="MK-146", card="战斗结算表 ~2~", rules=["16.9.3"]),
    columns=["掷骰", "结果"],
    title_en="Assault Advance Table (16.9.3)",
    edition=EDITION_30,
    rows=[
        {"dice": "1", "result": "推进1格"},
        {"dice": "2", "result": "推进2格"},
        {"dice": "3", "result": "推进2格"},
        {"dice": "4-6", "result": "无推进"},
    ],
)

# ---------------------------------------------------------------------------
# 9. 随机事件表（MK-147 实际图）
# ---------------------------------------------------------------------------
add(
    "moscowa.random_events_french", "法军随机事件表", "dice_lookup",
    src("MK-147_近战火力表.png", marker="MK-147", card="French / Russian Random Events Chart"),
    columns=["掷骰", "事件"],
    title_en="French Random Events Chart",
    edition=EDITION_EN,
    rows=[
        {"dice": "11-16", "title": "The Torpid Napoléon", "text": "Napoléon is not feeling well.", "effect": "Zero Command Points are received at the Army Leader Level."},
        {"dice": "21-23", "title": "Murat Impetuous", "text": "Murat decides the moment has come and launches a Grande Charge à outrance, but only if the current turn is later than 9:00 AM. Murat generates a bonus Command Point for himself in addition to his regular one. He and any cavalry units he is stacked with form a MU that turn. The units of the MU, including Murat, must charge the nearest enemy units which are eligible targets and are not in General Order terrain. If Murat is not stacked with any cavalry then he must immediately, and in a direct fashion as possible, move to the nearest friendly cavalry units and form a MU for the Charge. Murat forms a MU in this manner every turn until a Charge is launched. Murat must remain stacked with the cavalry units participating until the Charge and any resulting Mêlée is resolved. Ignore this event if Murat is not on the map because of a Leader Casualty.", "effect": "In any event, one Command Point is received at the Army Leader Level.", "note": "NOTE: Players using the Réglement de l'An XXX will have Murat launch a Grand Charge with any cavalry units stacked with or adjacent to Murat."},
        {"dice": "24-46", "title": "Napoléon in Command", "text": "Napoléon feels well enough to climb the Shevardino redoubt for a better view.", "effect": "One Command Point is received at the Army Leader Level."},
        {"dice": "51-63", "title": "Guard Artillery Released", "text": "Sorbier fumes \"This should have been done an hour ago!\" The Artillerie de la Garde is released (E5.3.6.2).", "effect": "In any event, one Command Point is received at the Army Leader Level."},
        {"dice": "64-65", "title": "Guard Cavalry Released", "text": "The Cavalerie de la Garde is released, but only if the current turn is later than 12 noon.", "effect": "In any event, one Command Point is received at the Army Leader Level."},
        {"dice": "66", "title": "Guard Infantry Released", "text": "The first time a 66 is rolled after the 12:00 noon turn the Young Guard is released. On turns following the release of the Young Guard if a 66 is again rolled the Old Guard is released. Also, regardless of the current time, Napoléon may move during the Leader Chit this turn. Young Guard Released: Mortier edges closer to the battle under the pretext of dressing the ranks. Napoléon tired of admonishing the eager Maréchal says \"Let them go.\" The Young Guard is released. The Young Guard includes the 1st Division and 2nd Division de la Jeune Garde and the Légion de la Vistule. Old Guard Released: The time has come to end this accursed war in a single bold stroke. The Vieille Garde is released.", "effect": "In any event, two Command Points are received at the Army Leader Level."},
    ],
)

add(
    "moscowa.random_events_russian", "俄军随机事件表", "dice_lookup",
    src("MK-147_近战火力表.png", marker="MK-147", card="French / Russian Random Events Chart"),
    columns=["掷骰", "事件"],
    title_en="Russian Random Events Chart",
    edition=EDITION_EN,
    rows=[
        {"dice": "11-13", "title": "Kutuzov", "text": "In a snit Kutuzov overrules Barclay de Tolly.", "effect": "Zero Command Points received at the combined Army Leader Level."},
        {"dice": "14-16", "title": "Kutaisov Suicidal", "text": "Kutaisov has a premonition of his demise. At the beginning of the Assault Segment, Kutaisov must move to any friendly hex, of the Russian player's choice, which is being assaulted. Kutaisov does not spend MP's to move. Just pick him up and move him to the desired hex. If no such hex exists ignore this result. Ignore this event if Kutaisov is not currently on the map due to a Leader Casualty.", "effect": "In any event One Command Point is received at the combined Army Leader Level."},
        {"dice": "21-23", "title": "Uvarov's Feint", "text": "Against Clausewitz's better judgment Uvarov launches his attack against the French left. This event may only occur if the current turn is 12:00 PM or later. At the Russian player's option he may ignore this event if the French have any units north of the Nikolaev stream. If Uvarov's feint is active, in addition to the one Army Leader Level CP received the Russians receive a bonus CP, every turn, for the following three hours (i.e the next nine turns) which must be spent to form a MU with Uvarov's 1st Reserve Cavalry Corps. During that time Uvarov and the 1st Reserve Cavalry Corps, and Platov and at least 7 Cossack regiments must move to and remain on the French (west) side of the Kalocha. This result may only occur once during the course of the battle. Treat subsequent events as a Barclay de Tolly in Command result. Ignore this event if Uvarov is not currently on the map due to a Leader Casualty.", "effect": "In any event, one Command Point is received at the combined Army Leader Level."},
        {"dice": "24-36", "title": "Barclay de Tolly in Command", "text": "Frustrated with Prince Kutuzov's inactivity Barclay is in command.", "effect": "One Command Point is received at the combined Army Leader Level."},
        {"dice": "41-53", "title": "Counterattack", "text": "The Russians decide it's time for a counterattack. The army commanders, Barclay de Tolly and Bagration each may create a single Corps sized MU for the current turn only per the usual command rules. That is a corps commander must be Activated in order to form a corps sized MU.", "effect": "Two Command Points are received at the combined Army Leader Level."},
        {"dice": "54-63", "title": "Reserve Batteries Released", "text": "More artillery is needed in the line of battle. Three batteries may be released from the artillery reserve. The batteries may come from either army.", "effect": "One Command Point is received at the combined Army Leader Level."},
        {"dice": "64-66", "title": "Reserve Artillery Released", "text": "If Kutaisov is still alive the entire Russian reserve artillery of both armies is released. If Kutaisov is not alive ignore this result.", "effect": "In any event, two Command Points are received at the combined Army Leader Level."},
    ],
)

# ---------------------------------------------------------------------------
# 10. 士气等级轨（法/俄）
# ---------------------------------------------------------------------------
add(
    "moscowa.morale_track_french", "法军士气等级轨", "mixed",
    src("x_4896CCD0.png", card="FRENCH MORALE LEVEL TRACK", note="存档内未命名大图块，pos(-78.5,-122.2)"),
    title_en="French Morale Level Track",
    edition=EDITION_MOD,
    rows=[
        {"table": "corps", "corps": "I Corps", "battalions": "76", "level0": "0-15", "level1": "16-30", "level2": "31-45", "level3": "46+"},
        {"table": "corps", "corps": "III Corps", "battalions": "28", "level0": "0-5", "level1": "6-11", "level2": "12-16", "level3": "17+"},
        {"table": "corps", "corps": "IV Corps", "battalions": "37", "level0": "0-7", "level1": "8-14", "level2": "15-22", "level3": "23+"},
        {"table": "corps", "corps": "V Corps", "battalions": "18", "level0": "0-3", "level1": "4-7", "level2": "8-10", "level3": "11+"},
        {"table": "corps", "corps": "VIII Corps", "battalions": "15", "level0": "0-3", "level1": "4-6", "level2": "7-9", "level3": "10+"},
        {"table": "corps", "corps": "Jeune Garde", "battalions": "20", "level0": "0-4", "level1": "5-8", "level2": "9-12", "level3": "13+"},
        {"table": "corps", "corps": "Vielle Garde", "battalions": "10", "level0": "0-2", "level1": "3-4", "level2": "5-6", "level3": "7+"},
        {"table": "modifiers", "side": "French Modifiers", "level0": "0", "level1": "0", "level2": "-3", "level3": "-6"},
        {"table": "modifiers", "side": "French Allies Modifiers", "level0": "0", "level1": "-1", "level2": "-3", "level3": "-6"},
    ],
    notes=["原图拼写为 Vielle Garde；修正表为原图数值。"],
)

add(
    "moscowa.morale_track_russian", "俄军士气等级轨", "mixed",
    src("x_2C808327.png", card="RUSSIAN MORALE LEVEL TRACK", note="存档内未命名大图块，pos(130.6,-120.3)"),
    title_en="Russian Morale Level Track",
    edition=EDITION_MOD,
    rows=[
        {"table": "corps", "corps": "II Corps", "battalions": "24", "level0": "0-4", "level1": "5-9", "level2": "10-14", "level3": "15+"},
        {"table": "corps", "corps": "III Corps", "battalions": "25", "level0": "0-5", "level1": "6-10", "level2": "11-15", "level3": "16+"},
        {"table": "corps", "corps": "IV Corps", "battalions": "24", "level0": "0-4", "level1": "5-9", "level2": "10-14", "level3": "15+"},
        {"table": "corps", "corps": "V Corps", "battalions": "22", "level0": "0-4", "level1": "5-8", "level2": "9-13", "level3": "14+"},
        {"table": "corps", "corps": "VI Corps", "battalions": "24", "level0": "0-4", "level1": "5-9", "level2": "10-14", "level3": "15+"},
        {"table": "corps", "corps": "VII Corps", "battalions": "24", "level0": "0-4", "level1": "5-9", "level2": "10-14", "level3": "15+"},
        {"table": "corps", "corps": "VIII Corps", "battalions": "35", "level0": "0-7", "level1": "8-14", "level2": "15-21", "level3": "22+"},
        {"table": "corps", "corps": "Moscow Militia", "battalions": "8", "level0": "0-1", "level1": "2-3", "level2": "4", "level3": "5+"},
        {"table": "modifiers", "side": "Morale Check Modifiers", "level0": "0", "level1": "0", "level2": "-3", "level3": "-6"},
    ],
)

# ---------------------------------------------------------------------------
# 11. 英文原版卡中中文辅助表卡未收的细表（保留英文原文）
# ---------------------------------------------------------------------------
add(
    "anxxx.roll_to_close_en", "Roll to Close Modifiers Chart (16.4)", "mixed",
    src("MK-148_指挥跨度卡俄.png", marker="MK-148", card="Assault & Melee Tables", rules=["16.4", "16.5"]),
    title_en="Roll to Close Modifiers Chart (16.4)",
    edition=EDITION_EN,
    rows=[
        {"table": "distance", "distance": "6", "british": "0", "prussian": "0", "french": "+3"},
        {"table": "distance", "distance": "5", "british": "0", "prussian": "0", "french": "0"},
        {"table": "distance", "distance": "4", "british": "0", "prussian": "0", "french": "-3"},
        {"table": "distance", "distance": "3", "british": "-3", "prussian": "-6", "french": "-6"},
        {"table": "distance", "distance": "2", "british": "-6", "prussian": "-9", "french": "-9"},
        {"table": "distance", "distance": "1 (adjacent)", "british": "-12", "prussian": "-12", "french": "-12"},
        {"table": "modifier", "condition": "Modifiers from the General Morale Check Modifiers Chart", "modifier": "+/-N"},
        {"table": "modifier", "condition": "If units using the British or Prussian Method are in Column formation when they declare an Assault (16.4.2)", "modifier": "-6"},
        {"table": "modifier", "condition": "If the target of the Assault is on higher ground", "modifier": "-3"},
        {"table": "modifier", "condition": "If the target hex has 2 or less increments of infantry and no artillery increments and the Assaulting units have 4 or more", "modifier": "+9"},
        {"table": "modifier", "condition": "If the target hex has 4 or more increments of infantry and the Assaulting units have 2 or less", "modifier": "-9"},
        {"table": "modifier", "condition": "Target is prone (12.13.7)", "modifier": "-6"},
    ],
    notes=[
        "1. Distance from the Assaulting stack to the nearest enemy combat unit.",
        "2. The British Method applies to the British, KGL, Portuguese and Hanoverian units.",
        "3. The Prussian Method applies to Russians, Prussians and Saxons prior to 1810, to Austrians prior to 1807 and to the Spanish throughout the period.",
        "4. The French Method is used in all other cases.",
        "Note: Negative modifiers do not apply to elite units (21.3.2).",
    ],
)

add(
    "anxxx.roll_to_stand_vs_assault_en", "Roll to Stand vs. Assault Modifiers Chart (16.5)", "modifier_list",
    src("MK-148_指挥跨度卡俄.png", marker="MK-148", card="Assault & Melee Tables", rules=["16.5"]),
    title_en="Roll to Stand vs. Assault Modifiers Chart (16.5)",
    edition=EDITION_EN,
    rows=[
        {"condition": "If all Assaulting units are Assaulting across stream hexsides", "modifier": "+3"},
        {"condition": "If the Assaulting units are on higher ground", "modifier": "-3"},
        {"condition": "If the Defending units are on higher ground", "modifier": "+3"},
        {"condition": "If units in the target hex have 2 or less increments of infantry and no artillery increments and the Assaulting units have 4 or more increments", "modifier": "-9"},
        {"condition": "If units in the target hex have 4 or more increments of infantry and the Assaulting units have 2 or less increments", "modifier": "+9"},
        {"condition": "Target of French Old Guard Charge (16.9)", "modifier": "-6"},
        {"condition": "The Defending units are Skirmishers which could not Retreat Before Assault (16.3.3)", "modifier": "-6"},
        {"condition": "From the Assault Odds Morale Check Chart", "modifier": "+/-N"},
        {"condition": "Modifiers from the General Morale Check Chart", "modifier": "+/-N"},
    ],
    notes=["Note: Negative modifiers do not apply to elite units (21.3.2)."],
)

add(
    "anxxx.assault_odds_morale_check", "Assault Odds Morale Check Chart (16.5.1)", "matrix",
    src("MK-148_指挥跨度卡俄.png", marker="MK-148", card="Assault & Melee Tables", rules=["16.5.1"]),
    columns=["ODDS ASSAULTING THE TARGET HEX", "MORALE CHECK MODIFIER"],
    title_en="Assault Odds Morale Check Chart (16.5.1)",
    edition=EDITION_EN,
    rows=[
        {"odds": "1:1", "modifier": "0"},
        {"odds": "2:1*", "modifier": "-3"},
        {"odds": "3:1**", "modifier": "-9"},
        {"odds": "4:1***", "modifier": "-18"},
        {"odds": "5:1", "modifier": "-24"},
        {"odds": "6:1", "modifier": "-30"},
    ],
    notes=[
        "Regardless of the actual number of hexes from which the defender is assaulted, units attacking exclusively through flank or rear hexes use the row indicated below:",
        "* Use these odds if Assaulted exclusively from the flank",
        "** Use these odds if Assaulted exclusively from the rear",
        "*** Use these odds if Assaulted exclusively from flank and rear",
    ],
)

add(
    "anxxx.roll_to_stand_vs_cavalry_charge_en", "Roll to Stand vs. Cavalry Charge Modifiers Chart (19.6)", "modifier_list",
    src("MK-139_地形效果表.png", marker="MK-139", card="Assault & Melee Table Results / Movement Point Cost Modifiers / Formation Change Cost / General Morale Check Modifiers / Stacking Violation Results", rules=["19.6"]),
    title_en="Roll to Stand vs. Cavalry Charge Modifiers Chart (19.6)",
    edition=EDITION_EN,
    rows=[
        {"condition": "If Charged from the rear", "modifier": "-6"},
        {"condition": "If Charged from the flank", "modifier": "-12"},
        {"condition": "If Charged by light cavalry^1", "modifier": "-3"},
        {"condition": "If Charged by lancers^1", "modifier": "-6"},
        {"condition": "If Charged by heavy cavalry^1", "modifier": "-9"},
        {"condition": "If Charged by armored cavalry^1", "modifier": "-12"},
        {"condition": "If Charged by light and heavy cavalry^1", "modifier": "-12"},
        {"condition": "Modifiers from General Morale Check Chart", "modifier": "+/-N"},
        {"condition": "If the Charging cavalry is on higher ground", "modifier": "-3"},
        {"condition": "If Charging across a stream hexside", "modifier": "+6"},
        {"condition": "When the Target has an Assault marker (16.2.6.1)", "modifier": "-12"},
    ],
    notes=[
        "1. These modifiers are not cumulative with each other. Use the worst modifier, for the target, if more than one applies.",
        "Note: Negative modifiers do not apply to elite units (21.3.2).",
    ],
)

# ---------------------------------------------------------------------------
# 12. fire.lua-compatible export of anxxx.fire_combat
#     columns = ascending odds ratios; rows[11..66][column_id] = explicit cell
# ---------------------------------------------------------------------------
def _parse_ratio(label):
    a, b = label.split("-")
    return float(a), float(b)


def _ratio(num, den):
    from fractions import Fraction
    fr = Fraction(str(num)) / Fraction(str(den))
    return fr.numerator, fr.denominator


def build_fire_lua_table():
    ft = next(t for t in TABLES if t["id"] == "anxxx.fire_combat")
    cols = []
    for i, row in enumerate(ft["rows"], 1):
        a, b = _parse_ratio(row["odds"])
        num, den = _ratio(a, b)
        cols.append({"id": f"odds_{row['odds']}", "numerator": num, "denominator": den})
    # verify strictly ascending
    for prev, cur in zip(cols, cols[1:]):
        assert cur["numerator"] * prev["denominator"] > prev["numerator"] * cur["denominator"], (prev, cur)

    def expand(rng):
        if "-" in rng:
            lo, hi = rng.split("-")
            return range(int(lo), int(hi) + 1)
        return range(int(rng), int(rng) + 1)

    rows = {}
    for d in range(11, 67):
        if (d // 10) < 1 or (d // 10) > 6 or (d % 10) < 1 or (d % 10) > 6:
            continue
        rows[str(d)] = {}
    for col, srcrow in zip(cols, ft["rows"]):
        covered = {}
        for loss_col, rng in srcrow["cells"].items():
            if rng == "-":
                continue
            for d in expand(rng):
                assert d not in covered, (col["id"], d, covered[d], loss_col)
                covered[d] = int(loss_col)
        for d in range(11, 67):
            if (d // 10) < 1 or (d // 10) > 6 or (d % 10) < 1 or (d % 10) > 6:
                continue
            if d in covered:
                n = covered[d]
                rows[str(d)][col["id"]] = {
                    "kind": "result", "code": f"LOSS-{n}",
                    "effects": {"losses": n},
                }
            else:
                rows[str(d)][col["id"]] = {
                    "kind": "no_loss", "code": "NO_LOSS", "losses": 0,
                    "effects": {"losses": 0},
                }
    return {
        "id": "anxxx.fire_combat",
        "version": "30n11-zh-card-MK143",
        "note": "Derived from anxxx.fire_combat.json; uncovered dice rolls explicitly marked no_loss (blank cells in source are '-' impossible loss columns, not missing data).",
        "columns": cols,
        "rows": rows,
    }


apply_reviews(TABLES, HERE)


def verify_melee_matrix_against_lua(tables, directory):
    """Keep the matrix JSON and the engine's inline melee table in lockstep.

    The TTS build embeds tables/db/anxxx.assault_melee.lua, while tools and
    docs read the matrix JSON; a silent divergence would ship two different
    charts, so every cell and every Fire-Fight entry is compared here.
    """
    import re

    lua_path = os.path.join(directory, "db", "anxxx.assault_melee.lua")
    with open(lua_path, encoding="utf-8") as fh:
        lua = fh.read()
    lua_rows = {}
    for match in re.finditer(r"\[(\d{2})\]\s*=\s*\{([^{}]*)\}", lua):
        lua_rows[match.group(1)] = re.findall(r'"([^"]*)"', match.group(2))
    lua_fire_fight = {
        match.group(1): match.group(2)
        for match in re.finditer(r"\[(\d{2})\]\s*=\s*\"([^\"]+)\",", lua)
    }
    matrix = next(t for t in tables if t["id"] == "anxxx.assault_melee_matrix")
    columns = matrix["columns"]
    assert len(lua_rows) == len(matrix["rows"]) == 36, "melee matrix rows differ from the inline table"
    for row in matrix["rows"]:
        dice = row["dice"]
        expected = lua_rows.get(dice)
        assert expected is not None, f"melee matrix row {dice} missing in inline table"
        actual = [
            "blank" if code == "-" else code
            for code in expected
        ]
        assert len(actual) == len(columns), f"melee matrix row {dice} width differs"
        for column, lua_code in zip(columns, actual):
            assert row["cells"][column] == lua_code, f"melee matrix {dice}/{column} differs from the inline table"
        assert row["fire_fight"] == lua_fire_fight[dice], f"melee matrix Fire-Fight {dice} differs from the inline table"


verify_melee_matrix_against_lua(TABLES, HERE)
FIRE_LUA = build_fire_lua_table()

# ---------------------------------------------------------------------------
# Write JSON files
# ---------------------------------------------------------------------------
index = []
ids = set()
for t in TABLES:
    if t["id"] in ids:
        raise SystemExit(f"duplicate table id: {t['id']}")
    ids.add(t["id"])
    with open(os.path.join(DB_DIR, t["id"] + ".json"), "w", encoding="utf-8") as fh:
        json.dump(t, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
    index.append({
        "id": t["id"], "title": t["title"], "title_en": t["title_en"],
        "kind": t["kind"], "edition": t["edition"], "status": t["status"],
        "source": t["source"], "row_count": len(t["rows"]),
        "file": f"db/{t['id']}.json",
    })
    if "review" in t:
        index[-1]["review"] = t["review"]

statuses = {t["status"] for t in TABLES}
index_status = next(iter(statuses)) if len(statuses) == 1 else "partially_proofread"
with open(os.path.join(HERE, "index.json"), "w", encoding="utf-8") as fh:
    json.dump({"schema": "tables-db-v1", "status": index_status, "tables": index}, fh, ensure_ascii=False, indent=2)
    fh.write("\n")

with open(os.path.join(DB_DIR, "anxxx.fire_combat.lua_table.json"), "w", encoding="utf-8") as fh:
    json.dump(FIRE_LUA, fh, ensure_ascii=False, indent=2)
    fh.write("\n")

# ---------------------------------------------------------------------------
# SQLite mirror
# ---------------------------------------------------------------------------
db_path = os.path.join(HERE, "tables.sqlite")
if os.path.exists(db_path):
    os.remove(db_path)
con = sqlite3.connect(db_path)
cur = con.cursor()
cur.executescript("""
CREATE TABLE tables (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  title_en TEXT,
  edition TEXT,
  kind TEXT NOT NULL,
  status TEXT NOT NULL,
  source_raw TEXT,
  source_page INTEGER,
  source_marker TEXT,
  rules TEXT,
  row_count INTEGER NOT NULL,
  json_file TEXT NOT NULL
);
CREATE TABLE rows (
  table_id TEXT NOT NULL,
  row_index INTEGER NOT NULL,
  row_key TEXT,
  row_json TEXT NOT NULL,
  PRIMARY KEY (table_id, row_index)
);
""")
for t in TABLES:
    rules = t["source"].get("rules") or []
    cur.execute(
        "INSERT INTO tables VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
        (t["id"], t["title"], t["title_en"], t["edition"], t["kind"], t["status"],
         t["source"].get("raw"), t["source"].get("page"), t["source"].get("marker"),
         ",".join(rules), len(t["rows"]), f"db/{t['id']}.json"),
    )
    for i, row in enumerate(t["rows"]):
        key = row.get("key") or row.get("odds") or row.get("condition") or row.get("terrain") or row.get("unit") or row.get("charge") or row.get("dice") or row.get("corps") or row.get("formation") or row.get("nationality") or row.get("band") or row.get("unit_type") or row.get("distance") or row.get("chain") or str(i)
        cur.execute("INSERT INTO rows VALUES (?,?,?,?)", (t["id"], i, str(key), json.dumps(row, ensure_ascii=False)))
con.commit()
con.close()
print(f"built {len(TABLES)} tables -> {DB_DIR}")
print(f"sqlite: {db_path}")