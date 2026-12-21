# Instrucciones para agentes

Esta rama (`ios-native`) es el port nativo de SillyTavern a iOS. Todo el trabajo nuevo vive en `ios/` y `codemagic.yaml`; el resto del repositorio es SillyTavern original y sirve de referencia.

## Estado actual

Actualiza estas líneas junto con `ios/HANDOFF.md` al terminar cada sesión.

- **F4–F8 compiladas hasta #36.** El usuario probó en iPhone las IPAs hasta #25 (`c36013f11`), hizo pruebas puntuales en #30 y #31, confirmó que #32 funciona correctamente tras el cambio de contraste (`1d08da46d`), confirmó instalado #33 (`553b54b74`, `SillyTavern-unsigned 33.ipa`), e instaló y probó #36 (`f2b660b87`, rediseño visual obsidiana + V9 + `hy4-flash-free`). En #36 el usuario reportó que en `hy4` (OpenCode Go) las respuestas no llegaban a mostrarse aunque aparecía el log en OpenCode y que los botones del pie no respondían. Después de #36 quedaron escritos, sin build en Codemagic ni `swift test`: (1) sacar `lastReplyFooter` (`< n/m >`, Regenerar, Continuar) fuera de `.contextMenu` y `.simultaneousGesture(DragGesture)`, volver a `.buttonStyle(.borderless)` y pasar `isGenerating` explícito a `MessageRow.==` (`ChatScreen.swift`), (2) aislar `RecentChatItem.build` dentro de `HomeFeedView`/`ChatsFeedView` para que `RootView.body` (`TabView`/`NavigationStack`) no se reconstruya al generar o guardar (`RootView.swift`), y (3) endurecer decodificación SSE/JSON (`ServerSentEventParser.finish()`, `OpenAIChatWire.decode`/`decodeCompletion`/`extractText` con partes de contenido y errores flexibles, respaldo `application/json` y JSON crudo en `ChatHTTPClient.stream`) más diagnóstico explícito en `ChatModel+Generation.swift` cuando una respuesta termina vacía o solo con razonamiento oculto (en lugar de restaurar en silencio).
- **El último build instalado es #36 (`f2b660b87`)**, probado en iPhone por el usuario. En #30 (`3fdd9cfb1`) se registraron 6 tests de `STCoreFocusedTests` aprobados. El último build con la suite completa fue #15 (`8725785ed`, 144 tests de `STCore` y 6 de interfaz). Desde #15 hay 14 archivos Swift nuevos y 6 modificados en `STCoreTests` (`DataStoreTests.swift`, `GenerationTests.swift`, `SillyTavernImportTests.swift`, `OpenAIChatWireTests.swift`, `ServerSentEventParserTests.swift`, etc.), pendientes de compilar y ejecutar en conjunto.
- **Al retomar**: compilar `#37` en Codemagic con los arreglos de botones del pie (`ChatScreen.swift`), aislamiento de `RootView.body`, decodificación SSE/JSON tolerante (`ServerSentEvents.swift`, `OpenAIChatWire.swift`, `ChatHTTPClient.swift`) y alerta diagnóstica ante respuestas vacías o de solo razonamiento oculto (`ChatModel+Generation.swift`), e instalar y probar en iPhone con `hy4` (si vuelve a llegar vacía, la alerta dirá exactamente si fue razonamiento oculto, `finish_reason` o `chunks: 0`). Siguen pendientes de probar en iPhone: cambio de chat durante generación y scripts, `BackgroundTime`, sembrado limpio de presets ASCII, aviso de grupos de inclusión y cancelación en la rama con adjuntos, además de ejecutar `STCoreTests` cuando haya entorno Swift disponible (`ZipBackupTests` tiene una expectativa de compresión que contradice el comportamiento de `ZipArchive` en Windows y Linux).
- **Tarjetas v8.1:** `C:\Users\guapo\Downloads\SillyTavern-personajes-v8.1.zip` trae las 11 tarjetas con diálogo más conversacional y sus 11 lorebooks. Se probó la versión entregada con 95 respuestas de Hy4. «Rol Rápido Hy4» conservaba el formato anterior de 50 a 80 palabras. El detalle está en `ios/HANDOFF.md`.
- **Shikimori v8.2:** `C:\Users\guapo\Downloads\SillyTavern-Shikimori-v8.2.zip` trae su tarjeta y su lorebook. La relación actual con Izumi se desarrolla en la partida. Shikimori aceptó la cita en 4/4 pruebas de cortejo con Hy4.
- **Paquete completo v8.2:** `C:\Users\guapo\Downloads\SillyTavern-personajes-v8.2.zip` reúne la tarjeta actualizada de Shikimori y la recuperación de dos entradas de Horikita. Se verificaron los 11 libros, con 150 entradas vinculadas y sus copias incrustadas sin grupos.
- **Paquete completo V9, limpieza de diminutivos y banco de pruebas:** tras detectar abuso de `-ita/-ito` (`cerquita: 24`, `poquito`, `quietita`) y docilidad excesiva en `hy4`, se reescribieron los presets (`VarA`, `VarB`, `VarC`), `banco_personajes.py` (columna diagnóstica `dim` sin prohibición en prompt, `(?<!más te )vale`, `reasoning_effort: none` para `hy4-flash-free`, `JUDGE_SYSTEM` calibrado), `guiones.json` (grupo `extra.dinamico` en las 11 tarjetas) y todas las tarjetas/mundos en `armar_v9_piloto.py` y `armar_v9.py` (sin semillas `-ita` ni reglas rígidas, pulido final en `Albedo` y `Jeanne_d_Arc_Alter`). En la comparativa A/B/C (`180` convs en `hy4` y `hy4-flash-free`) ganó `VarA` (`0.9 / 0.95 / freq 0.25 / pres 0.4`); también pasaron control en `deepseek-v4.1-flash` (`exp-v9-deepseek-ctrl`, `30` convs, `8.3%` prob, `0` `cerquita`) y sondeo frío en `hy4-flash-free` (`exp-v9-flash-cool` `0.8/0.88`, `dim: 0`, `cjk: 4`, `20.0%` prob; en adulto tiende a PG-13). Con el paquete sellado `C:\Users\guapo\Downloads\SillyTavern-personajes-v9.zip` (`26` entradas), `v9-final-hy4` (`31` convs / `252` turnos directos del ZIP en `hy4`) dio `0` rechazos/tokens en chino, `;=0`, `cerquita: 1`, `quietita/quietecita/ratito/pegadita: 0`, `dim: 16` (`15` diminutivos + `apetito`), `P 4.64 / C 4.95 / N 4.63`, `prob% 22.2%` (`Mai` `5.0/5.0/5.0` en los 4 grupos, `Jeanne` `0%` prob).
- **Paquete v10 MeroMero (2026-12-21):** `C:\Users\guapo\Downloads\SillyTavern-personajes-v10-meromero.zip` (`armar_v10_meromero.py`) adapta las 8 tarjetas adultas a `Gemma-4-31B-MeroMero-v2` en NanoGPT, con un bloque adulto explícito y voz más cálida, y añade el preset «Rol Rápido MeroMero» (0.9 / 0.95). Las 3 menores conservan su límite. Se probó con 16 conversaciones en NanoGPT. El preset va en el bundle desde `5bae60437`, que se compiló en verde en GitHub Actions (run `50744100641`). Su IPA es `C:\Users\guapo\Downloads\SillyTavern-unsigned-meromero.ipa`. Falta instalarla e importar el ZIP en iPhone.
- **Actualizado:** 2026-12-20. Añadido proveedor nativo **NanoGPT** (`https://api.nano-gpt.com/api/v1`, ranura de llavero `api_key_nanogpt`, selector de proveedor como menú y `ModelPickerSheet` con buscador para catálogos grandes), más workflow de GitHub Actions `.github/workflows/ios-ipa.yml` (`macos-26` / Xcode 26) sobre el repositorio público `guapo3266/SillyTavern-iOS`. Compilado en verde en GitHub Actions (`5e5cb11ab`, run `50738529923`, 4m25s) y descargado en `C:\Users\guapo\Downloads\SillyTavern-unsigned-nanogpt.ipa` (21 257 525 bytes, ZIP verificado). Los cambios locales previos del 14/12 quedaron respaldados en `git stash` (`wip-2026-12-14-before-nanogpt`). Pendiente instalar y probar en iPhone.

