# Torii 0.8.1 para macOS

Torii es el nuevo nombre de Bruma. Conserva el identificador de la app y la ubicación del historial para que tus chats y adjuntos aparezcan al abrir Torii en el mismo Mac. Cierra Bruma antes de cambiar de versión. En este proyecto puedes seguir usando el modelo local con Apple Intelligence.

## Abrir y usar Torii

1. Usa un Mac con Apple Silicon, macOS 27 o posterior, y Xcode 27 o posterior para compilar. Activa Apple Intelligence en **Configuración del Sistema → Apple Intelligence y Siri**.
2. Abre **Torii.xcodeproj**, elige el esquema **Torii** y el destino **My Mac**, y pulsa **⌘R**. La firma local ad hoc del proyecto sirve para el modelo de este Mac.
3. Abre **Apariencia** en la parte inferior de la barra lateral o pulsa **⌘,**. La rueda elige tono y saturación, el deslizador ajusta el brillo y el campo acepta `#RRGGBB`. Torii guarda el acento al cambiarlo.
4. Haz clic en el icono **Nuevo proyecto**, junto a **Nuevo chat**, para crear una carpeta de conversaciones. Usa **Mover a** en el menú contextual de un chat para organizarlo. En el menú contextual del proyecto puedes crear un chat dentro o eliminar el proyecto cuando esté vacío.

Compilación alternativa desde la carpeta del proyecto:

```sh
xcodebuild -project Torii.xcodeproj -scheme Torii \
  -destination 'platform=macOS,arch=arm64' -configuration Debug \
  -derivedDataPath .build build
open .build/Build/Products/Debug/Torii.app
```

Envía con **Enter**, **⌘↩** o la **flecha** del cuadro de escritura. El selector de modelos está a la izquierda de la flecha. Usa **Mayús+Enter** para un salto de línea. Puedes pegar una imagen copiada con **⌘V** en el cuadro de mensaje. Aparecerá como adjunto antes de enviar. Al enviar, la imagen pasa al historial y el cuadro vuelve a quedar libre. El botón **Archivos y fuentes** permite volver a adjuntar una imagen de este chat y abrir sus archivos en Finder. Usa la chincheta para mantener este panel abierto a la derecha. Torii recuerda si lo dejaste fijo. **Detener** guarda la pregunta para que puedas reintentar. El historial y las carpetas viven en el contenedor de la app, bajo `~/Library/Containers/com.pabdan2003.bruma/Data/Library/Application Support/Bruma/Conversaciones`. Los adjuntos se guardan como copias JPEG de hasta 1024 píxeles en su lado mayor.

## Medidor de contexto

El aro sobre **Apariencia** muestra el porcentaje en el centro. Pasa el cursor por encima para ver el recuento en tokens.

