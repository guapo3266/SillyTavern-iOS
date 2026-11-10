# Handoff

Estado del port para quien siga. **Actualízalo al terminar cada sesión** (ver `AGENTS.md`).

## Dónde estamos

- **Fase actual: F3 parte 2 compila; F4 (interfaz) en curso.** La base de chat/ajustes y los personajes compilan. El siguiente bloque, **personas con avatar y vínculos**, está escrito y pendiente de verificar en Codemagic. Nada probado en dispositivo.
- Retomado el 2026-11-10. Se comprobó el build que había quedado en cola: terminó correctamente, no fue necesario relanzarlo.
- Último build verificado en Codemagic: **`03703c7f3`**, #12 (`6af384756f37641a001782c1`), **4m 3s**. **134/134 tests de STCore**, `ARCHIVE SUCCEEDED` e IPA de 17.19 MB publicada. La regresión nueva del editor y `backupSchedulerThrottles` pasan.
- Resultado: https://codemagic.io/app/6af28270ebc43fbcec66adc9/build/6af384756f37641a001782c1
- IPA descargada: `C:\Users\guapo\Downloads\SillyTavern-unsigned.ipa` (18,023,858 bytes; contiene el ejecutable y `Info.plist`). Instalar con Sideloadly. El commit posterior solo actualiza documentación; el código verificado es `03703c7f3`.
- Nada probado todavía en un dispositivo.
- `STUI/Skeleton` ya no existe: la app arranca en `RootView`.

| Fase | Estado |
|---|---|
| F0 Esqueleto y CI | Hecho (compila y genera IPA; sin probar en dispositivo) |
| F1 Datos | Hecho (falta el backup en zip, movido a F5) |
| F2 Motor de prompt | Hecho, verificado contra el código de ST |
| F3 Generación | Núcleo y compilación de la conexión a la app verificados; generación real en dispositivo pendiente |
| F4 Interfaz | Personajes, chat y ajustes compilan; biblioteca de personas con avatar y vínculos escrita, sin verificar |
| F5–F8 | Pendiente |

## Qué hay hecho en F3

En `STCore/Generation` y `STCore/Backends`, con tests en `GenerationTests.swift`:

- `GenerationPlanner.prepare`: la parte de Chat Completion de `Generate` (campos de la tarjeta, nota del autor, persona, World Info con efectos temporales, ensamblado del prompt, regex y razonamiento en el prompt, `continue` con su postfijo).
- `ChatCompletionRequestBuilder`: el cuerpo que el servidor de ST manda a DeepSeek (`sendDeepSeekRequest`) o a un endpoint compatible con OpenAI (OpenCode Go entra por aquí), con los campos YAML de incluir/excluir.
- `ReplySession`: aplica la respuesta al chat como `StreamingProcessor` + `saveReply` (limpieza, swipes, continuar, impersonar, razonamiento del modelo o extraído del texto).
- `MacroContext`: `substituteParams` y `baseChatReplace` con el personaje, el usuario y el chat.
- `MessageCleanup`, `AuthorsNote`, `SimpleYAML`.

## Qué compila en F3 parte 2 y la base de F4

- `STPlatform/TokenizerStore`: tokenizadores incluidos (cl100k, Llama 3) y descarga del de DeepSeek (y Qwen 2, Command R/A, Nemo) desde SillyTavern-Tokenizers, convertido con `BPETokenizer.huggingFace` y cacheado; Llama 3 mientras tanto, como el servidor de ST.
- `ChatHTTPClient.complete`: peticiones sin streaming.
- `STCore/Chats/ChatFactory`: chat nuevo con el saludo y los saludos alternativos como swipes (`getFirstMessage`).
- `STUI/Model`: `AppModel` (carpeta de datos, `settings.json`, personajes, conexión, claves en el llavero, modelos), `ChatModel` (abrir/crear chats, enviar, regenerar, swipes, continuar, hablar por el usuario, editar, borrar, guardado con backups, preparación de la generación fuera del hilo principal y streaming a ~30 fps), `Provider` (DeepSeek / OpenCode Go / OpenAI-compatible sobre las claves de `oai_settings`).
- `STUI/Views`: rejilla de personajes con búsqueda, chat (respuestas sin burbuja con avatar, mensajes propios en burbuja, razonamiento plegado con icono, swipes en el último mensaje, menú contextual), barra de entrada, lista de chats, nota del autor (claves `note_*` de `chat_metadata`), ajustes (conexión, streaming, razonamiento, temperatura, contexto, longitud de respuesta, nombre y persona). Sin textos explicativos.
- El build `2453b536f` se canceló por la espera en cola. Su sustituto `b25099ed5` terminó en verde, confirmado en esta sesión.

