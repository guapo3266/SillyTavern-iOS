# Handoff

Estado del port para quien siga. Describe el presente: corrige lo que cambie en vez de añadir entradas (ver [`AGENTS.md`](../AGENTS.md)).

## Dónde estamos

**Actualizado: 2026-12-24.**

- Todas las fases del port están escritas y en uso en el iPhone. Lo que queda es probar y corregir.
- **Versión instalada: 0.2.22.** Fue la primera actualización desde SideStore; el usuario confirmó que se la ofreció y que funciona.
- La suite de `STCore` corre en cada push en GitHub Actions. La interfaz no tiene tests en CI: hay 6 en `App/UITests`, que necesitan un Mac y no corren desde noviembre.
- **La 0.2.22** quita el código sin uso y une las hojas que repetían su botón de cerrar (`ClosableSheet`). No debería cambiar nada a la vista.
- **La 0.2.22 se cierra al exportar la copia completa en ZIP.** La versión siguiente trae el arreglo, sin probar todavía en el iPhone: `fileExporter(item:)` necesita que el `FileRepresentation` lleve `suggestedFileName`.

## Siguiente paso

Actualizar desde SideStore y probar en el iPhone la lista de abajo, empezando por la copia de seguridad, y corregir lo que falle. De SideStore solo falta ver si renueva la firma sola, en segundo plano.

## Pendiente de probar en iPhone

**Copia de seguridad**
- «Exportar (.zip)» abre la ventana de guardar en vez de cerrar la app.
- El archivo se guarda con su nombre (`SillyTavern_<fecha>.zip`).
- Ese ZIP se puede restaurar.

**Portadas**
- Inicio en frío: primero la imagen entera con el nombre y después el recorte. El carrusel no mezcla nombres y los filtros no chocan con los botones.
- Perfil → «Probar portada»: comparar el recorte con el original y ver cuánto tarda.
- Cambiar el tipo de burbuja no parpadea, y el texto sin burbuja se lee sobre ropa clara.

**NanoGPT**
- La fila «Proveedor» en Perfil y en el menú del modelo: elegir uno, evitar otro deslizando, cambiar de modelo y volver.
- El inspector muestra el campo `provider`.
- Top K, Min P, Top A y Repetición solo se ven con NanoGPT.

**Envío**
- «Post-procesado» y «Ejemplos como turnos» en la conexión y en los perfiles, con el JSON del inspector.
- El aviso «Cortada» (Respuesta en 16 lo provoca).
- Un grupo con un modelo Gemma: dos personajes seguidos.
- Los botones del pie de la última respuesta y el gesto de swipe.
- Respuestas de Hy4 en OpenCode Go. Si llega vacía, la alerta dice por qué.

**Segundo plano y casos borde**
- Salir de la app durante una respuesta larga y volver a los 20 segundos y después de un minuto (`BackgroundTime`).
- Cambiar de chat en mitad de una respuesta o de un grupo: A → B y A → B → A.
- Cancelar un envío con adjuntos después de las respuestas rápidas.
- `/del` y `/cut` fuera de rango, borrar un grupo mientras responde y revertir una importación fallida.
- El aviso de grupos de inclusión en World Info.
- La instalación limpia: los presets con tilde tienen que aparecer.

**Por decidir:** el `git stash` `wip-2026-12-14-before-nanogpt` guarda un refactor de 37 archivos, anterior a NanoGPT y a las portadas. Recuperarlo o borrarlo.

## Mapa del código

| Dónde | Qué hay |
|---|---|
| `STCore/Generation` | `GenerationPlanner` (la parte de Chat Completion de `Generate`), `MacroContext`, `ReplySession` |
| `STCore/Prompt` | Ensamblado del prompt, presets, Prompt Manager, `PromptConverters` (post-procesado), inspector |
| `STCore/Backends` | Cuerpo de cada petición, proveedores (`OpenCodeGo`, `NanoGPT`), perfiles de conexión |
| `STCore/Storage` | `DataStore`, ZIP, importación desde SillyTavern |
| `STCore/WorldInfo`, `Regex`, `Macros`, `Scripting`, `Vectors`, `Memory`, `Personas`, `Themes` | Una carpeta por función de ST |
| `STCore/Covers` | Color, letra y confianza del recorte de las portadas; aspecto del chat (`ChatLook`) |
| `STPlatform` | Red, llavero, tokenizadores, recorte de personajes (`CharacterCutout`), datos iniciales |
| `STUI/Model` | `AppModel` (ajustes, biblioteca, conexión) y `ChatModel` con sus extensiones `+Actions`, `+Generation`, `+Scripting` y `+Memory` |
| `STUI/Views` | Pantallas. `RootView` tiene las pestañas; `ChatScreen`, el chat |

