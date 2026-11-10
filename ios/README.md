# SillyTavern nativo para iOS

Port de SillyTavern a iOS 26+ escrito en Swift y SwiftUI. Sin WebView, sin Node embebido y sin JavaScript: el servidor de la versión web desaparece y su trabajo (disco, secretos, llamadas a las APIs, tokenizadores) pasa a ser código Swift dentro de la app.

Es un proyecto de uso personal. SillyTavern es AGPL-3.0 y este port es obra derivada.

## Estado

El estado detallado, el último build verificado y el siguiente paso están en [`HANDOFF.md`](HANDOFF.md). Las reglas para cualquier agente que trabaje aquí, en [`AGENTS.md`](../AGENTS.md).

La lógica de las fases 1 a 3 está en `STCore` y testeada contra el código de SillyTavern. La interfaz real (`STUI`) sustituye al chat de prueba de la fase 0. La IPA #14 abrió chat y ajustes en iPhone; #15 pasó las pruebas de selector y envío en simulador. Falta repetir el envío en iPhone con #15.

En Codemagic, `xcode: latest` resuelve hoy a Xcode 26.6, así que la app se compila con el SDK de iOS 26. Las APIs nuevas de iOS 27 necesitarán fijar una imagen de Xcode más reciente cuando esté disponible allí.

| Fase | Contenido | Estado |
|---|---|---|
| F0 | Estructura, CI, esqueleto con streaming | Compila y pasa tests; la app abre en iPhone |
| F1 | Datos: tarjetas PNG, chats JSONL, `settings.json`, llavero, backup | Hecho (85 tests contra fixtures de ST); backup zip pendiente |
| F2 | Motor de prompt: macros, regex, World Info, Prompt Manager, tokenizadores | Hecho: 116 tests en verde. Macros (275 casos de ST), regex (47), World Info (21 escenarios), ensamblado del prompt (21) y post-procesado (48), todos comparados con el código de ST; tokenizadores BPE (cl100k, Llama 3, formato de Hugging Face) y razonamiento |
| F3 | Backends (DeepSeek, OpenCode Go, OpenAI compatible) y ciclo de generación | #15: 144 tests de núcleo y seis de interfaz en simulador; generación real pendiente en iPhone |
| F4 | Interfaz completa | En curso: chat y ajustes abren en iPhone; personajes y personas compilan; cambio a OpenAI verificado en simulador. Siguiente bloque: Prompt Manager/presets |
| F5 | Grupos, adjuntos, Connection Manager, gestión de chats | Pendiente |
| F6 | STscript y Quick Replies | Pendiente |
| F7 | Vectores, Data Bank y Summarize | Pendiente |
| F8 | Rendimiento y pulido | Pendiente |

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

No hace falta Mac ni instalar Swift en el PC. Hay dos automatizaciones:

**GitHub Actions** (`.github/workflows/ios-core-tests.yml`) compila y testea `STCore` en Linux en cada push que lo toque. Es la comprobación rápida de la lógica y la prueba de que el núcleo no depende de frameworks de Apple. **Ahora mismo está desactivado en el repositorio**, porque la cuenta tiene Actions bloqueado por un aviso de facturación. Cuando se resuelva, se reactiva en Settings → Actions → General.

**Codemagic** (`codemagic.yaml`, workflow `ios-unsigned`) está pensado para lanzarse con cada push a `ios-native` que toque `ios/` o `codemagic.yaml`. De momento el repositorio no tiene webhook, así que los builds se inician a mano desde Codemagic ("Start new build", rama `ios-native`). El workflow:

1. ejecuta los tests de `STCore`,
2. genera el proyecto con XcodeGen,
3. compila un archivo sin firmar,
4. publica `SillyTavern-unsigned.ipa` como artefacto.

Si la compilación falla, el paso imprime primero las líneas `error:` y el log completo queda como artefacto (`xcodebuild.log`).

El [input de Codemagic](https://docs.codemagic.io/knowledge-codemagic/build-inputs/) **Pruebas de envío y conexión en simulador** añade seis pruebas de interfaz con respuestas simuladas, después de empaquetar la IPA. Está apagado por defecto para ahorrar minutos. Los fixtures solo entran en la configuración `RuntimeTests`; la IPA usa `Release`.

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

## Tests del núcleo en local

Con el toolchain de Swift instalado (Windows, Linux o macOS):

```bash
swift test --package-path ios/Packages/STCore
```
