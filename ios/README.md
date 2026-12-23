# SillyTavern nativo para iOS

Port de SillyTavern a iOS 26+ escrito en Swift y SwiftUI. Sin WebView, sin Node embebido y sin JavaScript: el servidor de la versión web desaparece y su trabajo (disco, secretos, llamadas a las APIs, tokenizadores) pasa a ser código Swift dentro de la app.

Es un proyecto de uso personal. SillyTavern es AGPL-3.0 y este port es obra derivada. El recorte de las portadas usa [anime-seg](https://github.com/SkyTNT/anime-segmentation) de SkyTNT (Apache-2.0), convertido a Core ML con pesos de 8 bits.

## Estado

Las fases del port están hechas y la app está en uso. Qué falta probar y el siguiente paso están en [`HANDOFF.md`](HANDOFF.md). Las reglas para cualquier agente que trabaje aquí, en [`AGENTS.md`](../AGENTS.md).

| Fase | Contenido |
|---|---|
| F0 | Estructura, CI, esqueleto con streaming |
| F1 | Datos: tarjetas PNG, chats JSONL, `settings.json`, llavero, backup |
| F2 | Motor de prompt: macros, regex, World Info, Prompt Manager, tokenizadores |
| F3 | Backends (DeepSeek, OpenCode Go, NanoGPT, OpenAI compatible) y ciclo de generación |
| F4 | Interfaz completa |
| F5 | Grupos, adjuntos, Connection Manager, gestión de chats |
| F6 | STscript y Quick Replies |
| F7 | Vectores, Data Bank y Summarize |
| F8 | Rendimiento y pulido |

## Estructura

```
ios/
  project.yml            Especificación de XcodeGen. El .xcodeproj se genera en CI.
  App/                   Punto de entrada de la app.
  Packages/
    STCore/              Lógica en Swift puro. Compila y se testea también en Windows y Linux.
    STPlatform/          Lo que necesita frameworks de Apple sin ser interfaz: llavero, red.
    STUI/                Interfaz en SwiftUI.
  Tools/                 Scripts: datos de referencia, presets, icono, portadas, SideStore.
```

La regla que sostiene el proyecto: **la lógica vive en `STCore` y no importa ningún framework de Apple.** Así se puede compilar y probar sin Mac. Si algo necesita `URLSession`, `Security` o SwiftUI, va en `STPlatform` o `STUI`.

## Compilar

Puedes generar la IPA sin instalar Swift ni tener un Mac local.

- **GitHub Actions** corre los tests de `STCore` en cada push que toca el paquete (`ios-core-tests.yml`). También compila la IPA a mano y la publica para SideStore (`ios-ipa.yml`).
- **Codemagic** queda como respaldo: «Start new build», rama `ios-native`, workflow «iOS (IPA sin firmar)» (`codemagic.yaml`, en la raíz del repositorio).

Los dos generan el proyecto con XcodeGen, compilan un archivo sin firmar con Xcode 26 y lo empaquetan en una IPA.

Si la compilación falla, el paso imprime primero las líneas `error:` y el log completo queda como artefacto (`xcodebuild.log`).

Los workflows del repositorio original de SillyTavern (publicación de Docker y npm, gestión de issues y PR) se eliminaron de esta rama: aquí solo fallarían a diario por falta de sus credenciales.

## Instalar

En SideStore, añade esta lista en «Sources» e instala SillyTavern desde ahí. Las versiones nuevas aparecen en «My Apps»:

```
https://github.com/guapo3266/SillyTavern-iOS/releases/latest/download/apps.json
```

Sin SideStore, descarga la IPA de la última versión publicada e instálala con Sideloadly usando tu Apple ID. Con un Apple ID gratuito la app caduca a los 7 días; reinstalar encima con el mismo Apple ID y el mismo identificador de paquete conserva los datos.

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