## Obligatorio en cada sesión

1. **Al empezar**, lee `ios/HANDOFF.md`. Dice en qué fase está el port, qué se verificó y qué toca después.
2. **Al terminar**, y antes del último commit, actualiza:
   - La sección "Estado actual" de este archivo: fase, último build verificado, lo pendiente y la fecha.
   - `ios/HANDOFF.md`: fase y paso actuales, último build verificado (commit y resultado), lo que dejas a medias y el siguiente paso concreto.
   - La tabla de fases de `ios/README.md`, si una fase cambió de estado.

   Un commit que toca `ios/` sin actualizar `ios/HANDOFF.md` está incompleto. Si la sesión se corta, el siguiente agente debe poder seguir solo con ese archivo.
3. Distingue lo escrito de lo verificado. Marca la compilación como verificada cuando pase en Codemagic y registra las pruebas según dónde se ejecutaron.

## Reglas del proyecto

- **Nativo real.** Swift y SwiftUI. Sin WebView, JavaScriptCore ni Node embebido. Las extensiones JS de terceros quedan fuera.
- **Fiel a SillyTavern en comportamiento y datos.** Mismo prompt, mismos formatos de archivo, mismas claves de ajustes. Se porta leyendo el código de ST, no de memoria. Cuando sea posible, el test compara con la salida del propio código de ST (`ios/Tools/golden/`).
- **La interfaz se adapta, no se copia.** Navegación y menús con patrones de iOS (NavigationStack/SplitView, hojas, menús contextuales, acciones de deslizar, toolbars).
- **Regla de oro de la interfaz:** nada de etiquetas ni descripciones innecesarias. Que el diseño explique. Sin pies de sección que repitan lo que hace un control, sin subtítulos explicativos; iconos, agrupación y controles estándar primero. Las explicaciones raras van detrás de un menú o ayuda, no en línea.
- **Rendimiento** es requisito, no pulido final.
- **`STCore` no importa frameworks de Apple** (solo Foundation), para poder compilarse y probarse fuera de un Mac. Red, llavero y UI van en `STPlatform` y `STUI`.
- **Alcance.** Dentro: chat, personajes, personas, tags, fondos, temas, presets y Prompt Manager, World Info, macros, regex, grupos, imágenes en mensajes, Connection Manager, razonamiento, Quick Replies y STscript, vectores/Data Bank, Summarize. APIs: DeepSeek, OpenCode Go, NanoGPT y OpenAI-compatible genérico. Fuera: Text Completion, Kobold, NovelAI, Horde, otras fuentes de Chat Completion, TTS, generación de imágenes, expresiones, traducción, tool calling, multiusuario.

