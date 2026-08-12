"""Lectura y escritura mínima del formato de proyectos de Kirho.

El módulo no importa PyQt ni el motor de Kirho. Así puede usarse en scripts,
CI y herramientas de automatización sin pagar el coste de abrir la aplicación.
"""

from __future__ import annotations

from collections import Counter
import json
from pathlib import Path
from typing import Any, Mapping

CURRENT_VERSION = "2.0"
_DEFAULT_SHEET = "Sheet 1"
_COMPONENT_DEFAULTS = {
    "value": 0.0,
    "unit": "",
    "node1": "",
    "node2": "",
    "node3": "",
    "x": 0.0,
    "y": 0.0,
    "angle": 0,
    "flip_x": False,
    "flip_y": False,
}
_WIRE_COORDS = ("x1", "y1", "x2", "y2")


class ProjectError(ValueError):
    """Error de formato que puede mostrarse directamente al usuario."""


def _number(value: Any, label: str) -> None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ProjectError(f"{label} must be a number")


def _normalize_sheet(sheet: Mapping[str, Any], index: int) -> dict[str, Any]:
    if not isinstance(sheet, Mapping):
        raise ProjectError(f"sheets[{index}] must be an object")

    normalized = dict(sheet)
    normalized.setdefault("name", f"Sheet {index + 1}")
    components = normalized.setdefault("components", [])
    wires = normalized.setdefault("wires", [])
    if not isinstance(components, list):
        raise ProjectError(f"sheets[{index}].components must be a list")
    if not isinstance(wires, list):
        raise ProjectError(f"sheets[{index}].wires must be a list")

    normalized_components = []
    for component_index, component in enumerate(components):
        if not isinstance(component, Mapping):
            raise ProjectError(
                f"sheets[{index}].components[{component_index}] must be an object"
            )
        item = dict(component)
        kind = item.get("type")
        name = item.get("name")
        if not isinstance(kind, str) or not kind.strip():
            raise ProjectError(
                f"sheets[{index}].components[{component_index}].type is required"
            )
        if not isinstance(name, str) or not name.strip():
            raise ProjectError(
                f"sheets[{index}].components[{component_index}].name is required"
            )
        for key, default in _COMPONENT_DEFAULTS.items():
            item.setdefault(key, default)
        for key in ("x", "y", "value"):
            _number(item[key], f"{name}.{key}")
        normalized_components.append(item)

    normalized_wires = []
    for wire_index, wire in enumerate(wires):
        if not isinstance(wire, Mapping):
            raise ProjectError(f"sheets[{index}].wires[{wire_index}] must be an object")
        item = dict(wire)
        for key in _WIRE_COORDS:
            if key not in item:
                raise ProjectError(
                    f"sheets[{index}].wires[{wire_index}].{key} is required"
                )
            _number(item[key], f"wire.{key}")
        normalized_wires.append(item)

    normalized["components"] = normalized_components
    normalized["wires"] = normalized_wires
    return normalized


def normalize_project(data: Mapping[str, Any]) -> dict[str, Any]:
    """Devuelve un proyecto Kirho v2 sin perder campos desconocidos.

    Kirho v1 guardaba `components` y `wires` en la raíz. Se migra en memoria a
    una hoja; al guardar, Kirho puede abrir el resultado directamente.
    """
    if not isinstance(data, Mapping):
        raise ProjectError("project must be a JSON object")

    if "sheets" not in data:
        raw_sheets = [{
            "name": data.get("name", _DEFAULT_SHEET),
            "components": data.get("components", []),
            "wires": data.get("wires", []),
        }]
    else:
        raw_sheets = data["sheets"]
        if not isinstance(raw_sheets, list):
            raise ProjectError("sheets must be a list")

    normalized = dict(data)
    normalized["version"] = CURRENT_VERSION
    normalized["sheets"] = [
        _normalize_sheet(sheet, index) for index, sheet in enumerate(raw_sheets)
    ]
    normalized.pop("components", None)
    normalized.pop("wires", None)
    normalized.pop("name", None)
    return normalized


def validate_project(data: Mapping[str, Any]) -> list[str]:
    """Devuelve errores de formato; una lista vacía significa que es válido."""
    try:
        normalize_project(data)
    except ProjectError as exc:
        return [str(exc)]
    return []


def load_csin(path: str | Path) -> dict[str, Any]:
    """Lee y normaliza un archivo `.csin` de Kirho."""
    source = Path(path)
    try:
        data = json.loads(source.read_text(encoding="utf-8"))
    except OSError as exc:
        raise ProjectError(f"cannot read {source}: {exc}") from exc
    except json.JSONDecodeError as exc:
        raise ProjectError(f"invalid JSON in {source}: {exc.msg}") from exc
    return normalize_project(data)


def save_csin(project: Mapping[str, Any], path: str | Path) -> None:
    """Valida, normaliza y escribe un proyecto compatible con Kirho."""
    normalized = normalize_project(project)
    destination = Path(path)
    try:
        destination.write_text(
            json.dumps(normalized, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8",
        )
    except OSError as exc:
        raise ProjectError(f"cannot write {destination}: {exc}") from exc


def project_summary(project: Mapping[str, Any]) -> dict[str, Any]:
    """Calcula estadísticas pequeñas sin tocar el proyecto."""
    normalized = normalize_project(project)
    sheets = normalized["sheets"]
    types = Counter(
        component["type"]
        for sheet in sheets
        for component in sheet["components"]
    )
    return {
        "version": normalized["version"],
        "sheets": len(sheets),
        "components": sum(len(sheet["components"]) for sheet in sheets),
        "wires": sum(len(sheet["wires"]) for sheet in sheets),
        "component_types": dict(sorted(types.items())),
    }
