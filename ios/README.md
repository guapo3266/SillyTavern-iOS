# SillyTavern nativo para iOS

Port de SillyTavern a iOS 26+ escrito en Swift y SwiftUI. Sin WebView, sin Node embebido y sin JavaScript: el servidor de la versión web desaparece y su trabajo (disco, secretos, llamadas a las APIs, tokenizadores) pasa a ser código Swift dentro de la app.

Es un proyecto de uso personal. SillyTavern es AGPL-3.0 y este port es obra derivada.

## Estado

El estado detallado, el último build verificado y el siguiente paso están en [`HANDOFF.md`](HANDOFF.md). Las reglas para cualquier agente que trabaje aquí, en [`AGENTS.md`](../AGENTS.md).

La lógica base de las fases 1 a 3 está en `STCore` y pasó los tests en `#15` (`8725785ed`). Todo el código de F4–F8, las correcciones hasta la revisión de la IPA 6 y los arreglos de privacidad compilaron hasta `#25` (`c36013f11`), y el usuario probó en iPhone todas las IPAs publicadas hasta esa versión. Quedan pendientes: compilar e instalar en iPhone el tiempo en segundo plano (`5aea88523`, escrito tras `#25`), y compilar y ejecutar las 3,665 líneas de pruebas añadidas a `STCoreTests` después de `#15` (sin correr por falta de Swift local, estar desactivado GitHub Actions y no ejecutarse tests en Codemagic).

En Codemagic, `xcode: latest` resuelve hoy a Xcode 26.6, así que la app se compila con el SDK de iOS 26. Las APIs nuevas de iOS 27 necesitarán fijar una imagen de Xcode más reciente cuando esté disponible allí.

| Fase | Contenido | Estado |
|---|---|---|
| F0 | Estructura, CI, esqueleto con streaming | Hecho (genera IPA; app probada en iPhone) |
| F1 | Datos: tarjetas PNG, chats JSONL, `settings.json`, llavero, backup | Hecho hasta `#25` y probado en iPhone (85 tests en `#15`; `ZipBackupTests` y `SillyTavernImportTests` añadidos después sin ejecutar) |
| F2 | Motor de prompt: macros, regex, World Info, Prompt Manager, tokenizadores | Hecho hasta `#25` y probado en iPhone (116 tests en `#15` contra fixtures de ST; tests añadidos después sin ejecutar) |
| F3 | Backends (DeepSeek, OpenCode Go, OpenAI compatible) y ciclo de generación | Compila y probado en iPhone hasta `#25` (144 tests de núcleo y 6 de UI en `#15`; claves/cabeceras por servidor en uso; tests post-`#15` sin ejecutar) |
| F4 | Interfaz completa | Compila y probado en iPhone hasta `#25` (presets/Prompt Manager, World Info, Regex, temas/fondos, Markdown completo, tags, exportar/duplicar/borrar, glosario «!» e importación de SillyTavern; tests post-`#15` sin ejecutar). Presets «Rol DeepSeek», «Rol MiMo», «Rol Rápido» y «Rol Rápido Hy4» y aviso de grupos de inclusión usados como categoría escritos sin build |
| F5 | Grupos, adjuntos, Connection Manager, gestión de chats | Compila y probado en iPhone hasta `#25` (Connection Manager, grupos y turnos, adjuntos, ramas, búsqueda/exportación de chats y backup ZIP; tests post-`#15` sin ejecutar) |
| F6 | STscript y Quick Replies | Compila y probado en iPhone hasta `#25` (`STScriptEngine`, `QuickReplyLibrary`, `QuickRepliesScreen`, `QuickReplyBar`, comandos `/...` y eventos automáticos; tests post-`#15` sin ejecutar) |
| F7 | Vectores, Data Bank y Summarize | Compila y probado en iPhone hasta `#25` (`SummarizeLibrary`, `SummarizeSheet`, `VectorAndDataBankLibrary`, `EmbeddingClient`, `DataBankScreen` y RAG en generación; tests post-`#15` sin ejecutar) |
| F8 | Rendimiento y pulido | Compila y probado en iPhone hasta `#25` (`PromptInspector`, caché `ImageIO`, fluidez de streaming, Liquid Glass, icono y oscurecido de fondo); `BackgroundTime` (`5aea88523`) escrito sin build ni prueba en iPhone |

