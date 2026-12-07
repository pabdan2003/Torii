"""Exercise the real Moon demo schematic in an offscreen test window."""
import json
import os
from pathlib import Path
from queue import Queue
import sys
from tempfile import TemporaryDirectory
from threading import Event, Thread
from traceback import print_exception
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from PyQt6.QtCore import QTimer
from PyQt6.QtWidgets import QApplication, QMessageBox

source = os.environ.get("MOON_SOURCE_DIR")
if not source or not (Path(source) / "moon/ui/torii_bridge.py").is_file():
    raise SystemExit("Set MOON_SOURCE_DIR to a Moon checkout that includes the Torii bridge.")
sys.path.insert(0, str(Path(source).resolve()))
from main import MainWindow
from moon.engine.mna import MNASolver
from moon.ui import torii_bridge

app = QApplication([])
directory = TemporaryDirectory()
torii_bridge.PORT = 0
torii_bridge.CONNECTION_FILE = Path(directory.name) / "moon" / "connection"
window = MainWindow()
bridge = window._torii_bridge
result = Queue()
original = window.scene
initial = len(original.components)
assert initial > 0
choices = iter((QMessageBox.StandardButton.No, QMessageBox.StandardButton.Yes,
                QMessageBox.StandardButton.No, QMessageBox.StandardButton.Yes,
                QMessageBox.StandardButton.No, QMessageBox.StandardButton.Yes))
seen = set()
fixture = os.environ.get("TORII_MOON_FIXTURE_DIR")


def answer_confirmation():
    for widget in QApplication.topLevelWidgets():
        if isinstance(widget, QMessageBox) and widget.isVisible() and widget not in seen:
            seen.add(widget)
            choice = QMessageBox.StandardButton.Yes if fixture else next(choices)
            widget.button(choice).click()


def request(action, token, payload=None, **headers):
    port = bridge.server.server_port
    req = Request(f"http://127.0.0.1:{port}/v1/action",
                  data=json.dumps({"action": action, **(payload or {})}).encode(),
                  headers={"Authorization": "Bearer " + token, "Content-Type": "application/json", **headers})
    with urlopen(req, timeout=8) as response:
        return json.load(response)


def checks():
    try:
        connection = torii_bridge.CONNECTION_FILE
        assert connection.read_text() == bridge.token
        assert connection.stat().st_mode & 0o777 == 0o600
        assert connection.stat().st_uid == os.getuid()
        try:
            request("inspect", bridge.token, Origin="https://example.org")
        except HTTPError as error:
            assert error.code == 403
        else:
            raise AssertionError("La conexión aceptó una petición web")
        try:
            request("inspect", "wrong")
        except HTTPError as error:
            assert error.code == 401
        else:
            raise AssertionError("La acción aceptó un código inválido")
        before = request("inspect", bridge.token)
        assert len(before["components"]) == initial and before["connections"]
        canceled = request("clear_canvas", bridge.token)
        assert canceled.get("message", "").startswith("Borrado cancelado"), canceled
        assert len(request("inspect", bridge.token)["components"]) == initial
        cleared = request("clear_canvas", bridge.token)
        assert "borró" in cleared["message"], cleared
        empty = request("inspect", bridge.token)
        assert not empty["components"]
        assert request("replace_with_led", bridge.token).get("message", "").startswith("Conversión cancelada")
        assert request("inspect", bridge.token) == empty
        assert "dejó la hoja activa" in request("replace_with_led", bridge.token)["message"]
        replacement = request("inspect", bridge.token)
        assert len(replacement["components"]) == 4
        created = request("create_led", bridge.token)
        assert "LED en serie" in created["message"], created
        led = request("inspect", bridge.token)
        assert sorted(item["type"] for item in led["components"]) == ["GND", "LED", "R", "V"]
        assert led["wireCount"] == 8
        assert led["connections"] == replacement["connections"]
        edit = {"revision": led["revision"], "edits": [
            {"kind": "set_value", "target": "R1", "value": 470},
            {"kind": "add", "target": "Rtest", "type": "R", "value": 1000},
            {"kind": "connect", "target": "Rtest", "pin": 1, "other": "V1", "other_pin": 2},
            {"kind": "connect", "target": "Rtest", "pin": 2, "other": "GND1", "other_pin": 1},
        ]}
        assert request("edit", bridge.token, {**edit, "revision": "stale"}).get("error")
        assert request("edit", bridge.token, edit).get("cancelled")
        assert request("inspect", bridge.token) == led
        assert len(request("edit", bridge.token, edit)["applied"]) == 4
        updated = request("inspect", bridge.token)
        assert updated["revision"] != led["revision"]
        assert updated["wireCount"] == 10
        assert request("edit", bridge.token, edit).get("error")
        measured = request("simulate_dc", bridge.token, {"revision": updated["revision"]})
        assert abs(measured["resistorCurrents"]["Rtest"] - 0.005) < 1e-5, measured
        assert 0.006 < measured["resistorCurrents"]["R1"] < 0.008, measured
        result.put(None)
    except Exception as error:
        result.put(error)


