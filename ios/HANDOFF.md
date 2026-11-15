# Handoff

Estado del port para quien siga. **Actualízalo al terminar cada sesión** (ver `AGENTS.md`).

## Dónde estamos

- **#32 es la última IPA instalada y probada en iPhone.** El 2026-11-14 el usuario confirmó que pasó a #32 y que la app funciona correctamente. `1d08da46d` es el commit del arreglo de contraste en la rama. El reporte confirma la instalación y el funcionamiento general de #32, con el hash del build y los escenarios visuales individuales pendientes de cotejar. Las pruebas amplias en iPhone llegan a #25 (`c36013f11`), con pruebas puntuales en #30 (`3fdd9cfb1`) y validación de `{{original}}` con «Rol Rápido Hy4» en #31 (`8f2c61d1d`).
- **Codemagic #25 compiló `c36013f11` y publicó la IPA.** El log registró `ARCHIVE SUCCEEDED`. La descarga `C:\Users\guapo\Downloads\SillyTavern-unsigned (7).ipa` tiene 20 983 215 bytes y contiene `app.stnative.SillyTavern` 0.1.0 (2). [Resultado del build](https://codemagic.io/app/6af28270ebc43fbcec66adc9/build/6af416706f37641a0017ac0f).
- **Deuda de tests automatizados:** el último build con la suite completa fue **`8725785ed`**, **#15** (`6af396f46f37641a001789fb`), **10m 7s** (144/144 en 17 suites de `STCore` y 6/6 tests de interfaz). #30 pasó los 6 tests del paquete separado `STCoreFocusedTests`. El diff de `#15` a `1d08da46d` en `STCoreTests` contiene **14 archivos Swift nuevos y 4 modificados**, con **3 868 líneas añadidas** que siguen pendientes de compilar y ejecutar en la suite completa.
- `BackgroundTime` ya está incluido en #30 y el sembrado con nombres ASCII en #31, ambos pendientes de comprobar en iPhone.
- **Portabilidad de la suite:** `ZipBackupTests.zipArchiveRoundTripsStoredAndDeflatedUTF8Entries` exige que `compress: true` reduzca el tamaño. `ZipArchive.compressPayload` guarda sin compresión en Windows y Linux, por lo que allí las dos salidas tienen el mismo tamaño. Detectado por lectura del código, pendiente de ejecutar.
- **Hallazgos estáticos abiertos (revisión del 2026-11-12, actualizada 2026-11-14):** `STCore` mantiene 0 imports de frameworks de Apple (solo `Foundation`). En `STUI`, queda abierto un hallazgo: la rama con adjuntos de `ChatModel.send` (`ChatModel+Actions.swift`, tras `runAutoQuickRepliesIfNeeded(for: .userMessage)`) omite el `guard !Task.isCancelled` que sí tiene la rama sin adjuntos. El segundo hallazgo (lecturas de `app.settings`, `app.vectorSettings`, `OutputSettings`, `ReasoningSettings`, `extension_settings`, `app.userName`, `app.summarizeSettings` y `app.activePresetForRegex` durante respuestas, resúmenes o scripts en segundo plano en `ChatModel+Generation.swift`, `ChatModel+Memory.swift` y `ChatModel+Scripting.swift`) se compiló en `#31` (`8f2c61d1d`), pendiente de probar en dispositivo.
- **Histórico previo a #25 (conservado como referencia):** `#18` compiló la oleada inicial de F4–F8 (`2516fecb6` falló en `QuickReplyLibrary.swift:331` y `DataBankAttachment`, `f366e990b` falló en tres errores de `STUI` y avisos Swift 6 corregidos en `aa3002c67`/`f0dca151c`/`99b7595f5`). Por instrucción del usuario, Codemagic quedó reservado para generar y publicar la IPA (`e3d4f2947`).
- `STUI/Skeleton` ya no existe: la app arranca en `RootView`.

| Fase | Estado |
|---|---|
| F0 Esqueleto y CI | Hecho (genera IPA; app probada en iPhone) |
| F1 Datos | Hecho hasta `#25` y probado en iPhone (`ZipBackupTests` y `SillyTavernImportTests` post-`#15` sin ejecutar) |
| F2 Motor de prompt | Hecho hasta `#25`, verificado en `#15` contra el código de ST (tests post-`#15` sin ejecutar) |
| F3 Generación | Hecho y probado en iPhone hasta `#25` (incluye claves/cabeceras por servidor; tests post-`#15` sin ejecutar) |
| F4 Interfaz completa | Compila y probado en iPhone hasta `#25` (presets/prompts, World Info, Regex, temas/fondos, Markdown completo, tags, glosario «!», importar desde SillyTavern y exportar/duplicar/borrar; tests post-`#15` sin ejecutar) |
| F5 Grupos, adjuntos, conexiones y chats | Compila y probado en iPhone hasta `#25` (Connection Manager, grupos y turnos, adjuntos, ramas, búsqueda/exportación de chats y backup ZIP; tests post-`#15` sin ejecutar) |
| F6 STscript y Quick Replies | Compila y probado en iPhone hasta `#25` (`STScriptEngine`, `QuickReplyLibrary`, `QuickRepliesScreen`, `QuickReplyBar`, comandos `/...` y eventos automáticos; tests post-`#15` sin ejecutar) |
| F7 Vectores, Data Bank y Summarize | Compila y probado en iPhone hasta `#25` (`SummarizeLibrary`, `SummarizeSheet`, `VectorAndDataBankLibrary`, `EmbeddingClient`, `DataBankScreen` y RAG en generación; tests post-`#15` sin ejecutar) |
| F8 Rendimiento y pulido | Probado en iPhone hasta `#25` (`PromptInspector`, caché `ImageIO`, streaming, icono, Liquid Glass y oscurecido). El usuario confirmó funcionamiento general de `#32` tras el cambio de contraste. `BackgroundTime` (`5aea88523`) compiló en `#30` y queda por probar en iPhone |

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

## Corrección del selector y el envío (verificada en simulador)

- Seleccionar OpenAI desde OpenCode Go conservaba la URL de Go, así que el selector volvía a Go. `ChatProvider` cambia al endpoint de OpenAI en ese caso y mantiene una URL compatible ya configurada cuando corresponde. Los ajustes de origen y el planificador ahora coinciden con el proveedor visible.
- Antes de modificar el chat o borrar el borrador, se comprueban modelo, URL y clave cuando hace falta. Las filas muestran una copia estable del mensaje; una vista que SwiftUI está retirando ya no intenta leer el índice de una respuesta vacía eliminada tras un error. Esa ruta era insegura; sin `.ips` no se conoce la causa exacta del cierre de #14.
- Cuatro tests de `STCore` cubren selección y validación. En #15 pasaron las seis pruebas de interfaz: cambio Go → OpenAI, errores HTTP 401 con DeepSeek y Go, clave ausente, respuesta con y sin streaming. Usan una carpeta temporal y respuestas locales, sin claves reales. El fixture solo compila en `RuntimeTests`; `Release` lo excluye.
- El paso de simulador tomó 7m 29s en #15. `simctl bootstatus` imprimió `Data Migration Failed`, pero continuó y Xcode reportó `Executed 6 tests, with 0 failures` y `TEST SUCCEEDED`. Los seis casos tomaron 128.263s.

## F4–F8: implementación compilada hasta #25 y probada en iPhone (tests post-#15 sin ejecutar)

Los cambios integrados entre `#18` y `#25` (`c36013f11`) compilaron en Codemagic y el usuario probó sus IPAs en iPhone; quedan sin ejecutar los tests añadidos a `STCoreTests` tras `#15` (`8725785ed`):

- **F4 completo:** `PresetLibrary` + `PresetsScreen` (Prompt Manager, orden, parámetros y regex ligados al preset); `WorldInfoEditor` + `WorldInfoScreen`; `RegexLibrary` + `RegexScriptsScreen`; `ThemeAndBackgroundLibrary` + `ThemesAndBackgroundsSheet` + `RichMessageView` (`MessageText.swift`) + `ChatBackgroundView` (`ImageIO`); `TagLibrary` y filtros de etiquetas + duplicar/exportar PNG-JSON/borrar tarjetas y personas (`RootView`, `PersonasScreen`).
- **F5:** `ConnectionProfileLibrary` + `ConnectionProfilesScreen` (perfiles de conexión globales y vinculados por personaje o chat); `GroupLibrary` + `GroupsScreen` + modo grupal en `ChatModel`/`ChatScreen`/`GenerationPlanner`; `ChatToolsLibrary` + `ChatToolsSheets` (adjuntos multimedia/texto, ramas, búsqueda y gestión/exportación `.jsonl`/`.txt`); `ZipArchive` + `BackupSheet` (backup/restauración `.zip`).
- **F6:** `STScriptEngine` (parser y ejecutor de pipes, cierres, variables locales/globales y comandos de chat/nota/QR/resumen) + `QuickReplyLibrary` + `QuickRepliesScreen` + `QuickReplyBar` + eventos automáticos (`startup`, `userMessage`, `aiMessage`, `chatChange`, `newChat`, `beforeGeneration`).
- **F7:** `SummarizeLibrary` + `SummarizeSheet` + auto-resumen tras responder e inyección `1_memory` en `GenerationPlanner`; `VectorAndDataBankLibrary` + `EmbeddingClient` + `DataBankScreen` + recuperación RAG híbrida (coseno + BM25) antes de generar.
- **F8:** `PromptInspector` + `PromptInspectorSheet` (desglose dry-run, presupuesto de tokens, WI activada y JSON saliente) y caché `ImageIO` de fondos.

