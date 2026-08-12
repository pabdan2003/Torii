"""Interoperabilidad headless con proyectos `.csin` de Kirho."""

from .project import (
    CURRENT_VERSION,
    ProjectError,
    load_csin,
    normalize_project,
    project_summary,
    save_csin,
    validate_project,
)

__all__ = [
    "CURRENT_VERSION",
    "ProjectError",
    "load_csin",
    "normalize_project",
    "project_summary",
    "save_csin",
    "validate_project",
]
