import json
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class AssaultTableDataTests(unittest.TestCase):
    def test_melee_matrix_has_all_explicit_cells_and_index_entry(self):
        path = ROOT / "tables" / "db" / "anxxx.assault_melee_matrix.json"
        table = json.loads(path.read_text(encoding="utf-8"))
        self.assertEqual(table["kind"], "ratio_dice_matrix")
        self.assertEqual(len(table["rows"]), 36)
        self.assertEqual(len(table["columns"]), 9)
        self.assertEqual(len(table["ratio_columns"]), 9)
        for row in table["rows"]:
            self.assertEqual(set(row["cells"]), set(table["columns"]))
            self.assertIn(row["fire_fight"], {"blank", "AD1", "AD2", "AD3", "DD1", "DD2", "DD3"})
            for cell in row["cells"].values():
                self.assertIn(cell, {"blank", "AS", "AR", "DR", "DS",
                                     "AD1", "AD2", "AD3", "DD1", "DD2", "DD3"})
        self.assertEqual(table["rows"][0]["cells"]["1:3"], "AS")
        self.assertEqual(table["rows"][-1]["cells"]["5:1"], "DS")
        self.assertEqual(table["rows"][0]["fire_fight"], "AD3")
        self.assertEqual(table["rows"][-1]["fire_fight"], "DD3")

        index = json.loads((ROOT / "tables" / "index.json").read_text(encoding="utf-8"))
        matches = [entry for entry in index["tables"] if entry["id"] == table["id"]]
        self.assertEqual(len(matches), 1)
        self.assertEqual(matches[0]["row_count"], 36)

    def test_uploaded_chart_modifier_rows_match_transcription(self):
        close = json.loads((ROOT / "tables" / "db" / "anxxx.roll_to_close_en.json").read_text(encoding="utf-8"))
        distance = {row["distance"]: row for row in close["rows"] if row.get("table") == "distance"}
        self.assertEqual(distance["6"]["french"], "+3")
        self.assertEqual(distance["4"]["french"], "-3")
        self.assertTrue(any(row.get("modifier") == "-6" and "prone" in row.get("condition", "").lower()
                            for row in close["rows"]))

        odds = json.loads((ROOT / "tables" / "db" / "anxxx.assault_odds_morale_check.json").read_text(encoding="utf-8"))
        self.assertEqual(odds["rows"][0], {"odds": "1:1", "modifier": "0"})
        self.assertEqual(odds["rows"][-1], {"odds": "6:1", "modifier": "-30"})


if __name__ == "__main__":
    unittest.main()
