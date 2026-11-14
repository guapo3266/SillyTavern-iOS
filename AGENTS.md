# Instrucciones para agentes

Esta rama (`ios-native`) es el port nativo de SillyTavern a iOS. Todo el trabajo nuevo vive en `ios/` y `codemagic.yaml`; el resto del repositorio es SillyTavern original y sirve de referencia.

## Estado actual

Actualiza estas líneas junto con `ios/HANDOFF.md` al terminar cada sesión.

- **F4–F8 compiladas y probadas en iPhone hasta #25.** El usuario confirmó haber instalado y probado todas las IPAs publicadas hasta el build #25 (`c36013f11`). Falta compilar, instalar y probar `5aea88523` (tiempo en segundo plano con `BackgroundTime`, ~30 s al salir de la app) y los presets de rol «Rol DeepSeek», «Rol MiMo», «Rol Rápido» y «Rol Rápido Hy4» (`ios/Tools/presets/`), escritos después. «Rol Rápido» (2026-11-14) da respuestas cortas de chat, y ahora el formato lo decide el preset y no la tarjeta. También está escrito, sin build, un aviso en World Info para los grupos de inclusión usados como categoría (`WorldInfoGroupCheck.swift`), con su test propio en Codemagic (única excepción a la regla de tests, ver «Compilar y verificar»). Después del #30 está escrito, sin build, que los archivos de `PortContent` tengan nombres ASCII con `target` en `index.json`, porque la IPA #30 no llegó a sembrar los presets con tilde. Los presets ya se probaron contra DeepSeek V4.1 Flash y MiMo V2.6 Flash vía OpenCode Go: «Rol DeepSeek» bajó a temperatura 1.0 porque con 1.3 el modelo devolvía texto basura (detalles en `ios/HANDOFF.md`). También está escrito, sin build, que con OpenCode Go el interruptor de razonamiento apagado envíe `thinking: disabled` (y `reasoning_effort: none` a MiMo).
- **El último build verificado es Codemagic #30** (2026-11-14): compiló `3fdd9cfb1`, publicó la IPA y pasó los 6 tests de `STCoreFocusedTests`. Falta instalarla y probarla en iPhone. El último build probado en dispositivo sigue siendo #25 (`c36013f11`). El último build con tests ejecutados fue #15 (`8725785ed`, 144 tests de `STCore` y 6 de interfaz): los 16 archivos de prueba añadidos a `STCoreTests` desde entonces (+3,665 líneas) no han compilado ni corrido todavía porque Codemagic solo archiva la app y no hay toolchain Swift en local ni GitHub Actions.
- **Al retomar**, lo primero es la investigación abierta de `ios/HANDOFF.md`. Con «Rol Rápido Hy4» elegido, Hy4 respondió en formato narrativo en el iPhone. La sospecha principal es un perfil de conexión vinculado que vuelve a cargar otro preset; falta el Inspector de prompt del usuario. Después: el `Task.isCancelled` ausente en la rama con adjuntos de `ChatModel+Actions.swift`, compilar `047fdd7e7` o posterior y verificar en iPhone el tiempo en segundo plano y los presets de rol (además de cualquier caso borde de #25 no cubierto en uso normal). Queda pendiente ejecutar `STCoreTests` cuando haya entorno Swift disponible.
- **Actualizado:** 2026-11-14.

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
- **Alcance.** Dentro: chat, personajes, personas, tags, fondos, temas, presets y Prompt Manager, World Info, macros, regex, grupos, imágenes en mensajes, Connection Manager, razonamiento, Quick Replies y STscript, vectores/Data Bank, Summarize. APIs: DeepSeek, OpenCode Go y OpenAI-compatible genérico. Fuera: Text Completion, Kobold, NovelAI, Horde, otras fuentes de Chat Completion, TTS, generación de imágenes, expresiones, traducción, tool calling, multiusuario.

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