El porcentaje divide los tokens que cuenta el SDK entre la capacidad que devuelve el modelo local. Incluye instrucciones, turnos completados y borrador, con su imagen cuando corresponda. En Torii las consultas se hacen con el modelo de este Mac. Las respuestas antiguas se conservan. [Ventana de contexto](https://developer.apple.com/documentation/foundationmodels/managing-the-context-window)

## Skills

Es viable integrar skills en Torii. Apple ofrece el paquete Swift experimental **FoundationModelsUtilities**, con `Skill`, el bloque `Skills` y el estado `SkillActivations`. El ejemplo de Apple integra ese bloque en un perfil dinámico de `LanguageModelSession`. El modelo activa una skill registrada mediante una llamada a la herramienta de activación y el contenido se incorpora a la conversación.

Los archivos `SKILL.md` de Codex a menudo dan por hecho que hay terminal, herramientas y permisos propios de ese entorno. Para usar sus contenidos en Torii habría que elegir de forma explícita quién puede importarlos, qué recursos están permitidos y qué herramientas se exponen. El primer alcance viable es activar por chat skills de texto revisadas por la persona y medir su coste de contexto. La guía incluye la evaluación de viabilidad. [Paquete de Apple y ejemplo de skills](https://github.com/apple/foundation-models-utilities#skills)

## Capturar y abrir aplicaciones desde el chat

- Escribe **«¿Puedes tomar una captura de pantalla de mi escritorio?»**, **«Toma una captura»** o **«¿Qué ves en mi pantalla?»**. También puedes pulsar el icono de captura. En la hoja de Torii elige **Pantallas** o **Ventanas**, selecciona una y pulsa **Capturar**. La imagen aparece en el borrador. Revisa la vista previa y pulsa **Enviar** cuando quieras que el modelo la analice.
- Si macOS solicita permiso, actívalo en **Ajustes del Sistema → Privacidad y seguridad → Grabación de pantalla y audio del sistema**. Vuelve a abrir Torii si el sistema lo pide y repite la consulta. Si prefieres tomar la captura manualmente, usa **⇧⌘4** y luego **Adjuntar archivo…**.
- Escribe **«Abre Calculadora»** o **«Abre Safari»** y confirma el nombre en el diálogo. Torii abre la app o la trae al frente. Para otras apps, usa el nombre que aparece en Aplicaciones. Las órdenes de apertura y búsqueda confirmadas quedan en el chat junto a su resultado. [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit) · [Apertura con NSWorkspace](https://developer.apple.com/documentation/appkit/nsworkspace/openapplication(at:configuration:completionhandler:))

- Escribe **«Busca momos chidos en Safari»** y confirma la consulta. Torii abre los resultados de Google en Safari. Con **«Abre Zen y busca entre nodos en YouTube»**, Torii abre la búsqueda de YouTube en Zen. Puedes indicar cualquier app instalada por nombre. La app debe admitir abrir el enlace o archivo que le pases.

### App y acción en una orden

- **«Abre Safari y abre la página de la Universidad Mariano Gálvez»** propone abrir `umg.edu.gt`. Si el sitio por nombre es desconocido, Torii propone una búsqueda en el navegador indicado. También acepta una dirección HTTP o HTTPS explícita.
- **«Con Vista Previa, abre el archivo horario.pdf»** abre el selector de archivos. Torii solo abre el archivo que elijas y confirmes.
- **«Abre Notas y ejecuta el atajo Abrir agenda»** pide a macOS ejecutar un atajo existente con ese nombre. La confirmación muestra el nombre del atajo. macOS controla su ejecución y los permisos. [Guía de Atajos de Apple](https://support.apple.com/guide/shortcuts-mac/run-a-shortcut-from-a-url-apd624386f42/mac)
- Para formulaciones menos directas, el modelo local intenta identificar la acción y extraer el destino escrito. Cada acción requiere confirmación. Las operaciones internas de una app, como crear o editar una nota, requieren un atajo compatible. [Interpretación estructurada con Foundation Models](https://developer.apple.com/documentation/foundationmodels/generating-swift-data-structures-with-guided-generation)

## Generar código y editar archivos

Escribe **«Crea un programa en Python que salude al usuario»** o elige **Generar código** en el menú **Código y archivos** junto al cuadro de mensaje. Torii genera el archivo sin mostrar el código. La primera ubicación que propone para elegir la carpeta es **Documentos**. Si prefieres una ubicación fija para los programas, autorízala en **Código y archivos → Carpeta de guardado…**. Puedes volver a elegirla o usar **Preguntar dónde guardar**. Si dices **«guárdalo en una carpeta que se llame Mis programas»**, selecciona la ubicación base. Torii crea o reutiliza **Mis programas** y guarda el archivo dentro. Si el archivo ya existe, Torii conserva el original. También puedes indicar un nombre como **«guárdalo como pascal.py»**. Si indicas una carpeta en el prompt y ya configuraste una ubicación fija, Torii crea la subcarpeta dentro de esa ubicación. En el chat, haz clic en el nombre para seleccionar el archivo en Finder o en la ruta para abrir su carpeta. Para los archivos `.py`, **Copiar comando de Python** pone en el portapapeles una línea lista para pegar en Terminal, con la ruta entre comillas y con los apóstrofos escapados.

Escribe **«Edita el archivo notas.txt y corrige las tildes»**, elige el archivo y pulsa **Preparar cambios**. Puedes guardar una copia o confirmar la edición del original. Si otra app modificó el archivo mientras lo revisabas, Torii te pedirá volver a cargarlo o guardar una copia. La edición admite un archivo de texto UTF-8 de hasta 16 KB, sujeto a la ventana de contexto del modelo. Torii guarda el código fuente para que tú decidas cómo probarlo.

La generación y la preparación de cambios muestran su estado en el chat. Si dices **«Edita el archivo que acabas de crear, hazlo en Python»**, Torii busca el resultado de esa conversación y prepara otro archivo con la extensión correspondiente. Para resultados antiguos cuyo permiso no se guardó, el selector empieza en la carpeta del archivo y pide autorizar esa carpeta. Si generas código con una imagen adjunta, Torii guarda una copia JPEG como recurso junto al código y le da al modelo su nombre.

Para crear una carpeta, escribe **«Crea una carpeta roja en el Escritorio que se llame Prueba»** y confirma la ubicación en el selector de macOS. Usa **«Crea un archivo notas.txt con el texto Hola»** para guardar texto literal. Finder admite los colores gris, verde, morado, azul, amarillo, rojo y naranja. La apariencia del icono también depende de la opción de teñir carpetas según sus etiquetas en Finder.

## Mascota flotante

Activa u oculta el kitsune desde **Torii → Mascota flotante**. Arrástralo desde el personaje para cambiarlo de lugar. Torii recuerda la posición. Haz clic para dormirlo o despertarlo. Reacciona al foco del cuadro de escritura, al procesamiento, a la respuesta y a los errores mediante la boca, las orejas y la postura. Conserva los mismos ojos en los seis estados.

## Generación de imágenes

El modelo de Torii recibe imágenes para analizarlas y genera texto. Para producir imágenes, macOS 27 ofrece la hoja del sistema **Image Playground**. La API programática anterior, `ImageCreator`, dejó de funcionar en macOS 27. Para generar una imagen directamente en el chat habría que conectar un modelo especializado con una API de generación. [Image Playground](https://developer.apple.com/documentation/imageplayground) · [Aviso de Apple sobre ImageCreator](https://developer.apple.com/news/?id=dz9wvq0r)

## Prueba reproducible

Desde la carpeta del proyecto:

```sh
mkdir -p .build
xcrun swiftc -swift-version 6 -o .build/torii-smoke \
  Torii/ChatData.swift Torii/ChatState.swift Torii/AppleChatModels.swift \
  Torii/DesktopActions.swift Torii/AccentPicker.swift Torii/SourceFile.swift \
  Torii/FileCreation.swift Tests/Smoke.swift
.build/torii-smoke
.build/torii-smoke --native
```

La primera prueba usa un proveedor de prueba y un historial temporal, e incluye carga del formato de Bruma. La segunda prueba además el modelo local con texto y una imagen generada para la prueba.