## Decisiones que no se ven en el código

### Conexión y privacidad

- **Cada clave pertenece a un servidor** (`AppModel.keySlot`). Al apuntar a otro servidor no hay clave y hay que escribirla. No se migran claves antiguas.
- **`custom_include_headers` también queda ligada a su servidor** (`custom_include_headers_server`, clave propia que ST ignora), porque puede llevar credenciales.
- **Cada generación conserva la conexión con la que empezó**, aunque el usuario cambie de perfil o de chat. Un chat que pasa a segundo plano guarda sus ajustes (`backgroundSettings`, `connectionEpoch`), así que lo que envía después va a su servidor y no al del chat abierto.
- **Los vectores remotos** solo usan la clave del servidor al que van.

### Proveedores

- **OpenCode Go, razonamiento apagado:** `thinking: {type: disabled}` para todos. MiMo y `hy4-flash-free` lo ignoran y necesitan además `reasoning_effort: "none"`. No se envía a todos porque MiniMax muestra entonces su `<think>`.
- **NanoGPT, razonamiento apagado:** `reasoning: {effort: none}`. Los modelos que siempre piensan responden HTTP 400, y la petición se repite sin ese campo (`fallbackBody`).
- **NanoGPT, proveedor:** se guarda por modelo en `nanogpt_providers` y se envía como preferencia (`provider.order`), porque el más rápido cambia con la hora. Los evitados van en `ignore`. Con todos evitados la API da HTTP 400, así que la lista no deja evitar al último.
- **NanoGPT descarta el campo `name`.** Los ejemplos de diálogo llegan sin decir quién habla. Para eso está «Ejemplos como turnos», que con Gemma dio mejor resultado que «Unir roles».
- **Algunos proveedores de NanoGPT rechazan las penalizaciones, `seed`, `top_k` y `min_p`** con HTTP 400. Un preset con penalizaciones puede fallar con un proveedor y funcionar con otro.
- **Gemma no abre turno nuevo** cuando un `assistant` sigue a otro. `joiningAssistantRuns` los une después del post-procesado; en un grupo, sin esto, el segundo personaje quedaba fuera de turno.
- La app espera hasta 600 segundos una respuesta, sin avisar.

### Presets de rol

- Se editan en `Tools/presets/make_roleplay_presets.py`, no en los JSON de `App/Resources/PortContent/presets/openai/`.
- **Los archivos del bundle llevan nombres ASCII** y `index.json` da el nombre real en `target`. Con tildes en el nombre, no se encontraban en el iPhone.
- **Los presets no llevan conexión** (fuente, modelo ni URL), así que elegir uno no cambia de API.
- **Elegir un preset lo copia a `oai_settings`**, como en ST. Si una importación reemplaza el archivo del preset activo, la app lo vuelve a aplicar (`presetToReapply`); ST no lo hace.
- **`{{original}}` queda intacto mientras no haya un original**, como en ST. Borrarlo antes de tiempo eliminaba el prompt del preset cuando la tarjeta traía el suyo.
- `deepseek-v4.1-flash` sin razonar se rompe con temperatura 1.3. Los presets usan 1.0 o menos.

### Datos e importación

- **`Int(_:)` cierra la app con NaN o con números enormes**, y los datos importados pueden traerlos. Usa `clampedInt` o `boundedInt`.
- `Dictionary(uniqueKeysWithValues:)` también la cierra si hay claves repetidas.
- **Importar o restaurar prepara y valida todo aparte** antes de intercambiar, y revierte si falla.
- **Un chat abierto antes de una recarga ya no guarda** (`openedAtReload`), para no pisar el chat importado.
- **`staysInsideRoot` resuelve enlaces solo en la parte de la ruta que existe.** En iOS `/var` enlaza a `/private/var`, y comprobarlo de otra forma rechazaba todo archivo nuevo.
- Los guardados pasan por actores que ordenan por revisión (`SettingsWriter`, `ChatWriter`, `GroupWriter`), para que uno atrasado no restaure datos viejos.
- Cambiar el nombre visible de un personaje no mueve su archivo ni sus chats.