## Estructura

```
ios/
  project.yml            Especificación de XcodeGen. El .xcodeproj se genera en CI.
  App/                   Punto de entrada de la app.
  Packages/
    STCore/              Lógica en Swift puro. Compila y se testea también en Windows y Linux.
    STPlatform/          Lo que necesita frameworks de Apple sin ser interfaz: llavero, red.
    STUI/                Interfaz en SwiftUI.
codemagic.yaml           (en la raíz del repositorio) Workflow de compilación.
```

La regla que sostiene el proyecto: **la lógica vive en `STCore` y no importa ningún framework de Apple.** Así se puede compilar y probar sin Mac. Si algo necesita `URLSession`, `Security` o SwiftUI, va en `STPlatform` o `STUI`.

## Compilar

Puedes generar la IPA sin instalar Swift ni tener un Mac local.

El workflow de tests de **GitHub Actions** (`.github/workflows/ios-core-tests.yml`) está desactivado por un aviso de facturación de la cuenta.

Los builds se inician a mano en **Codemagic** («Start new build», rama `ios-native`, workflow «iOS (IPA sin firmar)»). Para cuidar los minutos gratuitos, `codemagic.yaml` se limita a generar y publicar la IPA:

1. Genera el proyecto con XcodeGen.
2. Compila un archivo sin firmar.
3. Publica `SillyTavern-unsigned.ipa` como artefacto.

Si la compilación falla, el paso imprime primero las líneas `error:` y el log completo queda como artefacto (`xcodebuild.log`).

Los workflows del repositorio original de SillyTavern (publicación de Docker y npm, gestión de issues y PR) se eliminaron de esta rama: en una copia privada solo fallarían a diario por falta de sus credenciales.

## Instalar

Descarga la IPA de Codemagic e instálala con Sideloadly usando tu Apple ID. Con un Apple ID gratuito la app caduca a los 7 días; reinstalar encima con el mismo Apple ID y el mismo identificador de paquete conserva los datos.

## Datos de referencia (goldens)

Los scripts de `ios/Tools/golden/` ejecutan el código del propio SillyTavern y guardan su salida como fixtures de los tests de `STCore`. Se lanzan desde la raíz del repositorio con Node:

| Script | Genera |
|---|---|
| `f1-data.mjs` (con `TZ=UTC`) | Tarjetas, chats, formatos de fecha (`golden-f1.json`) |
| `macro-cases.mjs` | Casos de la batería de tests del motor de macros |
| `prompt-assembly.mjs` | Ensamblado del prompt de Chat Completion (`openai.js` y `PromptManager.js`) y post-procesado (`prompt-converters.js`) |
| `tokenizers.mjs` | Los tokenizadores de la app (`App/Resources/Tokenizers/*.stbpe`) y sus conteos de referencia |
| `regex-scripts.mjs` | Scripts regex (`extensions/regex/engine.js`), con el `RegExp` de V8 como referencia |
| `world-info.mjs` | Escaneo de World Info (`checkWorldInfo`): claves, recursión, presupuesto, grupos, efectos temporales |
| `personas.mjs` | Selección, prioridades, valores por defecto, vínculos y borrado de personas; referencias de avatar de los mensajes |

El tokenizador de DeepSeek no va en la app: igual que el servidor de SillyTavern, se descargará del repositorio SillyTavern-Tokenizers la primera vez y, mientras tanto, se cuenta con Llama 3.

## Tests en local

Con el toolchain de Swift instalado (Windows, Linux o macOS):

```bash
swift test --package-path ios/Packages/STCore
```

Las pruebas de interfaz requieren un Mac con Xcode, XcodeGen y un simulador de iPhone con iOS 26 o posterior. Genera el proyecto desde `ios/` con `xcodegen generate` y ejecuta `bash ios/Tools/native-smoke.sh` desde la raíz del repositorio. El script usa `RuntimeTests` y respuestas simuladas.