def finish():
    if result.empty():
        return
    error = result.get()
    if error is not None:
        print_exception(error)
        app.exit(1)
        return
    scene = window.scene
    assert scene is not original
    assert len(original.components) == 4
    assert original.undo()
    assert not original.components
    assert original.undo()
    assert len(original.components) == initial
    assert scene.undo()
    assert len(scene.components) == 4
    wires = scene.extract_netlist()
    assert wires["V1__p1"] == wires["LED1__p2"] == "0"
    assert wires["V1__p2"] == wires["R1__p1"]
    assert wires["R1__p2"] == wires["LED1__p1"]
    components, errors = window._build_analog_components(scene.components, wires)
    assert not errors, errors
    solution = MNASolver().solve_dc(components)
    assert solution["success"], solution
    voltage = solution["voltages"]
    current = (voltage[wires["R1__p1"]] - voltage[wires["R1__p2"]]) / 330
    assert 0.003 < current < 0.018, solution
    old_sheet = scene._snapshot()
    oscillator = bridge._perform({"action": "create_rc_741"}, Event())
    assert "1.34 Hz" in oscillator.get("message", ""), oscillator
    assert "3.88 mA" in oscillator["message"], oscillator
    assert window.scene is not scene and scene._snapshot() == old_sheet
    part_types = {part.comp_type for part in window.scene.components}
    assert {"V", "R", "C", "LM741", "BJT_NPN", "GND", "LED"}.issubset(part_types)
    assert "IC555" not in part_types
    assert len(window.scene.wires) == 43
    led = next(item for item in window.scene.components if item.comp_type == "LED")
    window.run_btn.click()
    controller = window.simulation
    assert controller._sim_mode == "live_transient"
    transitions = 0
    previous = led.led_on
    for _ in range(360):
        controller._tick_simulation()
        transitions += led.led_on != previous
        previous = led.led_on
        if transitions >= 4:
            break
    assert transitions >= 4, window.results_text.toPlainText()
    window.run_btn.click()
    previous_scene = window.scene
    previous_snapshot = previous_scene._snapshot()
    astable = bridge._perform({"action": "create_555_astable"}, Event())
    assert "NE555 astable con LED" in astable.get("message", ""), astable
    assert window.scene is not previous_scene and previous_scene._snapshot() == previous_snapshot
    timer = next(item for item in window.scene.components if item.comp_type == "IC555")
    nets = window.scene.extract_netlist()
    assert nets[f"{timer.name}__p2"] == nets[f"{timer.name}__p6"]
    assert nets[f"{timer.name}__p4"] == nets[f"{timer.name}__p8"]
    print(astable["message"])
    bridge.stop()
    assert not torii_bridge.CONNECTION_FILE.exists()
    print(f"Correcto: conexión automática autenticada, edición, deshacer y corriente del LED: {current*1e3:.2f} mA.")
    app.quit()


poll = QTimer()
poll.timeout.connect(answer_confirmation)
poll.start(40)
if fixture:
    checkout = Path(fixture)
    torii_bridge.CONNECTION_FILE = checkout / "moon" / "connection"
    window._add_sheet("LED de prueba", scene=torii_bridge.make_led_scene())
    QTimer.singleShot(0, lambda: (checkout / "moon-port").write_text(str(bridge.server.server_port)))
    QTimer.singleShot(150000, lambda: app.exit(2))
else:
    poll.timeout.connect(finish)
    QTimer.singleShot(0, lambda: Thread(target=checks, daemon=True).start())
    QTimer.singleShot(20000, lambda: app.exit(2))
sys.exit(app.exec())