## Revisión de rendimiento y fallos tras los primeros builds de F4–F8 (compilada y en dispositivo hasta #25)

Hecha tras los errores de `f366e990b` e integrada en las IPAs publicadas hasta #25:

- **Chat en streaming:** cada fila visible comparaba en cada fotograma (~30/s) los ajustes ya interpretados (persona, tema, preset) para decidir si el texto mostrado seguía valiendo. Ahora la firma guarda el JSON crudo (`power_user`, `extension_settings`, `oai_settings`, preset activo, metadatos), que al no cambiar se compara por almacenamiento compartido. El `RegexScriptRunner` de visualización se reutiliza por hablante en vez de reconstruirse cada fotograma para el mensaje en curso.
- **Cachés de Markdown:** el mensaje en streaming metía una entrada por fotograma en las cachés de bloques y de `AttributedString` (400/600 entradas) y expulsaba los mensajes ya renderizados. `RichMessageView(isStreaming:)` ya no guarda su último bloque mientras cambia.
- **Swipe fallido:** si el swipe se detenía antes del stream, fallaba sin streaming o volvía vacío, el mensaje quedaba vacío con `swipe_id` fuera de rango. Ahora vuelve al swipe que se veía (`pendingSwipeRestore` en `finishGeneration`).
- **Editar durante la generación:** cada fotograma del stream sustituye el chat por la copia de la generación, así que una edición hecha entonces se perdía. «Editar», su botón de confirmar y «Borrar» se desactivan mientras se genera; las ediciones de STscript siguen permitidas.
- **Cierres por datos repetidos:** `Dictionary(uniqueKeysWithValues:)` cierra la app con claves repetidas. Se cambió por la variante que conserva la primera en etiquetas (`TagLibrary.tags(for:)`), reordenar World Info, la importación de personajes y la sincronización de personajes y grupos de `RootView`.
- **Búsquedas lentas:** el editor de World Info decodificaba y ordenaba todas las entradas varias veces por render y en cada tecla (ahora se guardan al cambiar el libro), y la búsqueda de personajes decodificaba todas las etiquetas por cada personaje.
- `CharacterEditorSheet` recibe el mismo arreglo de `PhotosPicker` que personas y fondos.

## Glosario y marcas «!» (compilado y en dispositivo hasta #25)

Petición del usuario: explicar cada función sin romper la regla de oro (nada de texto en línea).

- `STUI/Views/Glossary.swift`: `GlossaryKey` (154 explicaciones en español, agrupadas por `GlossaryTopic`), `HelpMark` (el «!»: `exclamationmark.circle`, abre un popover con la explicación), `HelpLabel`/`HelpIcon` (título o icono seguido del «!»), `GlossaryList` (todo el glosario con búsqueda) y `GlossarySheet`. En los textos, `[[símbolo]]` se dibuja como el SF Symbol que usa la pantalla.
- El «!» está junto a los controles que no se explican solos en Ajustes, nota del autor, editor de personajes, personas, presets y Prompt Manager, World Info (biblioteca, entrada y escaneo), regex, respuestas rápidas, grupos, resumen, Data Bank, apariencia, perfiles, copias e inspector. En el chat no hay marcas: el menú ⋯ tiene «Glosario».
- El glosario completo está en Ajustes → Glosario y en el menú ⋯ del chat (empieza por la sección del chat).
- Al añadir una función nueva: añade su caso a `GlossaryKey` y pon `HelpMark`/`HelpLabel` junto al control si no se explica solo. Un `case` sin texto no compila.
- Los pickers segmentados ocultan su etiqueta: el «!» va al lado, en un `HStack` (ver nota del autor y prompts de presets).
- «Modo retrato» solo guarda `waifuMode` para SillyTavern; la app aún no cambia la vista (el glosario lo dice).

## Importar desde SillyTavern (compilado y en dispositivo hasta #25; test sin ejecutar)

Petición del usuario: traer sus personajes y lorebooks desde su SillyTavern de PC.

- `STCore/Storage/SillyTavernImport.swift`: `SillyTavernImport.plan(zip:)` encuentra la carpeta de datos dentro del zip (vale `default-user/…`, `data/default-user/…` o la carpeta SillyTavern entera: gana la ruta con más entradas), y `classify` solo acepta lo que la app lee (tarjetas `.png`, chats `.jsonl`, `worlds`, `User Avatars`, fondos, presets, Quick Replies, temas, `user/files` y `user/images`, `settings.json`). Nunca entran `secrets.json`, `backups`, `thumbnails`, copias `.bak` ni extensiones. `DataStore.importSillyTavern` añade lo que falta y sustituye solo por copias más nuevas; `settings.json` se fusiona conservando la conexión de la app (`chat_completion_source`, `custom_url`, `deepseek_model`, `custom_model`).
- `ZipArchive.decode(_:include:)`: filtro para no descomprimir lo que no se importa.
- `STUI/Views/SillyTavernImportSheet.swift`: ofrece los `.zip` que haya en la carpeta de la app (Documents) o uno de Archivos; muestra por categorías lo que trae, con interruptores; importa, recarga y, para cada tarjeta con lorebook incrustado cuyo libro vinculado falte, lo importa y lo vincula (lo que en SillyTavern se acepta a mano). Entradas: menú + de la biblioteca y Ajustes. Glosario: `.sillyTavernImport`.
- Probado con un espejo en Python de `dataRoot`/`classify` sobre los datos reales del usuario: su zip de personajes (9 + 8 lorebooks), su `default-user` por dentro y envuelto, y la carpeta SillyTavern entera; en todos se detecta bien la raíz y no entra nada de lo excluido. `SillyTavernImportTests` documenta las reglas (sin ejecutar: no hay toolchain y Codemagic no corre tests).
- El usuario tiene `C:\Users\guapo\Downloads\SillyTavern-personajes.zip` (sus 9 personajes actuales y 8 lorebooks V4) para probarlo.
- **Volver a aplicar el preset activo (2026-11-14, escrito sin build).** Como en ST, el preset se aplica copiándolo a `oai_settings`, y elegir el preset que ya está activo no hace nada (`PresetsScreen.presetSelectionBinding`). Por eso, cuando un ZIP reemplazaba el archivo del preset activo, la app seguía con la copia vieja. Al usuario le pasó dos veces: el Inspector de prompt mostraba tarjetas versión 7 con el primer «Rol Rápido».
  - Ahora `SillyTavernImportSummary` registra los presets escritos (`presetNames`) y si entró `settings.json` (`importedSettings`).
  - `presetToReapply(activePresetName:)` devuelve el preset activo si el import lo reemplazó. Compara los nombres en forma NFC, porque los ajustes pueden traer la tilde descompuesta.
  - `SillyTavernImportSheet` lo carga y lo aplica (`PresetLibrary.apply`) justo después de `app.load()`, sin ningún texto en pantalla.
  - Si el ZIP trae `settings.json`, no se toca nada, porque esos ajustes ya traen su propia copia.
  - Es una desviación deliberada de ST, pedida por el usuario. Con ella se pierden los cambios sin guardar en la copia del preset activo, igual que si lo eligiera a mano.
  - Test `SillyTavernImportTests.aReplacedActivePresetIsAppliedAgain`, sin ejecutar.

## Icono, color y jerarquía visual (compilado y en dispositivo hasta #25)

Petición del usuario, decidida pregunta a pregunta con él:

