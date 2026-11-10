# Handoff

Estado del port para quien siga. **Actualízalo al terminar cada sesión** (ver `AGENTS.md`).

## Dónde estamos

- **Fase actual: F3 parte 2 y F4 personajes/personas compilan.** Se atienden dos fallos encontrados en la primera prueba de iPhone; Prompt Manager y presets siguen pendientes.
- Retomado el 2026-11-10. Se comprobó el build que había quedado en cola: terminó correctamente, no fue necesario relanzarlo.
- Último build verificado en Codemagic: **`8962ecbe4`**, **#14** (`6af38de16f37641a00178652`), **3m 37s**. **140/140 tests en 16 suites**, `ARCHIVE SUCCEEDED`, empaquetado y publicación de la IPA de 17.28 MB correctos. Pasa la suite de personas con sus 15 escenarios de ST y los tests de persistencia.
- Resultado: https://codemagic.io/app/6af28270ebc43fbcec66adc9/build/6af38de16f37641a00178652
- IPA con personas descargada: **`C:\Users\guapo\Downloads\SillyTavern-personas-8962ecbe4.ipa`** (18,115,057 bytes; contiene el ejecutable y `Info.plist`). Instalar con Sideloadly.
- Intento anterior: `476adf000`, #13 (`6af38c106f37641a001785ae`), falló al compilar STCore en 46s por dos `Bool?`. Se corrigieron las comprobaciones opcionales de `PersonaLibrary` y el mismo patrón en `PersonasScreen`; #14 verifica esa corrección. No hay builds pendientes.
- En iPhone con #14 se vieron el chat de Seraphina y los ajustes. El usuario reportó que OpenAI no se podía seleccionar y que la app se cerraba inmediatamente al enviar. No confirmó con qué conexión y no hay informe `.ips`; no se ha confirmado generación real.
- `STUI/Skeleton` ya no existe: la app arranca en `RootView`.

| Fase | Estado |
|---|---|
| F0 Esqueleto y CI | Hecho (genera IPA; la app abre en iPhone) |
| F1 Datos | Hecho (falta el backup en zip, movido a F5) |
| F2 Motor de prompt | Hecho, verificado contra el código de ST |
| F3 Generación | Núcleo y compilación verificados; corrección de envío escrita, pendiente de Codemagic y de reintento en iPhone |
| F4 Interfaz | Chat y ajustes abren en iPhone; personajes y biblioteca de personas compilan; selector corregido, pendiente de Codemagic |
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

## F4: personas (tests y compilación verificados; dispositivo pendiente)

