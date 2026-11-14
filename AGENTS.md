# Instrucciones para agentes

Esta rama (`ios-native`) es el port nativo de SillyTavern a iOS. Todo el trabajo nuevo vive en `ios/` y `codemagic.yaml`; el resto del repositorio es SillyTavern original y sirve de referencia.

## Estado actual

Actualiza estas líneas junto con `ios/HANDOFF.md` al terminar cada sesión.

- **F4–F8 compiladas hasta #31; probadas en iPhone hasta #25 a fondo, parcialmente en #30 y verificación de `{{original}}` en #31.** El usuario confirmó haber instalado y probado todas las IPAs publicadas hasta el build #25 (`c36013f11`), la #30 (`3fdd9cfb1`), y la #31 (`8f2c61d1d`). Con #31 probada en iPhone en `Shikimori_test_v2` con «Rol Rápido Hy4», confirmó que el arreglo de `{{original}}` en `MacroEngine.consumeOriginal()` funciona: `Main Prompt` y `Post-History Instructions` combinan el preset con los bloques de la tarjeta y el personaje responde en formato de chat corto. Sin embargo, la captura de #31 mostró un fallo de contraste cuando el iPhone está en modo claro con fondo oscuro de chat: `ReadingScheme` solo cubría `ChatMessageList`, dejando `ChatTitle` (negro sobre fondo oscuro), los botones `<` y `...` de la barra y el compositor (`Composer`) en apariencia clara. Queda escrito en `STUI/Views/ChatScreen.swift` (sin compilar todavía) extender `ReadingScheme` al `safeAreaInset` inferior y a los ítems de barra, junto con `.toolbarColorScheme` y `NavigationBarStyleBridge` (`UINavigationBar.overrideUserInterfaceStyle` acotado por propietario) para adaptar `<`, título y `...` sin tapar el fondo ni afectar hojas ni barra lateral.
- **El último build con resultados de Codemagic registrados en el repo es #30** (`3fdd9cfb1`, 2026-11-14: compiló, publicó IPA y pasó los 6 tests de `STCoreFocusedTests`); después se compiló #31 desde `8f2c61d1d` y el usuario lo probó en iPhone para validar `{{original}}` y «Rol Rápido Hy4». El último build con tests completos ejecutados fue #15 (`8725785ed`, 144 tests de `STCore` y 6 de interfaz): los 16 archivos de prueba añadidos a `STCoreTests` desde entonces (incluidas las pruebas de `{{original}}`) no han compilado ni corrido todavía porque Codemagic solo archiva la app y no hay toolchain Swift en local ni GitHub Actions.
- **Al retomar**: compilar en Codemagic para verificar `ChatScreen.swift` y probar en iPhone #32 (título, modelo, botones `<` y `...`, y compositor con fondo oscuro en modo claro, fondo claro en modo oscuro y sin fondo; además de `047fdd7e7` sembrado ASCII, conmutación de chats con generación/scripts en segundo plano, `BackgroundTime`, grupos de inclusión y casos borde de #25/#30 pendientes); en código queda abierto solo el hallazgo estático de `ChatModel+Actions.swift` (`guard !Task.isCancelled` ausente tras las Quick Replies de `.userMessage` en la rama con adjuntos). Queda pendiente ejecutar `STCoreTests` cuando haya entorno Swift disponible.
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
