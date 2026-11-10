# Handoff

Estado del port para quien siga. **Actualízalo al terminar cada sesión** (ver `AGENTS.md`).

## Dónde estamos

- **Fase actual: F3 (backends y ciclo de generación), parte 1 de 2.**
- Último commit: el de este archivo, sobre `805f7dd4d` (núcleo de generación).
- Último build verificado en Codemagic: `805f7dd4d`. Compila; 131 de 132 tests de STCore pasan. El que falla es `backupSchedulerThrottles`, un test de F1 que dependía de tiempos reales y salía inestable en CI. Ya está corregido en este commit (espera con plazo en vez de un `sleep` fijo), **pendiente de confirmar en el próximo build**.
- Build completo anterior en verde (tests + IPA): `b2e74dd07`, 116 tests.
- Nada probado todavía en un dispositivo. La app instalada sigue siendo el chat de prueba de F0.

| Fase | Estado |
|---|---|
| F0 Esqueleto y CI | Hecho (compila e instala por IPA; sin probar en dispositivo) |
| F1 Datos | Hecho (falta el backup en zip, movido a F5) |
| F2 Motor de prompt | Hecho, verificado contra el código de ST |
| F3 Generación | En curso: núcleo hecho y testeado; falta conectarlo a la app |
| F4 Interfaz | Pendiente |
| F5–F8 | Pendiente |

## Qué hay hecho en F3

En `STCore/Generation` y `STCore/Backends`, con tests en `GenerationTests.swift`:

- `GenerationPlanner.prepare`: la parte de Chat Completion de `Generate` (campos de la tarjeta, nota del autor, persona, World Info con efectos temporales, ensamblado del prompt, regex y razonamiento en el prompt, `continue` con su postfijo).
- `ChatCompletionRequestBuilder`: el cuerpo que el servidor de ST manda a DeepSeek (`sendDeepSeekRequest`) o a un endpoint compatible con OpenAI (OpenCode Go entra por aquí), con los campos YAML de incluir/excluir.
- `ReplySession`: aplica la respuesta al chat como `StreamingProcessor` + `saveReply` (limpieza, swipes, continuar, impersonar, razonamiento del modelo o extraído del texto).
- `MacroContext`: `substituteParams` y `baseChatReplace` con el personaje, el usuario y el chat.
- `MessageCleanup`, `AuthorsNote`, `SimpleYAML`.

## Siguiente paso (F3, parte 2)

1. Lanzar un build y confirmar 132/132.
2. En `STPlatform`: un `GenerationService` que tome un `PreparedGeneration`, haga la petición con `OpenAIChatWire.makeRequest(plan:apiKey:)` y vaya pasando el texto y el razonamiento acumulados a `ReplySession` (streaming a ~30 fps, cancelación, errores). Sin streaming: `ReasoningText.extract` + `finish`.
3. Cargar personajes, chat activo, `settings.json`, preset de Chat Completion y World Info desde `DataStore` y guardar el chat al terminar (con el `ChatBackupScheduler`).
4. Tokenizador de DeepSeek: descargarlo de `SillyTavern-Tokenizers` (`deepseek.json.gz`) la primera vez, convertirlo con `BPETokenizer.huggingFace` y cachearlo con `stbpeData()`. Mientras no esté, Llama 3 (`App/Resources/Tokenizers`). Es lo que hace el servidor de ST.
5. Tipos de generación desde la UI de prueba: normal, regenerar, swipe (subir `swipe_id` antes), continuar, impersonar.
6. Después, F4: sustituir `STUI/Skeleton` por la interfaz real, con la regla de oro (sin etiquetas ni descripciones de más).

## Cómo verificar

- Builds a mano en Codemagic (`https://codemagic.io/app/6af28270ebc43fbcec66adc9/settings`, "Start new build", rama `ios-native`, workflow "iOS (IPA sin firmar)"). Si el panel del navegador está oculto y los clics no llegan, el diálogo responde a `click()` sobre el botón "Start new build" de dentro del diálogo, desde JavaScript.
- Resultado de los tests: paso 3 del build (`?open-step=build-step-3`), línea "Test run with N tests".
- Los fixtures de `STCore/Tests/STCoreTests/Fixtures` se regeneran con los scripts de `ios/Tools/golden/` (ver `ios/README.md`).

## Desviaciones conocidas

- El backup en zip pasa a F5; mientras, la carpeta de datos se copia desde Archivos.
- Tokenizadores SentencePiece (Llama 2, Mistral, Gemma…) no se incluyen; esos modelos cuentan con Llama 3.
- `custom_url` con barra final se normaliza (ST la dejaría y pediría `//chat/completions`).
- Los grupos (F5) aún no entran en el planificador: `isGroup` es siempre falso.