- Biblioteca nativa desde la barra de personajes, el avatar del chat y Ajustes: búsqueda, selección, crear/editar con borrador, avatar desde Fotos, nombre/título, descripción, posición/rol/profundidad y World Info; predeterminada, fijar al chat, vincular al personaje y borrar con confirmación. Opciones de fijación automática y varios vínculos detrás del menú.
- `PersonaLibrary` usa `user_avatar`, `username`, `power_user.personas`, `persona_descriptions`, `default_persona`, `persona_auto_lock`, `persona_allow_multi_connections` y `chat_metadata.persona`. Prioridad de selección: chat → personaje → predeterminada. El editor conserva campos desconocidos y conexiones. La persona única de builds previos se migra conservando su descripción.
- Avatares en `User Avatars/`; cada mensaje propio guarda el `force_avatar` de ST (`/thumbnail?type=persona&file=...`). Se leen referencias locales del chat sin cargar avatares de servidores externos. Se actualizan macros al cambiar persona/chat; las generaciones conservan la identidad y opciones capturadas al arrancar.
- `SettingsWriter` y `ChatWriter` ordenan las escrituras por revisión para que un guardado atrasado no restaure ajustes, mensajes o la persona anterior. Ajustes se guardan también al salir de la app; disco y conversión de fotos fuera del actor principal.
- `ios/Tools/golden/personas.mjs` ejecuta las funciones originales de `public/scripts/personas.js` y `getThumbnailUrl` de `public/script.js`: 15 escenarios con selección, valores por defecto, vínculos, prioridades y borrado. `PersonaTests` añade seis tests (referencias de avatar, migración, conservación de datos y escrituras fuera de orden), todos en verde en #14; total: 140.
- Verificación: generador de fixtures y `node --check` locales correctos; suite completa, compilación de STUI/STPlatform y empaquetado de la IPA correctos en Codemagic. Quedan pendientes Fotos/Archivos, cambios de persona, persistencia real en iPhone y llamadas a APIs desde ella.
- El primer build (#13) falló en 46s por dos usos de una cadena opcional como `Bool`. `8962ecbe4` aplica `.isTruthy` al `JSONValue?` completo, entre paréntesis, y corrige el mismo patrón en `PersonasScreen.powerFlag`.
- Al retomar con «sigue», se verificó esa corrección con **un solo build nuevo**, #14, en verde en **3m 37s**. No se volvió a compilar después de actualizar la documentación. Los dos intentos del bloque de personas sumaron 4m 23s de duración mostrada por Codemagic.

## Corrección del selector y el envío (escrita)

- Seleccionar OpenAI desde OpenCode Go conservaba la URL de Go, así que el selector volvía a Go. `ChatProvider` cambia al endpoint de OpenAI en ese caso y mantiene una URL compatible ya configurada cuando corresponde. Los ajustes de origen y el planificador ahora coinciden con el proveedor visible.
- Antes de modificar el chat o borrar el borrador, se comprueban modelo, URL y clave cuando hace falta. Las filas muestran una copia estable del mensaje; una vista que SwiftUI está retirando ya no intenta leer el índice de una respuesta vacía eliminada tras un error. Esa ruta era insegura; sin `.ips` no se conoce la causa exacta del cierre de #14.
- Cuatro tests de `STCore` cubren selección y validación. El input `native_smoke` activa seis pruebas de interfaz en el simulador: cambio Go → OpenAI, errores HTTP 401 con DeepSeek y Go, clave ausente, respuesta con y sin streaming. Usan una carpeta temporal y respuestas locales, sin claves reales. El fixture solo compila en `RuntimeTests`; `Release` lo excluye. Falta ejecutar Codemagic para este código.

## Siguiente paso

1. **Verificar en Codemagic con `native_smoke` activado y volver a probar en iPhone.** Cambiar de Go a OpenAI en Ajustes, volver al chat de Seraphina, enviar y comprobar respuesta o aviso sin cierre. Si vuelve a cerrarse, obtener el informe de diagnóstico de la app (`.ips`) con la hora del intento.
2. **Siguiente bloque de F4: Prompt Manager y presets.** Usar `STCore/Prompt/PromptManager.swift`, `OpenAI Settings/`, `public/scripts/PromptManager.js`, `public/scripts/openai.js` y `src/endpoints/presets.js`. También siguen pendientes las pruebas físicas de personajes, personas con avatar y vínculos, persistencia al reiniciar, nota del autor, swipes y continuar.
3. Después: World Info, fondos/temas, Markdown completo y exportar/borrar tarjetas. Importar/exportar copias de personas y su duplicado aún no tienen UI; se pueden copiar los ajustes y avatares por Archivos.
4. F5: grupos, adjuntos/imágenes, Connection Manager, ramas, búsqueda, backup en zip.

## Cómo verificar

- Builds a mano en Codemagic (`https://codemagic.io/app/6af28270ebc43fbcec66adc9/settings`, "Start new build", rama `ios-native`, workflow "iOS (IPA sin firmar)"). Si el panel del navegador está oculto y los clics no llegan, el diálogo responde a `click()` sobre el botón "Start new build" de dentro del diálogo, desde JavaScript.
- Resultado de los tests: paso 3 del build (`?open-step=build-step-3`), línea "Test run with N tests".
- Para probar conexión y envío, activa **Pruebas de envío y conexión en simulador** al lanzar el build. El paso 7 corre después de empaquetar la IPA; publica el log y el `.xcresult`, y recoge informes `.ips` del simulador si falla. El input queda apagado en los builds normales para cuidar minutos.
- Los fixtures de `STCore/Tests/STCoreTests/Fixtures` se regeneran con los scripts de `ios/Tools/golden/` (ver `ios/README.md`).

## Desviaciones conocidas

- El backup en zip pasa a F5; mientras, la carpeta de datos se copia desde Archivos.
- Tokenizadores SentencePiece (Llama 2, Mistral, Gemma…) no se incluyen; esos modelos cuentan con Llama 3.
- `custom_url` con barra final se normaliza (ST la dejaría y pediría `//chat/completions`).
- Los grupos (F5) aún no entran en el planificador: `isGroup` es siempre falso.