### Rendimiento y SwiftUI

- **El streaming reescribe los mensajes unas 30 veces por segundo.** `ChatScreen.body` no los lee: van en `ChatMessageList`, y las hojas leen `chatMetadata`. Leerlos desde el cuerpo reconstruía los menús abiertos.
- `MessageRow` es `Equatable`. Si le añades una propiedad que cambia lo que se ve, inclúyela en `==`.
- `RootView.body` está partido porque el compilador agotaba el tiempo. Lo que cambia durante una respuesta se calcula dentro de cada pestaña.
- `DeferredSlider` guarda al soltar; escribir en los ajustes a cada paso redibujaba toda la app.
- Se conservan los 4 chats más recientes en memoria. Nunca se suelta uno visible, trabajando o con un borrador.
- Los botones del pie de la respuesta van fuera del menú contextual y del gesto de swipe, que se quedaban con los toques.

### Interfaz

- **Portadas:** cada personaje es una portada con el nombre en letra condensada, un color sacado del dibujo y la figura recortada con `anime-seg` en Core ML. `CoverTrust` decide según los píxeles dudosos: hasta 25 % va el color liso; hasta 60 %, el fondo del propio dibujo; más, la imagen entera con el nombre en una banda.
- Si el dibujo corta la cabeza, el nombre va abajo: detrás no queda sitio.
- El modelo se convierte con `cover-model.yml` y vive en `App/Resources/AnimeCutout.mlpackage`.
- **Las claves propias empiezan por `ios_`** y van en `power_user`, donde ST las conserva sin leerlas. Añádelas a `SillyTavernImport.appPreferenceKeys` para que importar no las pierda.
- **`ReadingScheme` decide claro u oscuro según el fondo del chat**, no según el sistema. `NavigationBarStyleBridge` lo lleva a la barra de navegación.
- **Una función nueva que no se explica sola** lleva su caso en `GlossaryKey` y `HelpLabel`, `HelpMark` o `explains` junto al control.

### Grupos de inclusión en World Info

Como en ST, `group` deja entrar una sola entrada por grupo. Es fácil usarlo como etiqueta de categoría y perder entradas sin saberlo, así que la app lo avisa con un triángulo y ofrece quitarlas de esos grupos (`WorldInfoGroupCheck`).

## Desviaciones de SillyTavern

- «Ejemplos como turnos» (`examples_as_turns`) no existe en ST. Está apagado por defecto.
- Con modelos Gemma se unen los mensajes `assistant` seguidos.
- El proveedor de NanoGPT se elige por modelo y como preferencia. ST guarda uno solo y lo fija con `X-Provider`.
- Con «Razonamiento» apagado, la app lo apaga de verdad en NanoGPT y OpenCode Go. ST solo manda el esfuerzo elegido.
- El preset activo se vuelve a aplicar si una importación lo reemplaza.
- `custom_url` con barra final se normaliza.
- En modo de prueba, el JSON del inspector refleja «Combinar sistema».
- Los tokenizadores SentencePiece (Llama 2, Mistral, Gemma…) no se incluyen; esos modelos cuentan con Llama 3.
- Los comandos STscript de módulos fuera de alcance se ignoran sin error.

## Publicar para SideStore

- `ios-ipa.yml` crea la versión `ios-v0.2.<número de ejecución>` con la IPA y `apps.json`, la lista que lee SideStore. La escribe `Tools/sidestore/make_source.py` a partir de la propia IPA, porque SideStore rechaza la descarga si algo no coincide.
- SideStore solo ofrece una actualización si sube la versión, por eso sale del número de ejecución. `project.yml` conserva 0.1.0 para Codemagic.
- El límite de 3 apps es por iPhone. Actualizar una que ya está no gasta otro lugar.