## Compilar y verificar

- **Nunca ejecutes tests en Codemagic, ni siquiera como opción manual.** Reserva los minutos gratuitos para compilar, empaquetar y publicar la IPA. No añadas pasos ni opciones para `swift test`, `xcodebuild test` o pruebas en simulador.
  - **Única excepción, aprobada por el usuario el 2026-11-14:** el paso «Test de grupos de lorebook (log)». Corre `swift test` solo en `ios/Packages/STCoreFocusedTests`, después de empaquetar la IPA, sin poder hacer fallar el build, y guarda `build/group-check-tests.log` como artefacto. No agregues otros tests a ese paquete ni otros pasos de test sin que el usuario lo pida.
- No hay Mac ni toolchain de Swift local. Los builds se lanzan a mano en Codemagic con el workflow "iOS (IPA sin firmar)" de `ios-native`. Consulta los pasos «Compilar el archivo sin firmar» y «Empaquetar la IPA» para ver el resultado.
- GitHub Actions no funciona en esta cuenta; no lo uses para verificar.
- La IPA se instala con Sideloadly. Lo que no se haya probado en un dispositivo, dilo.

## Git

- Nunca hagas push a `origin` (SillyTavern upstream). El remoto del proyecto es `private` (`guapo3266/SillyTavern-iOS`), rama `ios-native`.
- Las claves de API solo se introducen en el dispositivo. No las pidas, no las escribas, no las subas.
- Mensajes de commit en inglés, en imperativo, explicando el porqué.

## Idioma

El usuario escribe en español; la documentación de `ios/` está en español.