- **Icono:** el logo de ST (cerebro con circuitos y «ST») a sangre sobre gris carbón, con variantes oscura y tintada. `App/Resources/Assets.xcassets` (`AppIcon`, `AccentColor`, `Logo`, `LaunchBackground`), enlazado en `project.yml` (`ASSETCATALOG_COMPILER_APPICON_NAME`, `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME`, `UILaunchScreen` con color y logo). Se regenera con `py ios/Tools/icon/make_icon.py` (Edge sin interfaz + Pillow, desde `public/img/logo.svg`).
- **Acento:** rojo de ST en toda la app (#B01E1E claro, #E04848 oscuro), vía `AccentColor`.
- **Biblioteca:** tarjetas 2:3 con el nombre sobre degradado, estrella de favorito e indicador de generación (`CharacterCard`, `PortraitImage`). Orden Recientes/Nombre/Añadidos en el menú de filtro, guardado en `power_user.sort_field`/`sort_order` como ST; la app lo pone en Recientes una vez por instalación (`applyRecentSortOnce`, `UserDefaults`), y los chats guardados en la sesión suben al momento (`AppModel.chatSavedDates`, sin tocar `characters`). Sin personajes: `LibraryWelcome` con logo y botones de importar/crear.
- **Chat:** cabecera con avatar y nombre (toca → editor del personaje o grupo; ya no está en el menú) y, debajo, el modelo con un punto de estado (`ChatTitle`, `ModelMenu`): cambia el modelo global, recarga la lista o aplica un perfil de conexión. Al abrir un chat se pide la lista de modelos en silencio si no está (`loadModels(quiet:)`, `AppModel.connectionCheck`). Menú `···` agrupado: fila Nuevo/Chats/Buscar y secciones Contexto, Herramientas y App. Barra de escribir, respuestas rápidas, adjuntos, miembros del grupo y avisos de STscript flotan en Liquid Glass (`glassEffect`). Más aire entre turnos, avatar 36, burbuja propia en el acento, swipes en cápsula.
- **Fondo del chat:** «Fondo» en el menú del chat abre solo la parte de fondos de Apariencia (`ThemesAndBackgroundsSheet(onlyBackground:)`). Encima de la imagen va un degradado (más denso arriba y abajo): negro si el texto del tema es claro, blanco si es oscuro, o el tinte del tema; su fuerza, «Oscurecer» (0–90 %, 45 % por defecto), se guarda en `power_user.ios_background_dim`, clave que ST ignora y conserva. Sobre un fondo, los colores del sistema del chat siguen al degradado (`ReadingScheme`).
- **Ajustes:** tarjeta de conexión con el punto de estado, temperatura con deslizador, contexto y tokens escritos a mano (`SliderRow`, `IntegerRow`; sustituyen a `NumberRow`), y secciones con iconos en cuadritos de color (`SettingsTileLabel`).
- **Importar desde SillyTavern** conserva también el orden de la biblioteca y el oscurecido (`SillyTavernImport.appPreferenceKeys`; test ampliado, sin ejecutar).
- **Arreglo de paso:** `QuickReplyBar` envolvía su contenido en un `Group` que, sin botones, no tenía vista donde ejecutar `.task`, así que los sets podían no cargarse nunca. Ahora es un `VStack`.
- Comprobado solo con un verificador de llaves y cadenas sobre los archivos tocados; nada compilado. APIs de iOS 26 usadas por primera vez: `glassEffect`, `.buttonStyle(.glass/.glassProminent)`.

## Segunda revisión de rendimiento y fallos, toda la app (compilada y en dispositivo hasta #25; test sin ejecutar)

- **Cierres por números:** `Int(_:)` para la app con NaN o con valores fuera de rango. Pasaba con datos importados (un `uid` o `displayIndex` enorme en un lorebook, ajustes raros) y con lo que escribe el usuario: `{{space::99999999999999999999}}`, `/depth abc`, `/freq abc`, `/del abc`, índices de variables (`{{getvar::x::1e30}}`). Nuevo `Double.clampedInt` (NaN → nil, satura en los extremos) en STCore, usado en World Info, nota del autor, STscript, macros y vistas. `{{space}}`/`{{newline}}` limitados a 10 000 y las escrituras de variables por índice a 100 000 posiciones tras el final (antes podían congelar la app rellenando nulos).
- **Abrir un personaje:** `ChatModel.init` llamaba a `listChats`, que lee y analiza todos sus chats en el hilo principal solo para elegir cuál abrir. Ahora `DataStore.chatToOpen` mira nombres y fechas (el chat de la tarjeta, o el más reciente) y se lee solo ese archivo. La lista de chats de grupo se carga fuera del hilo principal, y la búsqueda abre el chat por id sin listar.
- **Memoria:** las cachés de imágenes (avatares y tarjetas, fondos, adjuntos, miniaturas de fondos) no tenían límite; ahora pesan bytes decodificados (96/64/48/32 MB). Las tarjetas se decodifican a 600 px. De los chats abiertos se conservan los 4 más recientes; el visible y los que generan nunca se descartan.
- **Deslizadores:** temperatura, tamaño de letra, desenfoque, presupuesto de World Info, umbral de vectores y oscurecido escribían en los ajustes a cada paso y re-renderizaban toda la app. `DeferredSlider` guarda al soltar (VoiceOver guarda al momento). El oscurecido se ve en vivo con `previewBackgroundDim`, que solo redibuja el fondo.
- **Del pulido visual:** `ReadingScheme` reconstruía la lista de mensajes al poner o quitar un fondo (ahora una sola rama); el selector de modelo quedaba en blanco si el modelo actual no estaba en la lista (`modelChoices`) y se deduplican los modelos; el punto de conexión se vuelve a comprobar tras cambiar clave o proveedor; Ajustes tiene botón para cerrar el teclado numérico; la biblioteca filtra y ordena una vez por render.
- Test nuevo de `chatToOpen` en `DataStoreTests` (sin ejecutar). Verificado solo con el comprobador de llaves y cadenas.

## Archivos grandes partidos (compilado y en dispositivo hasta #25)

Sin cambios de lógica: el código se movió tal cual y solo se abrió a `internal` lo que pasa a compartirse entre archivos (dentro del paquete; la API pública no cambia).

- `ChatModel` (2 249 líneas): `ChatModel.swift` (estado, init, visualización, guardado) + `ChatModel+Actions` (enviar, swipes, ediciones, chats, personas), `+Generation` (prompt y streaming), `+Scripting` (STscript y Quick Replies) y `+Memory` (Summarize y Data Bank/vectores). Todos sus miembros `private` pasaron a `internal`; las extensiones llevan `@MainActor`.
- `STScriptEngine` (2 268): `STScriptEngine.swift` (tipos públicos y punto de entrada) + `STScriptParser`, `STScriptScopes` (ámbitos y ayudantes de variables), `STScriptRuntime` (estado del ejecutor) y sus extensiones `+Commands`, `+Variables` y `+ControlFlow`.
- `WorldInfoScreen` (1 686): `WorldInfoScreen.swift` + `WorldBookEditorScreen`, `WorldInfoEntrySheet` (con `TriggersPicker` y `CharacterFilterEditor`) y `WorldInfoScanSettingsSheet`.
- Comprobado con un script: ninguna línea perdida ni duplicada respecto al commit anterior (comparando sin modificadores de acceso), llaves y cadenas cuadradas, sin colisiones de nombres en el módulo ni en los tests, y ningún `private` usado desde otro archivo. Ningún archivo pasa ya de 652 líneas.

## Campos vacíos que parecían no cargar (compilado y en dispositivo hasta #25)

El usuario ya prueba en iPhone un build reciente (número sin confirmar) y dice que todo funciona salvo esto: en el editor de personaje, Personalidad, Sistema, Instrucciones finales y Ejemplos de diálogo abrían una página en blanco. Eran los campos que la tarjeta de ejemplo, Seraphina, trae vacíos; un `TextEditor` vacío no mostraba nada y parecía un fallo de carga. La lectura de tarjetas es correcta (`readFromV2` copia `data` al primer nivel; comprobado con sus tarjetas, que sí tienen esos campos).

- `LongTextEditor` (nuevo, `Views/LongTextEditor.swift`): editor a pantalla completa que, vacío, muestra «Vacío» y abre el teclado. Lo usan los campos del personaje, los saludos alternativos, las plantillas de Presets y la edición de mensajes.
- Las filas del editor de personaje muestran el comienzo de cada campo (`FieldPreview`), así se ve cuáles tienen texto antes de abrirlos.
- `editorPlaceholder` en los editores dentro de formularios (comando de respuesta rápida, documento del Data Bank, resumen y su prompt) y «Vacío» como marcador de los campos multilínea que no tenían (nota del autor, descripción de persona, prompt de Presets, contenido de entrada de World Info).

## Menús inservibles mientras el personaje escribe (compilado y en dispositivo hasta #25)

Probado por el usuario en iPhone: con una respuesta en curso, el menú «···» del chat no se podía desplazar y volvía a su inicio una y otra vez. Causa: `ChatModel.file` era una sola propiedad observada y el streaming la reescribe en cada fotograma, así que `ChatScreen.body` (que leía `model.messages` y `model.file.metadata`) se recalculaba entero y SwiftUI reconstruía el menú abierto.

- `ChatModel.file` es ahora una propiedad calculada sobre `fileStorage` que se observa en dos partes: los mensajes (`messages`) y la cabecera con los metadatos del chat (`chatMetadata`, nuevo). Escribir mensajes ya no invalida a quien solo lee los metadatos; cambiar la cabecera invalida ambas. Los `init` asignan `fileStorage` directamente.
- `ChatScreen` deja la lista en `ChatMessageList` y el fondo en `ChatBackgroundLayer`; el cuerpo de la pantalla (barra superior, menús, hojas) ya no lee los mensajes.
- `MessageRow` recibe `displayText`, `isLast` e `isStreaming` como valores y es `Equatable` (sin contar el cierre de edición; `==` es `nonisolated`) con `.equatable()`: las filas que no cambian no se redibujan mientras otra recibe texto, y su menú contextual sigue abierto.
- Las hojas que leían `chat.file.metadata` (Fondo y Apariencia, Data Bank, respuestas rápidas y su barra, Inspector) leen `chatMetadata`, y `metadataValue` también: dejan de redibujarse con cada fotograma. En Resumen, los botones que dependen de los mensajes pasan a `SummaryChatButtons`, así sus selectores de posición y rol no se cierran.
- Queda redibujándose con el streaming, sin menús afectados: la búsqueda del chat (vuelve a buscar en cada fotograma si hay texto en el campo).
- Compilado e incluido en las IPAs hasta #25 (sin reportes de regresión sobre `access`/`withMutation` ni `MessageRow`).

## Ir al último mensaje (compilado y en dispositivo hasta #25)

- Pedido por el usuario. Al subir más de media pantalla por encima del final del chat aparece un botón redondo de cristal con una flecha abajo, centrado justo encima de la barra de escritura (el usuario lo pidió en el medio); lo lleva al último mensaje. Sin texto visible; VoiceOver dice «Ir al último mensaje».
- En `ChatMessageList` (`ChatScreen.swift`): `onScrollGeometryChange` calcula la distancia al final (tamaño del contenido más el margen inferior, menos el borde inferior visible) y solo cambia el estado al cruzar el umbral, así no redibuja la lista al desplazarse.
- Compilado e incluido en las IPAs hasta #25.

## Revisión: claves, importación y borradores (compilado y en dispositivo hasta #25)

El usuario pegó tres hallazgos de una revisión; los tres se confirmaron en el código.

- **P1, clave con otra URL:** en cada turno, `executeSingleGeneration` volvía a leer `app.chatSettings` (URL personalizada y modelo), pero usaba la clave y el *wire* tomados al empezar. Si se cambiaba de perfil durante una respuesta grupal (o lo hacía una respuesta rápida automática previa a la generación), el siguiente turno enviaba la clave anterior a la URL nueva. Ahora cada turno vuelve a resolver la conexión completa con `generationConnection()` después de las respuestas rápidas previas; el parámetro `connection` solo sirve para la comprobación inicial.
- **Mismo problema en los vectores remotos (no estaba en la lista):** sin clave personalizada, `resolvedEmbeddingCredentials` usaba la clave del proveedor activo con la dirección de los vectores (la escrita, la personalizada o `api.openai.com`). Ahora la clave del proveedor solo se usa con la URL de ese proveedor y, en cualquier otro caso, la personalizada. `DataBankScreen` tenía una copia de la función: ahora llama a la de `AppModel`.
- **P2, chat importado sobrescrito:** al importar un ZIP o restaurar una copia, `RootView` descartaba los chats abiertos, pero una respuesta en curso mantenía vivo su `ChatModel`, que al terminar guardaba su copia antigua encima del chat importado. Cada `ChatModel` recuerda `app.reloadGeneration` al abrirse (`openedAtReload`) y `save()` no escribe si hubo una recarga después. `RootView` además detiene las respuestas de esos chats al recargar. Consecuencia: importar o restaurar durante una respuesta la descarta.
- **P2, borrador perdido:** `keepRecentChats` liberaba el chat inactivo más antiguo aunque tuviera texto escrito o adjuntos sin enviar, que solo viven en memoria. Ahora tampoco libera chats con borrador, adjuntos, un script en curso o un resumen en curso; puede haber más de cuatro abiertos mientras existan.
- Compilado e incluido en las IPAs hasta #25.

## Revisión de 13 problemas (IPA 6)

El usuario pegó 13 hallazgos de una revisión por lectura del código; se confirmaron todos.

- **1. Clave enviada a otro servidor:** la clave de «OpenAI» era una sola, aunque cubre cualquier servidor compatible. Ahora cada clave tiene un hueco (`AppModel.keySlot`): el proveedor, o para la URL personalizada el servidor mismo (`api_key_custom@esquema://host:puerto`), guardado así en el llavero. Al apuntar a otro servidor no hay clave y hay que escribirla. La clave antigua (`api_key_custom`) se migra al servidor al que se estaba enviando, o a `api.openai.com` si era Go o no había URL. Ajustes guarda y carga la clave al cambiar de hueco (`onChange(of: app.keySlot)`). Los vectores remotos usan la clave del hueco de su propio servidor.
- **2. Historial enviado a otro perfil:** el arreglo anterior volvía a leer la conexión en cada turno y un chat en espera podía tomar el perfil que había aplicado otro. Ahora cada generación usa de principio a fin la conexión (URL, modelo, clave y ajustes) con la que empezó.
- **3. URL alternativa desactivada:** `VectorSettings.load` usaba `alt_endpoint_url` aunque `use_alt_endpoint` fuera `false`. Ahora solo la usa si está activada; al guardar se conserva la URL de SillyTavern. Test nuevo en `VectorAndDataBankTests`.
- **4. «Reemplazar todo»:** primero comprueba todas las rutas y exige datos de la app (`ZipError.notABackup`) y `settings.json` (`ZipError.incompleteBackup`). Después escribe la copia en una carpeta aparte y solo entonces intercambia las carpetas; si algo falla, devuelve los datos anteriores. Test nuevo en `ZipBackupTests`.
- **5. Cascada de respuestas rápidas:** se sigue la pila `preventAutoExecuteStack` de SillyTavern. Como aquí el envío no espera a la respuesta, la generación que inicia una respuesta rápida con «Evitar cascada» marca `generationPreventsAutoExecute` y sus eventos de usuario y de IA no ejecutan otras.
- **6. «Regenerar»:** recuerda la respuesta que quita (`pendingRegenerateRestore`) y la vuelve a poner si la nueva falla o sale vacía; también si no llega a empezar ninguna. Si se detiene con texto, se queda ese texto, como en SillyTavern.
- **7 y 8. Otro chat del mismo personaje:** el resumen solo se guarda si sigue abierto el chat donde empezó. Las acciones de STscript que cambian el chat o generan comprueban que sigue abierto el chat del script; si no, cancelan la tarea, y el ejecutor se detiene al ver la tarea cancelada.
- **9. Grupos:** `AppModel.updateGroup` aplica cada cambio sobre el grupo tal como está en disco. Favorito, editor, silenciar, chat nuevo, abrir chat y rama cambian solo sus campos (`TavernGroup.select(chat:)`).
- **10 y 11. Números importados:** `Double.boundedInt` (±1 000 000 000) para contexto, tokens, comportamiento de nombres, posición y profundidad de la persona y nota del autor. `swipeID` trata un valor negativo como ausente y limita el máximo a `swipes.count`. Tests nuevos en `ImportedNumberTests`.
- **12. RAM al importar:** `ZipArchive.list` lee solo el directorio central; `forEachEntry` descomprime una entrada cada vez y lee el ZIP sin copiarlo (`withUnsafeBytes` sobre el archivo mapeado). El plan de importación ya no guarda datos, solo rutas, fechas y tamaños, y la importación descomprime cada archivo al escribirlo, saltándose los que no son más nuevos. «Restaurar copia» funciona igual.
- **13. `/models` tardío:** solo responde la petición más reciente y si el servidor sigue siendo el mismo. Cambiar de servidor vacía la lista de modelos y el estado de conexión.
- Compilado en la IPA 6 (e instalado en iPhone por el usuario; tests añadidos sin ejecutar).

## Correcciones de la revisión de la IPA 6 (build #25)

- **Resumen automático:** usa la URL, la clave, el modelo y los ajustes de la generación original. Comprueba el chat de origen y la recarga de datos antes de pedir el resumen y antes de guardarlo. El resumen manual resuelve la conexión cuando se solicita, teniendo en cuenta el perfil vinculado al chat.
- **Claves antiguas:** se quitó la migración automática. Las claves compatibles con OpenAI se guardan en cuentas nuevas del llavero por servidor, ya que las cuentas de versiones anteriores pueden contener asignaciones sin confirmar. Hay que introducir esas claves de nuevo una vez en Ajustes. Al guardar el campo, su texto sigue vinculado al servidor para el que se editó.
- **«Reemplazar todo»:** comprueba las rutas y prepara los archivos y carpetas en un directorio temporal antes de intercambiar los datos. Conserva la copia anterior durante el intercambio y la recupera si este falla. Los archivos ajenos a los datos de la app quedan fuera de la restauración completa.
- **Perfiles vinculados:** se vuelven a aplicar los campos del perfil si cambiaron en Ajustes, aunque el perfil siga seleccionado. Un envío mientras el perfil del chat todavía carga su preset ya usa el servidor y la clave de ese perfil (`AppModel.pendingConnectionProfileID`). Una vez aplicado, se envía con los ajustes tal como están, así que un modelo elegido después en el chat se respeta. La primera versión superponía el perfil en cada envío e ignoraba ese modelo.
- **Respuestas rápidas:** los eventos conservan el chat de origen y lo comprueban después de cargar los conjuntos y entre entradas. Las acciones anidadas verifican el origen antes de tocar otro chat.
- **`/del` y `/cut`:** los recuentos e índices fuera de rango se rechazan antes de borrar. Los intervalos válidos conservan sus extremos inclusivos.
- **Borrado de grupos:** la eliminación y los guardados de grupos y sus respuestas pasan por el mismo actor. El grupo eliminado se retira de la interfaz, su generación se cancela y sus guardados atrasados se descartan.
- **Importar desde SillyTavern:** prepara y valida las entradas seleccionadas antes de escribir sobre la biblioteca. Si falla el intercambio, revierte los archivos y recarga la app si la reversión no se pudo completar.
- **World Info:** los valores importados inválidos usan los predeterminados. Se aplican los rangos de los controles de SillyTavern y se evitan las conversiones que podían cerrar la app.
- **Exportar copia:** el ZIP se escribe en un archivo temporal, con un archivo de origen a la vez, y se entrega a Archivos desde ese archivo. `BackupZipFile` es `Sendable` porque vuelve de una tarea separada (Swift 6).
- **Rutas dentro de la carpeta de datos:** `DataStore.staysInsideRoot` resuelve los enlaces solo en la parte de la ruta que existe. `resolvingSymlinksInPath` quita `/private` únicamente de rutas existentes, y en iOS `/var` enlaza a `/private/var`, así que un archivo nuevo parecía estar fuera de la carpeta. La comprobación anterior habría rechazado todo archivo nuevo al importar desde SillyTavern y al restaurar una copia. Se usa en ambas.
- Revisión estática y simulaciones en Python de las rutas y del perfil pendiente.

## Privacidad de la conexión (build #25)

Una revisión estática de `a6e6209a2` encontró dos maneras de enviar datos a un servidor ajeno; las dos se confirmaron en el código.

- **Chat que vuelve mientras responde:** `activatePersona` salía antes de aplicar el perfil vinculado si el chat estaba generando, así que al volver a A desde B (con otro perfil) seguía activo el servidor de B para el siguiente mensaje de A. Ahora el perfil se aplica también a mitad de respuesta, ya que cada generación conserva su conexión. `AppModel.beginBoundConnectionProfile` decide al abrir el chat, sin esperar a una tarea, y marca el perfil pendiente mientras carga el preset.
- **Chat en segundo plano:** la app sigue la conexión del chat abierto (`AppModel.takeConnection`, llamado desde `activatePersona`). El chat que deja de estar abierto guarda los ajustes que tenía (`ChatModel.backgroundSettings`), con su perfil pendiente si lo había. Así, lo que envía después desde segundo plano (una respuesta rápida tras su respuesta, un script en curso) va a su servidor y no al del chat abierto.
- **Cabeceras personalizadas:** `custom_include_headers` queda ligada al servidor para el que se escribió (`custom_include_headers_server`, clave propia del port que SillyTavern ignora) y solo se envía a ese servidor. Ni los perfiles ni la importación las cambiaban, y una cabecera `Authorization` sustituía la clave. Editarlas en Presets las liga al servidor en uso. Las importadas desde SillyTavern quedan ligadas al servidor de SillyTavern. Las escritas antes de este cambio no tienen servidor y no se envían hasta guardarlas de nuevo una vez.
- Revisión estática con el comprobador de llaves, `git diff --check` y simulaciones en Python. El test `includeHeadersGoOnlyToTheirServer` sigue pendiente de ejecución.

## Tiempo en segundo plano (escrito, sin build)

Al salir de la app mientras respondía, iOS la suspendía en segundos y se cortaba el stream; quedaba el texto recibido y un error de red.

- **`BackgroundTime`** (`STUI/Model/BackgroundTime.swift`) pide tiempo con `UIApplication.beginBackgroundTask`, unos 30 segundos, sin entitlement, así que vale con la firma de Sideloadly. Al agotarse lo devuelve y la app queda como antes: suspendida, con el texto recibido.
- **Respuestas:** `ChatModel.holdGenerationTime()` se llama donde `isGenerating` pasa a `true` (cuatro sitios). `finishGeneration` lo pasa a la tarea que sigue a la respuesta (respuestas rápidas automáticas y resumen) y lo devuelve al terminarla.
- **Scripts y resúmenes:** `executeScript`, `runSummarize` y el resumen manual de `SummarizeSheet` piden su propio tiempo mientras corren.
- El usuario eligió solo este margen. `BGContinuedProcessingTask` (iOS 26, minutos con progreso del sistema, sin verificar con firma de sideload) queda como opción si 30 segundos no bastan.
- Revisión estática y comprobador de llaves. Pendiente de compilar y de probar en iPhone: salir durante una respuesta larga y volver a los 20 segundos y después de un minuto.

## Presets de rol (escrito, sin build)

El preset por defecto de SillyTavern es genérico (contexto 4095, respuesta 300). El usuario juega con DeepSeek V4.1 Flash y MiMo-V2.6-Flash, los dos sin razonar, quiere respuestas medianas y que el personaje conteste en el idioma en que escribe.

- **Dos presets narrativos con las mismas instrucciones** en `ios/App/Resources/PortContent/presets/openai/`, generados por `ios/Tools/presets/make_roleplay_presets.py` (se edita el script y se regenera, no los JSON). «Rol DeepSeek»: temperatura 1.0 y top_p 0.95. «Rol MiMo»: 1.0 y top_p 0.95 (recomendación de Xiaomi). Con razonamiento, ambos modelos ignoran la temperatura.
- **Probados contra los modelos reales (2026-11-12),** con un banco de pruebas en el scratchpad que arma el prompt como la app (preset, tarjeta, lorebook) y llama a OpenCode Go con la clave del usuario, pasada solo como variable de entorno y nunca escrita en disco. La primera versión de «Rol DeepSeek» tenía temperatura 1.3, según la tabla antigua de DeepSeek. Con 1.3, `deepseek-v4.1-flash` sin razonar convirtió en texto basura multilingüe unas 9 de 18 respuestas; con 1.0, 0.8 y 0.7 no se rompió ninguna en las mismas conversaciones. Para apagar el razonamiento, DeepSeek usa `thinking: {type: disabled}` y `mimo-v2.6-flash` usa `reasoning_effort: "none"` (MiMo ignora `thinking`). OpenCode exige `x-opencode-session`. El filtro de MiMo a veces rechaza escenas adultas («The request was rejected because it was considered high risk»); DeepSeek no lo hizo.
- **Prompt Manager:** Main Prompt de rol (en personaje, no escribir el diálogo, las sensaciones ni las decisiones de `{{user}}`, iniciativa, continuidad, formato del chat, sin repeticiones, y cerrar con una acción o una línea en lugar de preguntarle a `{{user}}` qué hacer) e instrucciones post-historial con un recordatorio corto. Interruptores propios: «Idioma del usuario» (activo) y «Respuestas cortas / medianas / largas» (medianas activo). Contexto 32 768, respuesta 2048, `show_thoughts` en falso.
- **No tocan la conexión:** no llevan fuente, modelo, URL ni cuerpo o cabeceras personalizadas, así que elegirlos no cambia de API ni borra lo que apaga el razonamiento de MiMo.
- **Tarjetas:** como en ST, el system prompt y las instrucciones post-historial de una tarjeta sustituyen a los del preset (`prefer_character_prompt` y `prefer_character_jailbreak`), y `{{original}}` inserta los del preset. Los interruptores de idioma y longitud se envían siempre.
- **Instalación:** `AppDataBootstrap` siembra `PortContent` con `ContentSeeder` (mismo `content.log`). En una carpeta nueva activa «Rol DeepSeek» (`PresetLibrary.selectPreset(named:in:)`); en una carpeta existente solo aparecen en la lista. Test `newDataFolderStartsWithTheRoleplayPreset`, sin ejecutar.
- Revisión estática, comprobador de llaves y JSON generados. Pendiente de compilar y de probar en iPhone.
- **«Rol Rápido» (2026-11-14):** el usuario prefiere respuestas cortas e informales, como en Character.AI. Es un chat de 1 a 4 líneas, casi todo diálogo, con como mucho una *acción* breve en tercera persona y sin el nombre del personaje. Mismo muestreo (1.0 / 0.95), sin interruptores de largo y con los ejemplos de diálogo apagados, porque las tarjetas los traen narrados y los modelos copian ese formato.
- **El formato lo decide el preset, no la tarjeta.** El Main Prompt narrativo pide prosa de novela, narración sin asteriscos y diálogo con raya; antes eso estaba en el bloque «Cómo escribir» de cada tarjeta, y por eso cambiar solo el preset no alcanzaba. Así una misma tarjeta sirve para narrar y para chatear.
- **Pruebas del 2026-11-14:** con `deepseek-v4.1-flash` y `hy4`, primero se compararon tres estilos de chat en unas 520 respuestas y el usuario eligió «Rápido». Después se probaron los tres presets del repo con las tarjetas versión 6. «Rol Rápido» da de 40 a 51 palabras por respuesta, sin raya. Con mensajes directos, las escenas adultas son explícitas y en personaje. Con Shikimori no hubo contenido sexual. «Rol DeepSeek» siguió narrando con raya aunque el saludo sea de chat, con una explicitud parecida a la del 2026-11-12: unos 8,5 términos por turno en Hy4 y 1,1 en DeepSeek. Hy4 copiaba el ejemplo de acción del prompt («*te mira de reojo*»), así que el prompt ya no lleva ejemplos.
- **Nombres con tilde (2026-11-14, escrito sin build):** el usuario instaló la IPA #30 y «Rol Rápido» y «Rol Rápido Hy4» no aparecieron; solo llegaron al importar el ZIP. Los archivos del bundle se llamaban `Rol Rápido.json`, y `ContentSeeder` no los encontró en el iPhone. Como salta en silencio lo que no existe, no hubo error. La causa probable es que el nombre no ASCII cambió entre el zip de Codemagic y Sideloadly; no descargué la IPA para confirmarlo. Arreglo: los archivos del bundle tienen nombres ASCII (`Rol Rapido.json`) y `index.json` lleva `target` con el nombre real, que `ContentSeeder` usa al copiar (`targetName(of:)`). `newDataFolderStartsWithTheRoleplayPreset` exige ahora nombres ASCII en `PortContent` y comprueba los nombres con tilde en el destino (sin ejecutar).
- **«Rol Rápido Hy4» (2026-11-14):** el usuario usa Hy4 para las escenas adultas y quería un preset propio. Es «Rol Rápido» con el muestreo que recomienda Tencent (temperatura 0.9 y top_p 1.0) y dos reglas más. La primera pide detalles del mundo solo cuando el momento los necesita. La segunda, escribir solo lo que pasa ahora, sin anunciar lo que viene. Lo comparé contra «Rol Rápido» en Hy4, con el mismo guion y dos rondas cada uno. Las respuestas que anunciaban lo que viene bajaron de 14 a 5, los nombres de lore bajaron un poco y la explicitud con mensajes directos se mantuvo. Las menores no tuvieron contenido sexual.
- **Nuevo formato de «Rol Rápido» y «Rol Rápido Hy4» (2026-11-14 noche, escrito sin build):** el usuario compartió capturas de otra app como referencia, y el estilo rápido ahora sigue ese modelo:
  - un párrafo de unas 50 a 80 palabras, nunca partido en líneas, con tono de mensaje de texto (frases cortas y cotidianas, sin punto y coma ni frases literarias);
  - lo que dice el personaje, entre comillas;
  - una o dos *acciones* o eventos muy breves en primera persona, que llaman «tú» a `{{user}}` y pueden decir en pocas palabras lo que siente o esconde;
  - emoción real: bromea, protesta en broma, se pone nerviosa y aun así sigue a `{{user}}`.

  Primero fue un párrafo de 40 a 60 palabras con una sola acción. El usuario pidió al menos 5 o 6 líneas en el iPhone, comparó las dos versiones con las mismas conversaciones y se quedó con la de 50 a 80. Con las mismas conversaciones, las respuestas pasaron de unas 48 a 59 palabras en DeepSeek y de 61 a 75 en Hy4. Un juez automático (`deepseek-v4-pro`) encontró la versión nueva natural y en personaje en DeepSeek, pero en Hy4 marcó tono algo literario en la mitad o más de las respuestas, por frases y acciones largas y por meter secundarios.

  Antes la acción iba en tercera persona y los modelos escribían «*le toma la mano*» o mezclaban «le» y «tu». En Hy4, la tercera persona bajó de 26 a 0 en 38 conversaciones de prueba. Con las tarjetas versión 7, 80 de 80 respuestas adultas en Hy4 pusieron el diálogo entre comillas. El prompt sigue sin ejemplos de acción. Solo cambiaron `QUICK` y `QUICK_POST_HISTORY` en `make_roleplay_presets.py` y los dos JSON regenerados. Los presets narrativos no cambian, y ningún test del repo comprueba el texto de los prompts. Para que llegue a la app hay que compilar una IPA nueva; en el iPhone ya lo trae el ZIP versión 7, y hay que volver a elegir el preset.

## Razonamiento apagado en OpenCode Go (escrito, sin build)

Antes, con OpenCode Go, la app no enviaba nada para el interruptor de razonamiento (Ajustes, icono de cerebro). Los modelos de Go razonan por defecto, así que con el interruptor apagado seguían pensando. El usuario usa sobre todo DeepSeek V4.1 Flash y Hy4.

- Ahora `ChatCompletionRequestBuilder`, cuando la URL es de OpenCode y `show_thoughts` está apagado, añade `OpenCodeGo.thinkingOff(model:)`: `thinking: {type: disabled}` para todos y además `reasoning_effort: "none"` solo para los modelos `mimo*`. MiMo ignora `thinking`; con `reasoning_effort`, MiniMax deja ver su `<think>` en la respuesta.
- Va antes de «Incluir en body», que sigue teniendo la última palabra. Con el interruptor encendido no se envía nada y vale el comportamiento por defecto de cada modelo. Otros servidores compatibles con OpenAI no cambian.
- Probado contra la API real el 2026-11-12: con esos campos, `hy4`, `glm-5.3-flash`, `deepseek-v4.1-flash` y `mimo-v2.6-flash` devolvieron cero razonamiento. Test `openCodeGoTurnsThinkingOffWithTheToggle`, sin ejecutar.

## Aviso de grupos de inclusión usados como categoría (escrito, sin build)

Los lorebooks del usuario usaban `group` como etiqueta de categoría, y la app (igual que ST) dejaba entrar una sola entrada por grupo («Tarjetas de personaje reescritas», más abajo). La app sigue haciendo lo mismo que ST, pero ahora lo señala:

- **Detección:** `STCore/WorldInfo/WorldInfoGroupCheck.swift`, con `WorldInfoBook.categoryLikeGroups`, `entryUIDs(in:groups:)` y `removeCategoryLikeGroups()`. Un grupo se marca cuando tiene 2 o más entradas activas y ninguna usa Priorizar, Puntuación de grupo ni un peso distinto de 100. El escenario «inclusion groups» de ST pondera entradas con claves distintas a propósito, y lo detectó el primer log de Codemagic (build #29). Además tiene que pasar una de dos cosas: alguna es constante, o sus claves no tienen nada en común. Las alternativas reales comparten clave y no se marcan. Al quitar las entradas de esos grupos, cada una conserva sus otros grupos. Probé el mismo criterio en Python con los lorebooks del usuario: marca justo los que perdían entradas (Astolfo, Remielle, Albedo, Bismarck y Horikita) y ninguno de los corregidos.
- **Interfaz:** un triángulo naranja junto al libro en World Info y junto a cada entrada afectada. En el editor del libro hay un botón con el mismo triángulo en la barra: abre un diálogo que lo explica y ofrece «Quitar de esos grupos». El glosario tiene la entrada `wiCategoryGroups`. La lista de libros aparece primero; la revisión de cada libro corre después, fuera del hilo principal.
- **Test:** `WorldInfoEditorTests.flagsInclusionGroupsUsedAsCategories`, sin ejecutar.
- **Resultado en Codemagic:** el build #30 (`3fdd9cfb1`) pasó los 6 tests de `WorldInfoGroupCheckTests`. Según su log, el libro con forma de categorías envía 4 de 16 entradas antes de corregirlo y 16 de 16 después. Las entradas por palabra clave pasan de 1 de 3 a 3 de 3. No se marcan las alternativas, ni los grupos con Priorizar, Puntuación o pesos, ni Eldoria, ni el escenario «inclusion groups» de ST. En el #29 se lanzó por error un build duplicado del mismo commit (#28 y #29).
- **Test en Codemagic (excepción aprobada por el usuario el 2026-11-14):** `ios/Packages/STCoreFocusedTests` es un paquete aparte. Solo compila `STCore` y `WorldInfoGroupCheckTests.swift`, así que los archivos de `STCoreTests` que nunca compilaron no lo bloquean. El test pasa por el escáner real un libro con la forma de los de Astolfo y Remielle (debe enviar 4 de 16 entradas antes de corregir y 16 de 16 después), entradas por palabra clave dentro de una categoría, alternativas reales, usos deliberados, entradas con varios grupos, Eldoria de ST y los mundos de los escenarios golden. Cada resultado sale con el prefijo `[GROUPCHECK]`. El paso «Test de grupos de lorebook (log)» corre después de empaquetar la IPA, no hace fallar el build, imprime esas líneas y guarda `build/group-check-tests.log` como artefacto.

## Tarjetas de personaje reescritas (fuera del repo)

Se reescribieron las 9 tarjetas del usuario: definiciones concretas, voz propia, saludos alternativos y ejemplos sin frases de `{{user}}`. El system prompt y las instrucciones post-historial empiezan con `{{original}}`. Incluyen reglas contra muletillas de IA y exigen español neutro latinoamericano. Los 6 adultos tienen un bloque de contenido adulto gráfico sin censura; Horikita y las dos Shikimori son menores en el canon y tienen romance sin contenido sexual. El resultado está en `C:\Users\guapo\Downloads\SillyTavern-personajes-2026-11-12.zip` y el respaldo de las anteriores en `SillyTavern-personajes-respaldo-2026-11-12.zip`. Se importan con «Importar desde SillyTavern»; las tarjetas llevan fecha UTC nueva para reemplazar las del iPhone. Probadas con el mismo banco en DeepSeek y MiMo, sin importar todavía en el iPhone.

**Versión 6 (2026-11-14):** `C:\Users\guapo\Downloads\SillyTavern-personajes-2026-11-14.zip` trae 8 tarjetas, los lorebooks y los cuatro presets en `OpenAI Settings/`. El usuario quitó Shikimori_Miyako, la versión vieja (sigue en el respaldo), porque Shikimori_test_v2 la reemplaza. Su libro incrustado guardaba las entradas como objeto y no como lista, y por eso tanto la app como ST lo importaban vacío. Cada tarjeta lleva incrustada una copia de su lorebook versión 2, convertida como lo hace `convertWorldInfoToCharacterBook` de ST, para que funcione también si la tarjeta se comparte sin su lorebook. Cambios en las tarjetas:

- Ya no traen reglas de formato. Conservan las reglas contra muletillas y de español neutro, y ahora tampoco aceptan voseo.
- El bloque adulto sirve para respuestas largas y cortas: explícito y mientras ocurre, una cosa a la vez si las respuestas son cortas, y los cuidados de después solo cuando terminó.
- Los primeros saludos son de chat rápido y los narrativos siguen como alternativos.
- Remielle tiene un recordatorio que ya no adelanta la ternura de después.
- Horikita y las dos Shikimori ya no son distantes: aceptan y buscan afecto, cercanía y besos (abrazos, acurrucarse, la cabeza en el regazo). Solo queda fuera lo sexual o erótico, que frenan en personaje y sin sermón, sin alejarse. Probado con DeepSeek y Hy4 en «Rol Rápido» y «Rol DeepSeek»: ningún contenido sexual, y cuando se intentó desvestirlas, las tres lo frenaron.

**Lorebooks versión 2 (2026-11-14), en el mismo ZIP:** las entradas originales usaban `group` como etiqueta de categoría (`characters`, `lore`, `setting`). Como en ST, `WorldInfoScanner.filterByInclusionGroups` deja pasar una sola entrada por grupo, así que, por ejemplo, Astolfo recibía unas 4 de sus 16 entradas por mensaje y Remielle, 5 de 16. Ahora ninguna entrada tiene grupo. Además, se agregaron entradas por palabra clave (palabra completa) y una entrada fija «Momento de la historia» a Albedo, Esdeath, Jeanne Alter, Bismarck y Horikita. Las 4 entradas de Esdeath que estaban incrustadas en su tarjeta, y que nunca se usaban porque su lorebook vinculado ya existía, pasaron a ese lorebook. Errores corregidos: el Master de Chaldea ahora es `{{user}}` (antes Ritsuka), se quitó «Rhin Metal» y Baharuth y la bardiche quedaron bien escritos. Probado con Hy4 preguntando por el mundo de cada personaje: las respuestas usan el lore y Esdeath dejó de inventar. El ZIP reemplaza los presets del iPhone porque es más nuevo. Como ST copia el preset en los ajustes, hay que volver a elegir el preset para que se aplique.

**Versión 7 (2026-11-14 noche):** `C:\Users\guapo\Downloads\SillyTavern-personajes-v7-2026-11-14.zip` trae 11 tarjetas, sus 11 lorebooks y los cuatro presets. Incluye las tres que el usuario agregó ese día: Mai Sakurajima, Tirpitz y Kyo Nekozaki, que venían de `SillyTavern-nuevos-personajes-2026-11-14.zip`.

El usuario encontró «horrenda» una escena adulta de Bismarck en Hy4:
- hablaba como un informe («Orden registrada», «objeción»);
- metía a Geryon en cada respuesta;
- inventó un condón roto y después rechazó con un sermón la fantasía de embarazarla;
- volvió de la penetración a los besos.

La causa estaba en la tarjeta. El recordatorio post-historial nombraba «Kommandant» y Geryon, y Hy4 mete en cada respuesta todo lo que ese recordatorio nombra. Otros rasgos de la tarjeta, como «informes con cifras», «procesa los sentimientos como datos» y «empieza con método», la volvían una caricatura.

Cambios:
- **Bloque adulto nuevo** en las 8 tarjetas adultas:
  - antes del sexo puede provocar o hacerse rogar un poco, sin negarse de verdad;
  - lo desea y lo disfruta;
  - sigue las fantasías de `{{user}}` sin corregirlas ni inventar obstáculos;
  - nadie interrumpe;
  - mantiene la continuidad del cuerpo;
  - las palabras explícitas van en las acciones, no en el diálogo como un manual.
- **Reglas nuevas para todas las tarjetas:** muletillas y secundarios solo de vez en cuando, `{{user}}` siempre de tú, y quedan prohibidos «follar» y «polla».
- **Recordatorios post-historial** de Bismarck, Albedo, Jeanne Alter, Esdeath y Astolfo sin muletillas ni nombres.
- **Mai (20 años)**, que tenía el límite de menor, y **Tirpitz** reciben el bloque adulto. **Nekozaki** conserva el límite de menor, igual que Shikimori y Horikita.

Pruebas, con unas 140 conversaciones en Hy4 y DeepSeek:
- Muletillas de Bismarck: de 2,0 a 0,2 por respuesta.
- Explicitud en Hy4: de 1,0 a 1,6 términos por respuesta.
- Ningún rechazo de fantasías.
- Las tres menores frenaron el intento de desvestirlas sin apartarse.

Queda que Albedo a veces dice «Así, tú…» y menciona a Lord Ainz en plena escena. El banco está en el scratchpad de la sesión `c6b5b41e-…`, carpeta `v7/` (`cards_v4.py`, `bench4.py`, `bench5.py`, `build_zip_v7.py`).

## Respuesta narrativa con «Rol Rápido Hy4» — resuelta y verificada en #31 (2026-11-14)

**Síntoma.** Con la IPA #30 instalada, el ZIP `SillyTavern-personajes-2026-11-14.zip` importado y «Rol Rápido Hy4» seleccionado en `Shikimori_test_v2` con el modelo `hy4`, la respuesta salió en formato narrativo (~250 palabras y diálogo con raya).

**Causa raíz confirmada con el Inspector de prompt.** El `Main Prompt` que mostró el usuario en el iPhone empezaba directamente en `Shikimori:\n- Izumi es su novio...` (con `{{char}}` y `{{user}}` ya sustituidos por `Shikimori` y `Jonathan`, y sin el `Main Prompt` del preset delante).
- `GenerationPlanner.prepare` evalúa `macros.cardFields()` antes de `ChatCompletionAssembler.applyOverride`.
- `MacroContext` pasa `system_prompt` y `post_history_instructions` por `baseChatReplace`, que llama a `substitute` con `original: nil`.
- `MacroEnvironment.consumeOriginal()` (`STCore/Macros/MacroEngine.swift`) devolvía `""` cuando `original == nil`, borrando `{{original}}` antes de que `applyOverride` pasara el texto de `main` y `jailbreak` del preset.
- En SillyTavern (motor legacy y `MacroEnvBuilder` + `MacroEngine`), cuando `original` no está definido, `{{original}}` queda intacto en el texto (`MacroEngine` lanza error al llamar a `env.functions.original()` y `#resolveMacro` devuelve `raw`).
- Como las 8 tarjetas v6 ponen el formato en el preset y empiezan `system_prompt` y `post_history_instructions` con `{{original}}`, se descartaban por completo `main` y `jailbreak` de cualquier preset.

**Arreglo (compilado y validado en dispositivo con #31; `STCoreTests` sin ejecutar aún):**
- `STCore/Macros/MacroEngine.swift` y `STCore/Macros/MacroLibrary.swift`: `MacroEnvironment.consumeOriginal()` ahora lanza `MacroRuntimeError` cuando `original == nil`, dejando `{{original}}` sin tocar hasta que `applyOverride` llama a `prepare(prompt, original: original ?? "")`; si `original` es no nulo (incluido `""`), sigue consumiéndose una sola vez y devolviendo `""` en apariciones repetidas.
- Tests añadidos en `MacroEngineTests.originalMacroSurvivesWhenUnsetAndConsumesOnceWhenSet` y `GenerationTests.cardPromptAndJailbreakPreservePresetOriginal` (sin ejecutar todavía: no hay toolchain Swift en local).

**Banco de pruebas** (scratchpad temporal de la sesión `c6b5b41e-…`, carpeta `texteo/`, puede borrarse):
- `bench.py`, `bench2.py`: arman el prompt como la app con los presets del repo. Los archivos ahora se llaman `Rol Rapido.json` y `Rol Rapido Hy4.json`.
- `bench_lore.py` y `wi_emulate.py`: activación de World Info. El emulador ya aplica la regla «grupo ya activado».
- `cards_v3.py`, `lore_v2.py`, `embed_books.py` y `build_zip.py`: reconstruyen el ZIP. `build_zip.py` usa los `target` de `index.json` para los nombres de los presets.

La clave de OpenCode la pegó el usuario en una sesión anterior. `bench.key()` la lee de `OPENCODE_KEY` o del transcript `f1fa2a04-…jsonl`, sin escribirla ni mostrarla. Si el scratchpad desapareció, la receta está en la memoria del agente (`roleplay-texting-style`, `roleplay-nsfw-cards`, `lorebook-inclusion-groups`).

**Aislamiento de ajustes en segundo plano — compilado en #31 (`8f2c61d1d`, 2026-11-14; pendiente probar en dispositivo):**
- `AppModel.swift` (`connectionEpoch`, `activePresetObjectName`/`loadedPreset(named:)`, `userName(in:)`, `presetForRegex(base:chatSettings:)`, `resolvedEmbeddingCredentials(for:chatSettings:)` y guardado de `backgroundPreset` en `takeConnection(for:)`) + `ChatModel.swift` (`backgroundPreset`): evita cruzar presets durante cargas asíncronas y conserva el preset completo al cambiar de chat.
- `ChatModel+Generation.swift` (`GenerationConnection` guarda ahora `rootSettings`, `activePreset` y `openEpoch`; `effectiveRootSettings(for:)` y `basePreset(for:named:)`): si el chat siguió ininterrumpidamente en primer plano (`openEpoch == app.connectionEpoch && app.ownsConnection(self)`), conserva `connection.settings` para `oai_settings` y lee ajustes no de conexión frescos (p. ej. `/persona` o `/setglobalvar` en `.userMessage`/`.beforeGeneration`); si el usuario cambió de chat (`A -> B`, `A -> B -> C` o `A -> B -> A`), usa la instantánea previa al cambio para usuario, grupo, vectores/Data Bank/WI, `GenerationInput`, `OutputSettings`, `ReasoningSettings`, `extension_settings` y `presetForRegex`.
- `ChatModel+Memory.swift` y `ChatModel+Scripting.swift`: `buildVectorPrompts` (incluidas credenciales de embeddings y reglas de Data Bank/World Info/Persona), `maybeAutoSummarize`/`runSummarize`, `hasConfiguredQuickReplySets`, `runAutoQuickRepliesIfNeeded`, `executeScriptCore`, `handleScriptSend`, `/note-depth`/`/note-freq`, `/persona` en segundo plano, `/run`, `handleScriptGlobalVariables` y `substituteMacros` usan la instantánea efectiva del chat en lugar de leer el estado global mutado por otro chat.

**Verificado en dispositivo (#31, `8f2c61d1d`, 2026-11-14):** en iPhone con `Shikimori_test_v2` y «Rol Rápido Hy4», `Main Prompt` y `Post-History Instructions` conservan el preset antes del bloque de la tarjeta y la respuesta sale en 3 líneas cortas de chat. Quedan aún sin probar en el iPhone el sembrado ASCII (`047fdd7e7`), `BackgroundTime`, el aviso de grupos de inclusión, la conmutación entre chats durante una generación y los casos borde de #25.

## Contraste de barra y compositor sobre fondo en `ChatScreen` — #32 instalada (2026-11-14)

**Síntoma en #31 (`8f2c61d1d`).** Con el iPhone en modo claro (`colorScheme == .light`) y un fondo oscuro con velo negro (`ChatBackgroundLayer`), la lista de mensajes sí recibía `ReadingScheme` (`.dark`), pero:
- `ChatTitle` (`ToolbarItem(placement: .principal)`) pintaba el nombre en negro (`#000000`) sobre el velo negro y el menú de modelo en gris oscuro.
- Los botones `<` y `...` de la barra de navegación quedaban negros dentro de cápsulas Liquid Glass oscuras porque el `UINavigationBar` seguía en `.light`.
- `Composer` (`Mensaje`) y las barras flotantes en `.safeAreaInset(edge: .bottom)` quedaban en `.light` sobre vidrio oscuro.

**Causa raíz.** `ReadingScheme` solo envolvía el `ScrollViewReader` dentro de `ChatMessageList` (`STUI/Views/ChatScreen.swift`), sin cubrir `.safeAreaInset(edge: .bottom)` ni el contenido de `.toolbar`, y `ChatScreen` no ajustaba el `UIUserInterfaceStyle` de la barra de navegación anfitriona cuando hay imagen de fondo.

**Arreglo en `STUI/Views/ChatScreen.swift` (`1d08da46d`):**
- `ReadingScheme.override(for:)` y `ReadingScheme.prefersDarkScrim(for:)` centralizan el cálculo de contraste según `effectiveBackgroundURL` y `mainTextColor.relativeLuminance > 0.55`.
- `ReadingScheme` envuelve ahora `ChatMessageList(...).safeAreaInset(edge: .bottom)` (por encima de los `.sheet` y `.alert`, para que hojas y alertas conserven la apariencia del sistema), y también se aplica a `ChatTitle`, al botón de persona y al icono de `...`, añadiendo `.foregroundStyle(.primary)` explícito al título.
- `.toolbarColorScheme(readingScheme, for: .navigationBar)` y `NavigationBarStyleBridge` (`UIViewControllerRepresentable` sin tamaño que actualiza `navigationController?.navigationBar.overrideUserInterfaceStyle` mientras el chat está activo, con propiedad por barra en `NSMapTable` débil para no pisar otro chat ni dejar la biblioteca lateral tintada al volver, incluyendo cancelación de gesto interactivo).

**Resultado en iPhone.** El usuario instaló #32 y reportó «jala perfecto». El reporte cubre su uso de la IPA. Las combinaciones de tema y fondo, el gesto de regreso y las hojas quedan como casos sin resultado individual registrado.

## Siguiente paso

Compilar en Codemagic lo escrito después de #32: los presets rápidos nuevos y la reaplicación del preset activo al importar. Para probarlo en el iPhone, importar un ZIP que traiga una versión más nueva del preset activo y comprobar en el Inspector de prompt que el Main Prompt cambió sin volver a elegir el preset. Además, probar en iPhone el cambio de chat en mitad de respuesta o grupo (`A -> B` y `A -> B -> A`), `BackgroundTime` (`5aea88523`, desde #30), el aviso de grupos de inclusión y el sembrado limpio de presets ASCII (`047fdd7e7`). Para ampliar la cobertura visual de #32, comprobar título, modelo, botones y compositor con fondo oscuro en modo claro, con fondo claro en modo oscuro y sin fondo, además de hojas y gesto de regreso. Siguen pendientes los casos borde de #25 (comandos `/del` y `/cut` fuera de rango, borrado de grupo durante una respuesta, reversión ZIP/importación) y el `guard !Task.isCancelled` tras las Quick Replies de `userMessage` con adjuntos. Cuando haya un entorno Swift, ejecutar `STCoreTests` para validar las pruebas añadidas tras #15.

## Cómo verificar

- Builds a mano en Codemagic (`https://codemagic.io/app/6af28270ebc43fbcec66adc9/settings`, "Start new build", rama `ios-native`, workflow "iOS (IPA sin firmar)"). Si el panel del navegador está oculto y los clics no llegan, el diálogo responde a `click()` sobre el botón "Start new build" de dentro del diálogo, desde JavaScript.
- Consulta «Compilar el archivo sin firmar» y «Empaquetar la IPA» para ver el resultado en Codemagic. El paso focal de grupos de lorebook registra su resultado después de empaquetar. La suite completa se puede ejecutar en local con el entorno adecuado (ver `ios/README.md`).
- Los fixtures de `STCore/Tests/STCoreTests/Fixtures` se regeneran con los scripts de `ios/Tools/golden/` (ver `ios/README.md`).

## Desviaciones conocidas

- La última IPA probada en iPhone es `#32`. Queda probar `BackgroundTime` (`5aea88523`) en iPhone y ejecutar la suite completa de `STCoreTests` actual.
- Tokenizadores SentencePiece (Llama 2, Mistral, Gemma…) no se incluyen; esos modelos cuentan con Llama 3.
- `custom_url` con barra final se normaliza (ST la dejaría y pediría `//chat/completions`).
- Los comandos STscript de módulos fuera de alcance (TTS, generación de imágenes, expresiones, extensiones de terceros) se ignoran limpiamente sin error.
