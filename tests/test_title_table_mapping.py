"""作品表「键映射覆盖率」守卫（T21 的静态一半）。

Lua 侧（`titles/moscowa/rules/fire_defense.lua`）在运行时对每一处缺映射都显式报缺；
本用例在**构建期**把同一件事再钉一遍：已入库的表 JSON 与作品侧键映射数据必须逐项对得上，
避免「表里出现了新列名／新行标签，而 Lua 侧还没登记」这种只能在实战中才发现的静默缺口。

只读结构（列名、行标签）与 Lua 数据文件的字面量，不含任何表值、格号或算子内容。
"""

import json
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
TABLE_PATH = ROOT / "tables" / "db" / "moscowa.fire_defense.json"
TERRAIN_PATH = ROOT / "titles" / "moscowa" / "tables" / "terrain.lua"
KEYS_PATH = ROOT / "titles" / "moscowa" / "tables" / "fire_defense_keys.lua"


def read_text(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8")


def lua_block(text: str, name: str) -> str:
    """取出 `name = { ... }` 的花括号块（这些块内没有嵌套花括号）。"""
    match = re.search(rf"\b{name}\s*=\s*\{{(.*?)\}}", text, re.S)
    if match is None:
        raise AssertionError(f"Lua 数据里找不到区块 {name}")
    return match.group(1)


def lua_string_keys(block: str) -> set:
    """块内 `["标签"] = ...` 形式的键。"""
    return set(re.findall(r'\["([^"]+)"\]', block))


class TitleFireDefenseMapping(unittest.TestCase):
    def setUp(self):
        self.table = json.loads(read_text(TABLE_PATH))
        self.terrain = read_text(TERRAIN_PATH)
        self.keys = read_text(KEYS_PATH)
        self.columns = list(self.table["columns"])
        self.rows = list(self.table["rows"])

    def test_table_shape_is_a_matrix_with_rows(self):
        self.assertEqual(self.table.get("kind"), "matrix")
        self.assertTrue(self.table.get("id"))
        self.assertTrue(self.table.get("status"))
        self.assertGreater(len(self.columns), 0)
        self.assertGreater(len(self.rows), 0)
        for row in self.rows:
            self.assertTrue(row.get("group"), "每行都要有兵种分组标签")
            self.assertTrue(row.get("formation"), "每行都要有阵型／状态标签")
            self.assertGreater(len(row.get("cells") or {}), 0, "每行至少要有一个单元格")

    def test_every_table_column_maps_to_a_terrain_code(self):
        mapped = set(re.findall(r'fire_defense_column\s*=\s*"([^"]+)"', self.terrain))
        for column in self.columns:
            self.assertIn(
                column, mapped,
                f"表里出现列名「{column}」，但 titles/moscowa/tables/terrain.lua 里没有任何地形代码映射到它",
            )

    def test_no_terrain_column_label_is_invented(self):
        mapped = set(re.findall(r'fire_defense_column\s*=\s*"([^"]+)"', self.terrain))
        for column in sorted(mapped):
            self.assertIn(
                column, self.columns,
                f"terrain.lua 里登记了列名「{column}」，但表 JSON 的 columns 里没有它（标签必须逐字一致）",
            )

    def test_every_table_row_label_is_mapped(self):
        groups = lua_string_keys(lua_block(self.keys, "personnel"))
        formations = lua_string_keys(lua_block(self.keys, "formation"))
        formations |= lua_string_keys(lua_block(self.keys, "suffix"))
        for row in self.rows:
            self.assertIn(
                row["group"], groups,
                f"表里出现兵种分组「{row['group']}」，但 fire_defense_keys.lua 的 personnel 没登记",
            )
            self.assertIn(
                row["formation"], formations,
                f"表里出现阵型／状态「{row['formation']}」，但 fire_defense_keys.lua 的 formation／suffix 都没登记",
            )

    def test_no_mapping_entry_is_dead(self):
        row_formations = {row["formation"] for row in self.rows}
        row_groups = {row["group"] for row in self.rows}
        for label in sorted(lua_string_keys(lua_block(self.keys, "personnel"))):
            self.assertIn(label, row_groups, f"personnel 里的「{label}」在表里没有对应行")
        for name in ("formation", "suffix"):
            for label in sorted(lua_string_keys(lua_block(self.keys, name))):
                self.assertIn(label, row_formations, f"{name} 里的「{label}」在表里没有对应行")

    def test_suffix_labels_are_distinct_from_formation_labels(self):
        formations = lua_string_keys(lua_block(self.keys, "formation"))
        suffixes = lua_string_keys(lua_block(self.keys, "suffix"))
        self.assertEqual(formations & suffixes, set(), "同一个标签不能既是阵型行又是状态行")

    def test_row_suffix_values_are_non_empty_strings(self):
        suffix_block = lua_block(self.keys, "suffix")
        keys = lua_string_keys(suffix_block)
        values = re.findall(r'\["[^"]+"\]\s*=\s*"([^"]*)"', suffix_block)
        self.assertEqual(len(values), len(keys), "suffix 块的每个键都要有字符串取值")
        for value in values:
            self.assertTrue(value, "row_suffix 必须是非空字符串（通规契约要求）")


if __name__ == "__main__":
    unittest.main()
