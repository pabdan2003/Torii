# Torii

[Español](README.md) · [English](README.en.md)

Asistente nativo para macOS que ejecuta modelos en tu Mac. Torii combina un chat en SwiftUI con herramientas para trabajar con archivos, aplicaciones y esquemas de Moon EDA.

<img src="Torii/PetArtwork/Kitsune.png" width="104" alt="Kitsune de Torii">

## Qué puedes hacer

- Organizar conversaciones en proyectos, adjuntar imágenes y leer archivos de texto UTF-8 o PDF con texto seleccionable.
- Usar Apple Foundation Models o modelos locales compatibles con MLX. Las respuestas admiten Markdown, bloques de código y fórmulas LaTeX.
- Generar y editar archivos en ubicaciones autorizadas y abrir los resultados en Finder.
- Buscar fuentes en Wikipedia o Brave Search, con enlaces a los resultados.
- Abrir aplicaciones, adjuntar una captura elegida en el selector de macOS y enviar comandos a Terminal tras confirmar el bloque completo.

## Compilar

Necesitas un Mac con Apple Silicon, **macOS 27 o posterior** y **Xcode 27 o posterior**. Activa Apple Intelligence si quieres usar Apple Foundation Models.

Abre **Torii.xcodeproj**, selecciona el esquema **Torii** y el destino **My Mac**, y pulsa **⌘R**. También puedes compilar desde la raíz del repo:

```sh
xcodebuild -project Torii.xcodeproj -scheme Torii \
  -destination 'platform=macOS,arch=arm64' -configuration Release \
  -derivedDataPath .build build
```

### Usar modelos MLX

Para incorporar Python y MLX a la app compilada, instala [uv](https://docs.astral.sh/uv/) y ejecuta:

```sh
bash Tools/package-mlx.sh .build/Build/Products/Release/Torii.app
open .build/Build/Products/Release/Torii.app
```

- **Qwen3.5-9B integrado.** La primera selección descarga los pesos desde Hugging Face. Las siguientes sesiones pueden funcionar sin conexión. [Pesos de Qwen para MLX](https://huggingface.co/mlx-community/Qwen3.5-9B-4bit)
- **Importar otro modelo.** En **Configuración → Modelos → Importar carpeta MLX…**, elige una carpeta con `config.json`, el tokenizador y los pesos `.safetensors`. El modelo debe ser compatible con la versión de MLX-VLM incluida. Torii guarda una copia local.
- **Quitar un modelo importado.** Pulsa **Quitar** debajo del modelo. Al confirmar, Torii libera el espacio de su copia y conserva tu carpeta original y el historial.

Este repositorio contiene el código del agente y su empaquetado. Los pesos de los modelos y las apps compiladas se obtienen por separado.

## Moon EDA

Instala una versión de [Zeus EDA](https://github.com/pabdan2003/Zeus-EDA) (antes Moon EDA) que incluya el puente local de Torii y el identificador compatible `com.github.pabdan2003.moon`. Selecciona un modelo MLX en el chat para usar el planificador de acciones. Prueba «Lee el esquema abierto en Moon» o «En Moon arma un circuito 555 astable con un LED». Moon crea el circuito en una hoja nueva y devuelve el resultado del simulador. Las ediciones y los borrados de la hoja activa se confirman en Moon.

## Datos y permisos

Torii guarda las conversaciones y los adjuntos en su contenedor de macOS. La inferencia de Apple Foundation Models y MLX es local. La búsqueda web envía la consulta al proveedor elegido. Configura Brave Search en **Configuración → Búsqueda web** si quieres usar tu propia clave, que se guarda en el Llavero. macOS gestiona los permisos de captura, automatización y acceso a archivos.

## Pruebas

Prueba el historial, el flujo de chat y la gestión de modelos con datos temporales:

```sh
mkdir -p .build
xcrun swiftc -swift-version 6 -o .build/torii-smoke \
  Torii/ChatData.swift Torii/ChatEvidence.swift Torii/WebResearch.swift \
  Torii/ChatState.swift Torii/AppleChatModels.swift Torii/MLXChatModel.swift \
  Torii/MoonBridge.swift Torii/DesktopActions.swift Torii/AccentPicker.swift \
  Torii/SourceFile.swift Torii/FileCreation.swift Tests/Smoke.swift
.build/torii-smoke
```

Para probar el conector MLX sin descargar pesos, inicia `python3 Tests/mlx_fixture.py` y ejecuta `.build/torii-smoke --mlx-fixture` en otra terminal.

La prueba de integración de Moon requiere su código fuente con el puente y sus dependencias instaladas. Ejecuta `MOON_SOURCE_DIR=/ruta/a/Moon QT_QPA_PLATFORM=offscreen python3 Tests/moon_bridge_smoke.py` con el Python del entorno de Moon.
