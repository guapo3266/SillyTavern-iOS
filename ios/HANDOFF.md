# Handoff

Estado del port para quien siga. **Actualízalo al terminar cada sesión** (ver `AGENTS.md`).

## Dónde estamos

- **Fase actual: F3 parte 2 (generación conectada a la app) y primer corte de F4 (interfaz real).** Escrito, **pendiente del build que lo verifique**.
- Trabajo detenido a petición del usuario el 2026-11-10. Último commit con código: `b25099ed5`. Su build de Codemagic (`6af35cf16f37641a001772ab`) quedó en cola esperando máquina y nadie vio su resultado: revísalo antes de nada y, si no se ejecutó, lanza otro.
- Último build verificado en Codemagic: `805f7dd4d`. Compila; 131 de 132 tests de STCore pasan. El que falla es `backupSchedulerThrottles`, inestable por tiempos; corregido después (espera con plazo), pendiente de confirmar.
- Build completo anterior en verde (tests + IPA): `b2e74dd07`, 116 tests.
- Nada probado todavía en un dispositivo.
- `STUI/Skeleton` ya no existe: la app arranca en `RootView`.

| Fase | Estado |
|---|---|
| F0 Esqueleto y CI | Hecho (compila e instala por IPA; sin probar en dispositivo) |
| F1 Datos | Hecho (falta el backup en zip, movido a F5) |
| F2 Motor de prompt | Hecho, verificado contra el código de ST |
| F3 Generación | Núcleo verificado; conexión a la app escrita, sin verificar |
| F4 Interfaz | Primer corte escrito (personajes, chat, ajustes), sin verificar |
| F5–F8 | Pendiente |

## Qué hay hecho en F3

En `STCore/Generation` y `STCore/Backends`, con tests en `GenerationTests.swift`:

- `GenerationPlanner.prepare`: la parte de Chat Completion de `Generate` (campos de la tarjeta, nota del autor, persona, World Info con efectos temporales, ensamblado del prompt, regex y razonamiento en el prompt, `continue` con su postfijo).
- `ChatCompletionRequestBuilder`: el cuerpo que el servidor de ST manda a DeepSeek (`sendDeepSeekRequest`) o a un endpoint compatible con OpenAI (OpenCode Go entra por aquí), con los campos YAML de incluir/excluir.
- `ReplySession`: aplica la respuesta al chat como `StreamingProcessor` + `saveReply` (limpieza, swipes, continuar, impersonar, razonamiento del modelo o extraído del texto).
- `MacroContext`: `substituteParams` y `baseChatReplace` con el personaje, el usuario y el chat.
- `MessageCleanup`, `AuthorsNote`, `SimpleYAML`.

## Qué hay escrito en F3 parte 2 y F4 (sin verificar)

- `STPlatform/TokenizerStore`: tokenizadores incluidos (cl100k, Llama 3) y descarga del de DeepSeek (y Qwen 2, Command R/A, Nemo) desde SillyTavern-Tokenizers, convertido con `BPETokenizer.huggingFace` y cacheado; Llama 3 mientras tanto, como el servidor de ST.
- `ChatHTTPClient.complete`: peticiones sin streaming.
- `STCore/Chats/ChatFactory`: chat nuevo con el saludo y los saludos alternativos como swipes (`getFirstMessage`).
- `STUI/Model`: `AppModel` (carpeta de datos, `settings.json`, personajes, conexión, claves en el llavero, modelos), `ChatModel` (abrir/crear chats, enviar, regenerar, swipes, continuar, hablar por el usuario, editar, borrar, guardado con backups, preparación de la generación fuera del hilo principal y streaming a ~30 fps), `Provider` (DeepSeek / OpenCode Go / OpenAI-compatible sobre las claves de `oai_settings`).
- `STUI/Views`: rejilla de personajes con búsqueda, chat (respuestas sin burbuja con avatar, mensajes propios en burbuja, razonamiento plegado con icono, swipes en el último mensaje, menú contextual), barra de entrada, lista de chats, nota del autor (claves `note_*` de `chat_metadata`), ajustes (conexión, streaming, razonamiento, temperatura, contexto, longitud de respuesta, nombre y persona). Sin textos explicativos.
- El build `2453b536f` se quedó más de 10 minutos en cola en Codemagic esperando máquina (no por minutos: 55 de 500 usados; la página de estado decía que todo funcionaba); se canceló y se relanzó con `b25099ed5`, que también quedó en cola.

## Siguiente paso

1. Ver el resultado del build de `b25099ed5` (o lanzar uno nuevo). Es la primera compilación de `STUI/Model` y `STUI/Views`: si falla, el log del paso 5 imprime las líneas `error:`. Confirmar también 132+ tests en el paso 3.
2. Con el build en verde, pedir al usuario que instale la IPA y pruebe: elegir DeepSeek u OpenCode Go, poner la clave, abrir Seraphina, enviar, regenerar, swipe, continuar.
3. F4 restante: editor de personajes, importar tarjetas, personas con avatar, Prompt Manager y presets, editor de World Info, nota del autor, fondos y temas, Markdown completo (bloques de código, listas).
4. F5: grupos, adjuntos/imágenes, Connection Manager, ramas, búsqueda, backup en zip.

## Cómo verificar

- Builds a mano en Codemagic (`https://codemagic.io/app/6af28270ebc43fbcec66adc9/settings`, "Start new build", rama `ios-native`, workflow "iOS (IPA sin firmar)"). Si el panel del navegador está oculto y los clics no llegan, el diálogo responde a `click()` sobre el botón "Start new build" de dentro del diálogo, desde JavaScript.
- Resultado de los tests: paso 3 del build (`?open-step=build-step-3`), línea "Test run with N tests".
- Los fixtures de `STCore/Tests/STCoreTests/Fixtures` se regeneran con los scripts de `ios/Tools/golden/` (ver `ios/README.md`).

## Desviaciones conocidas

- El backup en zip pasa a F5; mientras, la carpeta de datos se copia desde Archivos.
- Tokenizadores SentencePiece (Llama 2, Mistral, Gemma…) no se incluyen; esos modelos cuentan con Llama 3.
- `custom_url` con barra final se normaliza (ST la dejaría y pediría `//chat/completions`).
- Los grupos (F5) aún no entran en el planificador: `isGroup` es siempre falso.
