import json
import tempfile
import unittest
from pathlib import Path

from statera import ProjectError, load_csin, normalize_project, save_csin


class ProjectFormatTests(unittest.TestCase):
    def test_legacy_project_is_migrated_and_extensions_survive(self):
        project = normalize_project({
            "components": [{
                "type": "R",
                "name": "R1",
                "value": 1000,
                "x": 10,
                "y": 20,
                "future_kirho_field": "keep me",
            }],
            "wires": [{"x1": 0, "y1": 0, "x2": 10, "y2": 20}],
        })
        self.assertEqual(project["version"], "2.0")
        self.assertEqual(project["sheets"][0]["name"], "Sheet 1")
        self.assertEqual(
            project["sheets"][0]["components"][0]["future_kirho_field"],
            "keep me",
        )

    def test_round_trip(self):
        project = {"version": "2.0", "sheets": [{"components": [], "wires": []}]}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "circuit.csin"
            save_csin(project, path)
            self.assertEqual(load_csin(path)["version"], "2.0")
            self.assertEqual(json.loads(path.read_text())["sheets"][0]["name"], "Sheet 1")

    def test_missing_component_type_is_rejected(self):
        with self.assertRaises(ProjectError):
            normalize_project({
                "sheets": [{
                    "components": [{"name": "R1"}],
                    "wires": [],
                }]
            })
