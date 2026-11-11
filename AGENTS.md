# Instrucciones para agentes

Esta rama (`ios-native`) es el port nativo de SillyTavern a iOS. Todo el trabajo nuevo vive en `ios/` y `codemagic.yaml`; el resto del repositorio es SillyTavern original y sirve de referencia.

## Estado actual

Actualiza estas líneas junto con `ios/HANDOFF.md` al terminar cada sesión.

- **Fase:** F4–F8 escritos e integrados; ya compilan (Codemagic #18). Sin probar en dispositivo y sin tests ejecutados desde #15.
- **Último build verificado:** Codemagic #18 compiló y generó la IPA (18,88 MB) tras los arreglos de `f366e990b`…`99b7595f5`; confirmar en Codemagic qué commit exacto construyó. Último con tests: `8725785ed`, Codemagic #15 (`6af396f46f37641a001789fb`), con archive e IPA correctos (anterior a los cambios F4–F8). En ese build, antes de quitar los tests de Codemagic, pasaron 144 tests de STCore y seis de interfaz.
- **Pendiente al retomar:** build del glosario, las marcas «!», «Importar desde SillyTavern» y el pulido visual (icono y assets, acento rojo, biblioteca, chat con selector de modelo y barra en Liquid Glass, fondo con oscurecido, Ajustes) y la segunda revisión de rendimiento y fallos (conversiones a `Int`, apertura de chats, cachés, deslizadores) y la partición de `ChatModel`, `STScriptEngine` y `WorldInfoScreen` en archivos más pequeños, los editores de texto que vacíos parecían no cargar, los menús que no se podían usar mientras el personaje escribe, el botón para ir al último mensaje y los arreglos de las dos revisiones (claves por servidor, conexión por generación, restauración segura, cascadas de respuestas rápidas, «Regenerar», chats del mismo personaje, grupos, números importados, importación sin agotar la RAM, `/models`), todo escrito sin compilar (el usuario ya prueba en iPhone un build reciente, número sin confirmar); resultado de la prueba en iPhone de la IPA #18 (generación real y flujos F4–F8; si se cierra, pedir el `.ips`), ejecutar `swift test` donde haya toolchain Swift y revisar los avisos del log de #18 (`xcodebuild.log` en el zip de artefactos).
- **Actualizado:** 2026-11-10.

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
- No hay Mac ni toolchain de Swift local. Los builds se lanzan a mano en Codemagic con el workflow "iOS (IPA sin firmar)" de `ios-native`. Consulta los pasos «Compilar el archivo sin firmar» y «Empaquetar la IPA» para ver el resultado.
- GitHub Actions no funciona en esta cuenta; no lo uses para verificar.
- La IPA se instala con Sideloadly. Lo que no se haya probado en un dispositivo, dilo.

## Git

- Nunca hagas push a `origin` (SillyTavern upstream). El remoto del proyecto es `private` (`guapo3266/SillyTavern-iOS`), rama `ios-native`.
- Las claves de API solo se introducen en el dispositivo. No las pidas, no las escribas, no las subas.
- Mensajes de commit en inglés, en imperativo, explicando el porqué.

## Idioma

El usuario escribe en español; la documentación de `ios/` está en español.
