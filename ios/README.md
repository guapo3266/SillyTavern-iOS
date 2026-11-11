# SillyTavern nativo para iOS

Port de SillyTavern a iOS 26+ escrito en Swift y SwiftUI. Sin WebView, sin Node embebido y sin JavaScript: el servidor de la versión web desaparece y su trabajo (disco, secretos, llamadas a las APIs, tokenizadores) pasa a ser código Swift dentro de la app.

Es un proyecto de uso personal. SillyTavern es AGPL-3.0 y este port es obra derivada.

## Estado

El estado detallado, el último build verificado y el siguiente paso están en [`HANDOFF.md`](HANDOFF.md). Las reglas para cualquier agente que trabaje aquí, en [`AGENTS.md`](../AGENTS.md).

La lógica de las fases 1 a 3 está en `STCore` y probada en `#15`. La interfaz real (`STUI`) sustituye al chat de prueba de la fase 0. La IPA #14 abrió chat y ajustes en iPhone y #15 pasó las pruebas de selector y envío en simulador. Todo el código de F4 (presets, World Info, Regex, temas/fondos, tags, exportar/duplicar/borrar) y de F5–F8 quedó escrito e integrado sobre esa base, pendiente de compilación en Codemagic, ejecución de tests de `STCore` y pruebas en iPhone.

En Codemagic, `xcode: latest` resuelve hoy a Xcode 26.6, así que la app se compila con el SDK de iOS 26. Las APIs nuevas de iOS 27 necesitarán fijar una imagen de Xcode más reciente cuando esté disponible allí.

| Fase | Contenido | Estado |
|---|---|---|
| F0 | Estructura, CI, esqueleto con streaming | Compila y pasa tests; la app abre en iPhone |
| F1 | Datos: tarjetas PNG, chats JSONL, `settings.json`, llavero, backup | Hecho (85 tests contra fixtures de ST); backup/restauración ZIP añadidos en F5, sin compilar aún |
| F2 | Motor de prompt: macros, regex, World Info, Prompt Manager, tokenizadores | Hecho: 116 tests en verde. Macros (275 casos de ST), regex (47), World Info (21 escenarios), ensamblado del prompt (21) y post-procesado (48), todos comparados con el código de ST; tokenizadores BPE (cl100k, Llama 3, formato de Hugging Face) y razonamiento |
| F3 | Backends (DeepSeek, OpenCode Go, OpenAI compatible) y ciclo de generación | #15: 144 tests de núcleo y seis de interfaz en simulador; generación real pendiente en iPhone |
| F4 | Interfaz completa | Compila (#18): presets/Prompt Manager, World Info, Regex, temas/fondos, Markdown completo, tags y exportar/duplicar/borrar. Sin probar en iPhone. Escritos sin build: glosario «!», importar desde SillyTavern, icono, acento rojo y rediseño de biblioteca, chat y Ajustes |
| F5 | Grupos, adjuntos, Connection Manager, gestión de chats | Compila (#18); sin probar en iPhone (Connection Manager, grupos y turnos, adjuntos, ramas, búsqueda/exportación de chats y backup ZIP) |
| F6 | STscript y Quick Replies | Compila (#18); sin probar en iPhone (`STScriptEngine`, `QuickReplyLibrary`, `QuickRepliesScreen`, `QuickReplyBar`, comandos `/...` y eventos automáticos) |
| F7 | Vectores, Data Bank y Summarize | Compila (#18); sin probar en iPhone (`SummarizeLibrary`, `SummarizeSheet`, `VectorAndDataBankLibrary`, `EmbeddingClient`, `DataBankScreen` y RAG en generación) |
| F8 | Rendimiento y pulido | Compila (#18): `PromptInspector`, `PromptInspectorSheet`, caché `ImageIO` y la revisión de rendimiento del streaming. Sin probar en iPhone. Pulido visual (Liquid Glass, icono, fondo con oscurecido) escrito sin build |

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