## F4: personajes (compilación verificada)

- Menú `+` de la biblioteca: nuevo personaje e importación múltiple de PNG/JSON desde Archivos. Las importaciones válidas se conservan aunque falle otro archivo; los nombres repetidos usan el sufijo de ST.
- Editor desde el menú contextual del retrato o el menú del chat. Borrador local con cancelar/descartar; nombre, avatar desde Fotos, favorito, descripción, personalidad, escenario, primer mensaje, saludos alternativos ordenables, ejemplos, sistema, instrucciones finales, nota a profundidad, World Info, etiquetas y autor/versión/notas.
- `CharacterEditorDraft` lleva todos los campos que sobrescribe `charaFormatData`; `DataStore.saveCharacter` conserva el JSON desconocido, lorebook, imagen anterior, fecha y nombre de chat. Cambiar el nombre visible no mueve el archivo ni los chats.
- Los chats abiertos reciben la tarjeta editada para los siguientes prompts. Se bloquea editar durante su generación. Las miniaturas incluyen una revisión para reflejar cambios de avatar; lectura, conversión de fotos y escritura fuera del actor principal.
- Regresión nueva en `DataStoreTests.nativeEditorRetainsUntouchedFieldsAndChatIdentity`: campos no editados (incluido un tag con coma), extensiones, lorebook, saludos de grupo, imagen e identidad del chat.
- En el bloque de personajes se agrupó el código en `03703c7f3` y se lanzó un solo build, #12, en verde en 4m 3s; después solo cambió documentación.
- La comprobación visual, Archivos/Fotos, persistencia tras reiniciar y generación con API real requieren el iPhone; el build y los tests no las sustituyen.

## F4: personas (escrito, pendiente de build)

- Biblioteca nativa desde la barra de personajes, el avatar del chat y Ajustes: búsqueda, selección, crear/editar con borrador, avatar desde Fotos, nombre/título, descripción, posición/rol/profundidad y World Info; predeterminada, fijar al chat, vincular al personaje y borrar con confirmación. Opciones de fijación automática y varios vínculos detrás del menú.
- `PersonaLibrary` usa `user_avatar`, `username`, `power_user.personas`, `persona_descriptions`, `default_persona`, `persona_auto_lock`, `persona_allow_multi_connections` y `chat_metadata.persona`. Prioridad de selección: chat → personaje → predeterminada. El editor conserva campos desconocidos y conexiones. La persona única de builds previos se migra conservando su descripción.
- Avatares en `User Avatars/`; cada mensaje propio guarda el `force_avatar` de ST (`/thumbnail?type=persona&file=...`). Se leen referencias locales del chat sin cargar avatares de servidores externos. Se actualizan macros al cambiar persona/chat; las generaciones conservan la identidad y opciones capturadas al arrancar.
- `SettingsWriter` y `ChatWriter` ordenan las escrituras por revisión para que un guardado atrasado no restaure ajustes, mensajes o la persona anterior. Ajustes se guardan también al salir de la app; disco y conversión de fotos fuera del actor principal.
- `ios/Tools/golden/personas.mjs` ejecuta las funciones originales de `public/scripts/personas.js` y `getThumbnailUrl` de `public/script.js`: 15 escenarios con selección, valores por defecto, vínculos, prioridades y borrado. `PersonaTests` añade seis tests (referencias de avatar, migración, conservación de datos y escrituras fuera de orden); total esperado: 140.
- Verificación local: generador de fixtures y `node --check` correctos; aún no se han ejecutado los tests de Swift ni compilado estas vistas. Se mantiene el límite de **un build nuevo como máximo para este bloque** por los minutos del usuario.

## Siguiente paso

1. Verificar el bloque de personas con un único build de Codemagic: 140 tests y la IPA. Si falla, diagnosticar sin relanzar otro build en este bloque.
2. Probar en iPhone: crear dos personas con avatar, seleccionar y editar/cancelar, fijar a chat/personaje y predeterminada, enviar con ambas y reabrir tras reiniciar; comprobar que los mensajes conservan nombre/avatar. Comprobar macros, profundidad/rol/lorebook en el prompt y cambio de chat durante generación. También sigue pendiente la prueba física de personajes, nota del autor, swipes, continuar y generación real de los bloques previos.
3. Continuar F4 con Prompt Manager y presets; después World Info, fondos/temas, Markdown completo y exportar/borrar tarjetas. Importar/exportar copias de personas y su duplicado aún no tienen UI; se pueden copiar los ajustes y avatares por Archivos.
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
