# Instrucciones para agentes

Esta rama (`ios-native`) es el port nativo de SillyTavern a iOS. Todo el trabajo nuevo vive en `ios/` y `codemagic.yaml`; el resto del repositorio es SillyTavern original y sirve de referencia.

## Estado actual

Actualiza estas líneas junto con `ios/HANDOFF.md` al terminar cada sesión.

- **F4–F8 compiladas hasta #32.** El usuario probó en iPhone las IPAs hasta #25 (`c36013f11`), hizo pruebas puntuales en #30 y #31, y confirmó que #32 funciona correctamente en su iPhone tras el cambio de contraste del chat (`1d08da46d` en la rama). La prueba de #31 (`8f2c61d1d`) confirmó que `{{original}}` combina el preset con los bloques de la tarjeta en «Rol Rápido Hy4». El detalle y los casos pendientes están en `ios/HANDOFF.md`. Después de #32 quedó escrito, sin build, el nuevo formato de «Rol Rápido» y «Rol Rápido Hy4»: un párrafo de unas 50 a 80 palabras con tono de mensaje, el diálogo entre comillas y una o dos acciones breves en primera persona, como la referencia del usuario. Las tarjetas versión 7 están fuera del repo, en Descargas. También quedó escrito, sin build, que al importar un ZIP que reemplace el archivo del preset activo la app lo vuelva a aplicar (`SillyTavernImportSummary.presetToReapply`).
- **El último build instalado es #32**, según confirmó el usuario. En #30 (`3fdd9cfb1`) se registraron 6 tests de `STCoreFocusedTests` aprobados. El último build con la suite completa fue #15 (`8725785ed`, 144 tests de `STCore` y 6 de interfaz). Desde #15 hay 14 archivos Swift nuevos y 4 modificados en `STCoreTests`, con 3 868 líneas añadidas, pendientes de compilar y ejecutar en conjunto.
- **Al retomar**: comprobar en iPhone el cambio de chat durante generación y scripts, `BackgroundTime`, el sembrado limpio de presets ASCII y el aviso de grupos de inclusión. Queda pendiente comprobar la cancelación en la rama con adjuntos de `ChatModel+Actions.swift` y ejecutar `STCoreTests` cuando haya entorno Swift disponible. `ZipBackupTests` tiene una expectativa de compresión que contradice el comportamiento de `ZipArchive` en Windows y Linux.
- **Actualizado:** 2026-11-14. Confirmación del usuario en iPhone con #32.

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
