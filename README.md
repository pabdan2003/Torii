# Statera

Statera es una plataforma de código abierto para modelado visual de sistemas,
señales, control y experimentos.

No es una copia de Kirho. Statera debe trabajar por encima de él: Kirho conserva
la captura de esquemáticos y la simulación de circuitos analógicos, digitales y
mixtos; Statera aporta el diagrama de bloques, el flujo de señales, la
orquestación y los experimentos del sistema completo.

Statera trabaja con los proyectos `.csin` que Kirho ya puede abrir: acepta el
formato antiguo de una sola hoja y el formato `2.0` de varias hojas, conserva
propiedades que todavía no conozca y valida la estructura sin iniciar PyQt ni
el motor de simulación.

La integración empieza deliberadamente pequeña: comparte proyectos `.csin` y
preserva los campos que todavía no entiende, en lugar de duplicar el simulador
de Kirho o mantener una API de red innecesaria.

## Límite entre ambos programas

- **Kirho:** componentes eléctricos, netlists, SPICE y simulación analógica,
  digital y mixta.
- **Statera:** bloques, conexiones de señales, modelos de sistemas, control,
  instrumentación y composición de experimentos.
- **Puente:** formatos y adaptadores explícitos; cuando se necesite simulación
  eléctrica, Statera delega en Kirho.

## Uso

```bash
python -m statera check circuito.csin
python -m statera summary circuito.csin
```

Como biblioteca:

```python
from statera import load_csin, save_csin

project = load_csin("circuito.csin")
save_csin(project, "circuito-normalizado.csin")
```

No requiere PyQt6, NumPy ni SciPy. Kirho sigue siendo el dueño del editor y
del simulador; Statera queda como capa headless para validar, transformar y
automatizar proyectos.

## Desarrollo

```bash
python3 -m unittest discover -s tests -v
```
