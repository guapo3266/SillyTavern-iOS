# Instrucciones para agentes

Esta rama (`ios-native`) es el port nativo de SillyTavern a iOS. Todo el trabajo nuevo vive en `ios/` y `codemagic.yaml`; el resto del repositorio es SillyTavern original y sirve de referencia.

## Estado actual

Actualiza estas líneas junto con `ios/HANDOFF.md` al terminar cada sesión.

- **F4–F8 compiladas hasta #30; probadas en iPhone hasta #25 y parcialmente en #30.** El usuario confirmó haber instalado y probado todas las IPAs publicadas hasta el build #25 (`c36013f11`), y también instaló la IPA #30 (`3fdd9cfb1`). Ese build ya incluía `BackgroundTime` (`5aea88523`), los presets de rol (`ios/Tools/presets/`), el aviso de grupos de inclusión (`WorldInfoGroupCheck.swift`, con su test propio en Codemagic como única excepción a la regla de tests) y `thinking: disabled` en OpenCode Go. Al probar #30 en iPhone detectó que los presets con tilde no se sembraron desde el bundle (corregido después en `047fdd7e7` con nombres ASCII y `target` en `index.json`, sin build) y que «Rol Rápido Hy4» respondía en formato narrativo: la causa era `MacroEnvironment.consumeOriginal()` (`STCore/Macros/MacroEngine.swift`), que devolvía `""` cuando `original == nil` y borraba `{{original}}` en `cardFields()` antes de `applyOverride`, descartando `main` y `jailbreak` del preset en tarjetas que usan `{{original}}`. Ese arreglo (junto con sus tests en `STCoreTests`) y el aislamiento completo de ajustes por chat en segundo plano en `STUI` (`AppModel`, `ChatModel`, `ChatModel+Generation`, `ChatModel+Memory`, `ChatModel+Scripting`) están escritos sin compilar todavía.
- **El último build verificado es Codemagic #30** (2026-11-14): compiló `3fdd9cfb1`, publicó la IPA y pasó los 6 tests de `STCoreFocusedTests`. El último build probado a fondo en dispositivo sigue siendo #25 (`c36013f11`), con #30 probado parcialmente para los presets de rol. El último build con tests completos ejecutados fue #15 (`8725785ed`, 144 tests de `STCore` y 6 de interfaz): los 16 archivos de prueba añadidos a `STCoreTests` desde entonces (incluidas las pruebas de `{{original}}`) no han compilado ni corrido todavía porque Codemagic solo archiva la app y no hay toolchain Swift en local ni GitHub Actions.
- **Al retomar**: compilar en Codemagic para verificar `STUI` y probar en iPhone el arreglo de `{{original}}` con «Rol Rápido Hy4», `047fdd7e7` (sembrado ASCII), la conmutación de chats con generación/scripts en segundo plano, `BackgroundTime` y cualquier caso borde de #25/#30 pendiente; en código queda abierto solo el hallazgo estático de `ChatModel+Actions.swift` (`guard !Task.isCancelled` ausente tras las Quick Replies de `.userMessage` en la rama con adjuntos). Queda pendiente ejecutar `STCoreTests` cuando haya entorno Swift disponible.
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
