# Instrucciones para agentes

Esta rama (`ios-native`) es el port nativo de SillyTavern a iOS. Todo el trabajo nuevo vive en `ios/`, `codemagic.yaml` y los workflows `ios-*.yml` y `cover-model.yml`. El resto del repositorio es SillyTavern original y sirve de referencia.

## Obligatorio en cada sesión

1. **Al empezar**, lee `ios/HANDOFF.md`: en qué punto está el port, qué falta probar y las decisiones que no se ven en el código.
2. **Al terminar**, y antes del último commit, deja `ios/HANDOFF.md` al día. Un commit que toca `ios/` y cambia algo de lo que dice ese archivo está incompleto si no lo actualiza.
3. **Distingue lo escrito de lo verificado.** Di qué pasó en GitHub Actions y qué se probó en el iPhone. Lo que no se haya probado en un dispositivo, dilo.

## Cómo se escribe la documentación

- **El estado vive en un solo sitio:** `ios/HANDOFF.md`. No lo repitas aquí ni en `ios/README.md`.
- **HANDOFF describe el presente.** Corrige o borra lo que dejó de ser cierto en vez de añadir otra entrada con fecha. La historia está en Git. Si pasa de unas 200 líneas, recórtalo.
- **Sin números de ejecución ni tamaños de archivo.** Para eso están `gh run list` y `gh release list`.
- **El repositorio es público.** Nada de rutas de la PC, claves ni dónde están guardadas, ni detalles de las tarjetas, los chats o el equipo del usuario. Eso va en `ios/local/`, que Git ignora.

## Reglas del proyecto

- **Nativo real.** Swift y SwiftUI. Sin WebView, JavaScriptCore ni Node embebido. Las extensiones JS de terceros quedan fuera.
- **Fiel a SillyTavern en comportamiento y datos.** Mismo prompt, mismos formatos de archivo, mismas claves de ajustes. Se porta leyendo el código de ST, no de memoria. Cuando sea posible, el test compara con la salida del propio código de ST (`ios/Tools/golden/`).
- **La interfaz se adapta, no se copia.** Navegación y menús con patrones de iOS (NavigationStack, hojas, menús contextuales, acciones de deslizar, toolbars).
- **Regla de oro de la interfaz:** nada de etiquetas ni descripciones innecesarias. Que el diseño explique. Sin pies de sección que repitan lo que hace un control, sin subtítulos explicativos; iconos, agrupación y controles estándar primero. Las explicaciones raras van detrás de un menú o ayuda, no en línea.
- **Rendimiento** es requisito, no pulido final.
- **`STCore` no importa frameworks de Apple** (solo Foundation), para poder compilarse y probarse fuera de un Mac. Red, llavero y UI van en `STPlatform` y `STUI`.
- **Sin código por si acaso.** Lo que la app no usa se borra, aunque tenga tests. Si solo lo necesita un test, va con los tests.
- **Alcance.** Dentro: chat, personajes, personas, tags, fondos, temas, presets y Prompt Manager, World Info, macros, regex, grupos, imágenes en mensajes, Connection Manager, razonamiento, Quick Replies y STscript, vectores/Data Bank, Summarize. APIs: DeepSeek, OpenCode Go, NanoGPT y OpenAI-compatible genérico. Fuera: Text Completion, Kobold, NovelAI, Horde, otras fuentes de Chat Completion, TTS, generación de imágenes, expresiones, traducción, tool calling, multiusuario.

## Compilar y verificar

No hay Mac ni toolchain de Swift local. Todo se comprueba en GitHub Actions:

- **Tests:** `ios-core-tests.yml` corre la suite de `STCore` en cada push que la toca. Revisa su resultado antes de dar un commit por bueno.
- **IPA:** `gh workflow run ios-ipa.yml --ref ios-native -f novedades="…"` compila y publica la versión para SideStore. Las novedades las lee el usuario: en español y cortas.
- **Solo comprobar que compila:** añade `-f publicar=false`.
- **Si el trabajo se queda en cola** porque no hay Macs con Apple Silicon, añade `-f runner=macos-15-intel`.
- La IPA se instala desde SideStore, o con Sideloadly si falla.

**Codemagic** queda como respaldo para compilar la IPA («iOS (IPA sin firmar)»). **Nunca ejecutes tests ahí, ni siquiera como opción manual:** los minutos gratuitos son para compilar, empaquetar y publicar.

- **Única excepción, aprobada por el usuario el 2026-11-14:** el paso «Test de grupos de lorebook (log)». Corre `swift test` solo en `ios/Packages/STCoreFocusedTests`, después de empaquetar la IPA, sin poder hacer fallar el build. No agregues otros tests a ese paquete ni otros pasos de test sin que el usuario lo pida.

## Git

- Nunca hagas push a `origin` (SillyTavern upstream). El remoto del proyecto es `private` (`guapo3266/SillyTavern-iOS`), rama `ios-native`. A pesar de su nombre, es público.
- Las claves de API solo se introducen en el dispositivo. No las pidas, no las escribas, no las subas.
- Mensajes de commit en inglés, en imperativo, explicando el porqué.

## Idioma

El usuario escribe en español; la documentación de `ios/` está en español.
