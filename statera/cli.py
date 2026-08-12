"""CLI pequeña para comprobar proyectos de Kirho sin abrir Kirho."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys

from .project import ProjectError, load_csin, project_summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="statera")
    subparsers = parser.add_subparsers(dest="command", required=True)
    for command in ("check", "summary"):
        subparser = subparsers.add_parser(command)
        subparser.add_argument("file", type=Path)
    args = parser.parse_args(argv)

    try:
        project = load_csin(args.file)
    except ProjectError as exc:
        print(f"statera: {exc}", file=sys.stderr)
        return 2

    if args.command == "check":
        summary = project_summary(project)
        print(
            f"OK: {args.file} — {summary['sheets']} sheets, "
            f"{summary['components']} components, {summary['wires']} wires"
        )
    else:
        print(json.dumps(project_summary(project), indent=2, ensure_ascii=False))
    return 0
