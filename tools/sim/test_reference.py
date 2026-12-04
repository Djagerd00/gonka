"""pytest for the Python reference models (run in CI: python -m pytest tools/sim).

These models are what the GDScript constants were tuned with; if a constant changes
in scripts/vehicles/*.gd, change it here too and keep these tests green.
"""
import json
import pathlib

from vehicle_model_ref import CARS, Model
from handling_ref import corner_test
from track_check import analyse

ROOT = pathlib.Path(__file__).resolve().parents[2]


def test_every_table_car_meets_its_numbers():
    for name, mass, top, t100 in CARS:
        m = Model(mass, top, t100)
        rt, vmax, _ = m.run(70)
        assert abs(rt - t100) / t100 < 0.02, name
        assert abs(vmax - top) / top < 0.02, name


def test_ninety_degree_corner_40_60_kmh():
    for kmh in (40, 50, 60):
        r = corner_test(kmh)
        assert r["t90"] is not None and r["t90"] < 3.0, r
        assert r["max_beta"] < 10.0, r


def test_handbrake_drift_is_bounded():
    r = corner_test(50, handbrake_time=0.6)
    assert r["max_beta"] < 60.0, r


def test_test_track_geometry():
    data = json.loads((ROOT / "data/maps/test_track.json").read_text())
    road = data["roads"][0]
    length, prof = analyse([tuple(p) for p in road["points"]], road["closed"])
    assert 600 < length < 720
    assert min(p[1] for p in prof) > 25.0
    assert max(p[3] for p in prof) < 0.08
