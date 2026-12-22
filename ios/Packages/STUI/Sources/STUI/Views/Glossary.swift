import SwiftUI

// The glossary explains what each feature does. Following the interface's
// golden rule, nothing is explained inline: a small "!" sits next to controls
// whose meaning is not obvious, and the explanation appears only on tap. The
// full glossary, with search, opens from Settings and from the chat menu.
//
// In explanation texts, `[[symbol.name]]` is drawn as that SF Symbol, so a text
// can point at the same icon the screen shows.

/// A feature area, used to group the full glossary.
enum GlossaryTopic: String, CaseIterable, Identifiable, Sendable {
    case chat, authorsNote, characters, personas, connection, profiles, presets
    case worldInfo, regex, quickReplies, groups, summarize, dataBank, appearance
    case backup, inspector

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chat: "Chat"
        case .authorsNote: "Nota del autor"
        case .characters: "Personajes"
        case .personas: "Personas"
        case .connection: "Conexión"
        case .profiles: "Perfiles de conexión"
        case .presets: "Presets y prompts"
        case .worldInfo: "World Info"
        case .regex: "Regex"
        case .quickReplies: "Respuestas rápidas y STscript"
        case .groups: "Grupos"
        case .summarize: "Resumen"
        case .dataBank: "Data Bank y vectores"
        case .appearance: "Apariencia"
        case .backup: "Copias de seguridad"
        case .inspector: "Inspector de prompt"
        }
    }

    var symbol: String {
        switch self {
        case .chat: "bubble.left.and.bubble.right"
        case .authorsNote: "note.text"
        case .characters: "person.crop.rectangle"
        case .personas: "person.crop.circle"
        case .connection: "cpu"
        case .profiles: "point.3.connected.trianglepath.dotted"
        case .presets: "slider.horizontal.3"
        case .worldInfo: "book.closed"
        case .regex: "text.magnifyingglass"
        case .quickReplies: "bolt"
        case .groups: "person.3"
        case .summarize: "text.quote"
        case .dataBank: "books.vertical"
        case .appearance: "paintbrush"
        case .backup: "archivebox"
        case .inspector: "doc.text.magnifyingglass"
        }
    }

    var keys: [GlossaryKey] {
        GlossaryKey.allCases.filter { $0.entry.topic == self }
    }
}

/// One explanation: the term as the screen shows it, an optional icon, the text.
struct GlossaryEntry: Sendable {
    let topic: GlossaryTopic
    let symbol: String?
    let term: String
    let text: String

    init(_ topic: GlossaryTopic, _ symbol: String?, _ term: String, _ text: String) {
        self.topic = topic
        self.symbol = symbol
        self.term = term
        self.text = text
    }
}

/// Every explained feature. An enum, so a "!" can only point at a text that exists.
enum GlossaryKey: String, CaseIterable, Identifiable, Sendable {
    // Chat
    case regenerate, swipes, continueReply, impersonate, branch, reasoning, slashCommands
    case attachments, chatSearch, chatList, tokens, macros
    // Author's Note
    case authorsNote, noteContent, notePosition, noteDepth, noteRole, noteInterval
    // Characters
    case card, charDescription, charPersonality, charScenario, charFirstMessage, charExamples
    case charSystem, charPostHistory, charNote, charWorld, charCreatorNotes, charTags
    // Personas
    case persona, personaDefault, personaPinChat, personaAutoLock, personaMultiple
    case personaPosition, personaWorld
    // Connection
    case provider, customURL, apiKey, model, modelProvider, promptPostProcessing, examplesAsTurns, streaming, showThoughts, reasoningEffort
    case temperature, maxContext, maxTokens
    // Connection profiles
    case connectionProfile, profileCapture, profilePinChat
    // Presets
    case preset, promptList, promptPosition, promptDepth, forbidOverrides
    case topP, topK, minP, topA, repetitionPenalty, frequencyPenalty, presencePenalty
    case namesBehavior, wrapInQuotes, squashSystem, continuePrefill, continuePostfix, seed
    // World Info
    case lorebook, activeBooks, wiEntry, wiStatus, wiKeys, wiSelective, wiOrder, wiPosition
    case wiProbability, wiInclusionGroup, wiTimers, wiRecursion, wiOverrides, wiIgnoreBudget
    case wiFilters, wiSources, wiScanDepth, wiBudget, wiMinActivations, wiRecursionSteps
    case wiStrategy, wiIncludeNames, wiRecursiveScan, wiCaseSensitive, wiWholeWords, wiGroupScoring
    case wiCategoryGroups
    // Regex
    case regexScript, regexScopes, regexReplace, regexTrim, regexPlacement
    case regexDisplayOnly, regexPromptOnly, regexRunOnEdit, regexMacros, regexDepth, regexTest
    // Quick Replies and STscript
    case quickReply, quickReplySet, stscript, scriptVariables, qrAutoRun, qrCombineSets
    case qrPlaceBefore, qrInjectInput, qrFillOnly, qrPreventCascade, qrShowLabel, qrHidden
    // Groups
    case group, groupActivation, groupSelfResponses, groupGeneration, groupJoinAffixes
    case groupAutoDelay, groupMute
    // Summarize
    case summary, summaryFreeze, summaryInWorldInfo, summaryInjection, summaryAuto
    case summaryLimits, summaryTemplate, summaryPrompt
    // Data Bank and vectors
    case dataBank, vectors, vectorSource, rag, vectorChunk, vectorResults, vectorQuery
    case vectorInsertion, vectorChat, vectorMaintenance, vectorTest
    // Appearance
    case appColorScheme, fontFamily, chatDisplay, theme, themeColors, blur, fontSize, portraitMode, backgroundFit, backgroundPin, backgroundDim, tags
    // Backups
    case backupZip, backupRestoreMode, chatBackups, sideloadExpiry, sillyTavernImport
    // Prompt inspector
    case inspector, inspectorMetrics

    var id: String { rawValue }

    var entry: GlossaryEntry {
        switch self {
        // MARK: Chat
        case .regenerate:
            GlossaryEntry(.chat, "arrow.clockwise", "Regenerar",
                          "Borra la última respuesta y pide otra en su lugar.")
        case .swipes:
            GlossaryEntry(.chat, "chevron.right", "Swipes",
                          "Versiones alternativas de la última respuesta. [[chevron.left]] [[chevron.right]] cambian entre ellas; pasar de la última genera una nueva. En el primer mensaje son los saludos alternativos del personaje.")
        case .continueReply:
            GlossaryEntry(.chat, "text.append", "Continuar",
                          "Pide al modelo que siga escribiendo la última respuesta desde donde se quedó. Útil cuando se corta.")
        case .impersonate:
            GlossaryEntry(.chat, "person.wave.2", "Hablar por mí",
                          "El modelo escribe un mensaje como si fueras tú y lo deja en la caja de texto para que lo revises antes de enviarlo.")
        case .branch:
            GlossaryEntry(.chat, "arrow.triangle.branch", "Crear rama",
                          "Copia el chat hasta ese mensaje en un chat nuevo, para probar otro camino sin perder el original.")
        case .reasoning:
            GlossaryEntry(.chat, "brain", "Razonamiento",
                          "Lo que el modelo «piensa» antes de responder (DeepSeek, por ejemplo). Toca [[brain]] para verlo; los segundos son lo que tardó en pensar.")
        case .slashCommands:
            GlossaryEntry(.chat, "terminal", "Comandos /",
                          "Un mensaje que empieza por / se ejecuta como comando de STscript en lugar de enviarse.")
        case .attachments:
            GlossaryEntry(.chat, "paperclip", "Adjuntos",
                          "Imágenes o archivos que acompañan a tu mensaje. Las imágenes se envían al modelo si admite visión; el texto de los archivos se añade al mensaje.")
        case .chatSearch:
            GlossaryEntry(.chat, "magnifyingglass", "Buscar",
                          "Busca texto en los mensajes de este chat y salta al resultado.")
        case .chatList:
            GlossaryEntry(.chat, "bubble.left.and.bubble.right", "Chats",
                          "Las conversaciones guardadas con este personaje: abrir, renombrar, exportar o borrar. [[square.and.pencil]] empieza una nueva.")
        case .tokens:
            GlossaryEntry(.chat, "textformat.abc", "Token",
                          "La unidad con la que cuentan los modelos: un trozo de palabra, unos 3 o 4 caracteres de media. Los límites de contexto y de respuesta se miden en tokens.")
        case .macros:
            GlossaryEntry(.chat, "curlybraces", "Macros",
                          "Marcadores como {{char}}, {{user}} o {{time}} que se sustituyen por su valor al construir el prompt. Funcionan en tarjetas, World Info, presets y scripts.")

        // MARK: Author's Note
        case .authorsNote:
            GlossaryEntry(.authorsNote, "note.text", "Nota del autor",
                          "Texto que se añade al prompt de este chat para recordar algo al modelo: tono, situación, reglas.")
        case .noteContent:
            GlossaryEntry(.authorsNote, "text.alignleft", "Texto de la nota",
                          "Lo que se inserta. Admite macros como {{char}} o {{user}}.")
        case .notePosition:
            GlossaryEntry(.authorsNote, "arrow.up.to.line", "Posición",
                          "[[arrow.up.to.line]] antes del prompt principal, [[arrow.down.to.line]] después, o [[text.bubble]] dentro del chat a cierta profundidad (lo habitual).")
        case .noteDepth:
            GlossaryEntry(.authorsNote, "arrow.down.to.line.compact", "Profundidad",
                          "Con la nota dentro del chat, a cuántos mensajes del final se coloca. 0 = al final del todo; cuanto más cerca del final, más influye.")
        case .noteRole:
            GlossaryEntry(.authorsNote, "person", "Rol",
                          "Con qué rol se envía la nota dentro del chat: [[gearshape]] sistema, [[person]] usuario o [[sparkles]] asistente.")
        case .noteInterval:
            GlossaryEntry(.authorsNote, "repeat", "Frecuencia",
                          "Cada cuántos mensajes tuyos se inserta la nota. 1 = siempre; 0 = nunca.")

        // MARK: Characters
        case .card:
            GlossaryEntry(.characters, "person.crop.rectangle", "Tarjeta",
                          "El archivo del personaje: un PNG con los datos dentro, o un JSON. Compatible con SillyTavern y con Character Card V2 y V3.")
        case .charDescription:
            GlossaryEntry(.characters, nil, "Descripción",
                          "Quién es el personaje: aspecto, historia, forma de ser. Va siempre en el prompt.")
        case .charPersonality:
            GlossaryEntry(.characters, nil, "Personalidad",
                          "Resumen breve del carácter. Se añade al prompt junto a la descripción.")
        case .charScenario:
            GlossaryEntry(.characters, nil, "Escenario",
                          "La situación en la que empieza o transcurre el chat.")
        case .charFirstMessage:
            GlossaryEntry(.characters, nil, "Primer mensaje",
                          "Lo que dice el personaje al empezar un chat nuevo. Los saludos alternativos aparecen como swipes de ese mensaje.")
        case .charExamples:
            GlossaryEntry(.characters, nil, "Ejemplos de diálogo",
                          "Muestras de cómo habla el personaje; cada ejemplo empieza con <START>. Enseñan el estilo, pero no forman parte de la historia.")
        case .charSystem:
            GlossaryEntry(.characters, nil, "Sistema",
                          "Prompt de sistema propio del personaje. Sustituye al del preset salvo que el preset lo bloquee; {{original}} inserta el del preset.")
        case .charPostHistory:
            GlossaryEntry(.characters, nil, "Instrucciones finales",
                          "Texto que va después del historial, justo antes de la respuesta. Sustituye al del preset salvo que el preset lo bloquee; {{original}} inserta el del preset.")
        case .charNote:
            GlossaryEntry(.characters, nil, "Nota",
                          "Nota del personaje: se inserta dentro del chat a la profundidad y con el rol indicados, en todos sus chats.")
        case .charWorld:
            GlossaryEntry(.characters, "book.closed", "World Info del personaje",
                          "Libro de World Info vinculado a la tarjeta. Se activa en los chats con este personaje.")
        case .charCreatorNotes:
            GlossaryEntry(.characters, nil, "Notas del creador",
                          "Notas de quien hizo la tarjeta para quien la usa. No se envían al modelo.")
        case .charTags:
            GlossaryEntry(.characters, "tag", "Etiquetas",
                          "Sirven para agrupar personajes y filtrarlos en la biblioteca.")

        // MARK: Personas
        case .persona:
            GlossaryEntry(.personas, "person.crop.circle", "Persona",
                          "Quién eres tú en el chat: nombre ({{user}}), avatar y descripción ({{persona}}), que se envía al modelo.")
        case .personaDefault:
            GlossaryEntry(.personas, "star.fill", "Predeterminada",
                          "La persona que se usa en los chats que no tienen otra fijada o vinculada.")
        case .personaPinChat:
            GlossaryEntry(.personas, "pin.fill", "Fijar en este chat",
                          "Este chat usará siempre esta persona, aunque cambies la seleccionada en otros.")
        case .personaAutoLock:
            GlossaryEntry(.personas, "pin", "Fijar al elegir",
                          "Al elegir una persona dentro de un chat, queda fijada a ese chat automáticamente.")
        case .personaMultiple:
            GlossaryEntry(.personas, "person.2", "Varias personas por personaje",
                          "Permite vincular más de una persona al mismo personaje; al abrir su chat te pregunta cuál usar.")
        case .personaPosition:
            GlossaryEntry(.personas, nil, "Posición y rol",
                          "Dónde va la descripción de la persona: en el prompt junto al personaje, en la nota del autor (encima o debajo), dentro del chat a una profundidad y con un rol, o en ninguna parte.")
        case .personaWorld:
            GlossaryEntry(.personas, "book.closed", "World Info de la persona",
                          "Libro que se activa siempre que uses esta persona.")

        // MARK: Connection
        case .provider:
            GlossaryEntry(.connection, "network", "Proveedor",
                          "A qué servicio se envían los mensajes: DeepSeek, OpenCode Go, NanoGPT o cualquier API compatible con OpenAI.")
        case .customURL:
            GlossaryEntry(.connection, "link", "URL",
                          "Dirección de la API compatible con OpenAI, normalmente terminada en /v1.")
        case .apiKey:
            GlossaryEntry(.connection, "key", "Clave de API",
                          "Tu clave del proveedor. Se guarda en el llavero del iPhone, nunca en los archivos de datos ni en las copias.")
        case .model:
            GlossaryEntry(.connection, "cpu", "Modelo",
                          "El modelo que responde, el mismo en todos los chats. [[arrow.clockwise]] descarga la lista del proveedor. El punto sale verde si la conexión respondió y rojo si falló. También se cambia desde la cabecera del chat.")
        case .modelProvider:
            GlossaryEntry(.connection, "server.rack", "Proveedor del modelo",
                          "La empresa que ejecuta el modelo dentro de NanoGPT. En Automático la elige NanoGPT. Si la que elegiste está ocupada, NanoGPT pasa a otra. Desliza una fila para evitarla: no se usará nunca. [[timer]] es lo que tarda en empezar a responder, [[hare]] los tokens por segundo y [[checkmark.circle]] las peticiones que responde sin fallar: son promedios de NanoGPT. Se recuerda para cada modelo. Elegir una se paga con saldo, aunque tengas suscripción.")
        case .promptPostProcessing:
            GlossaryEntry(.connection, "arrow.triangle.merge", "Post-procesado",
                          "Rehace la lista de mensajes justo antes de enviarla, como el Prompt Post-Processing de SillyTavern. Unir roles junta los mensajes seguidos del mismo rol y escribe el nombre delante de cada ejemplo de diálogo. Sirve con modelos que ignoran el campo «name», como Gemma en NanoGPT. Semiestricto además convierte en mensajes tuyos los de sistema que no van al inicio. Estricto también hace que el chat empiece con un mensaje tuyo. Un solo mensaje lo envía todo junto como un mensaje tuyo. El JSON del inspector muestra el resultado.")
        case .examplesAsTurns:
            GlossaryEntry(.connection, "text.bubble", "Ejemplos como turnos",
                          "Envía los ejemplos de diálogo como mensajes tuyos y del personaje, en vez de mensajes de sistema con nombre. Así el modelo imita mejor su forma de hablar cuando el servidor ignora el campo «name», como Gemma en NanoGPT. SillyTavern no tiene esta opción.")
        case .streaming:
            GlossaryEntry(.connection, "dot.radiowaves.left.and.right", "Streaming",
                          "La respuesta aparece mientras se escribe, en vez de llegar entera al final.")
        case .showThoughts:
            GlossaryEntry(.connection, "brain", "Razonamiento",
                          "Pide y guarda el razonamiento del modelo cuando lo tiene. Aparece plegado encima de cada respuesta. Apagado, en NanoGPT y OpenCode Go el modelo tampoco piensa, salvo los que siempre lo hacen.")
        case .reasoningEffort:
            GlossaryEntry(.connection, "gauge.with.dots.needle.67percent", "Esfuerzo de razonamiento",
                          "Cuánto piensa el modelo antes de responder. Más esfuerzo suele dar mejores respuestas, pero tarda más y gasta más tokens.")
        case .temperature:
            GlossaryEntry(.connection, "thermometer.medium", "Temperatura",
                          "Cuánto se arriesga el modelo al elegir palabras. Alta (1 a 1,5): más variado y creativo. Baja (0,3 a 0,7): más predecible y coherente.")
        case .maxContext:
            GlossaryEntry(.connection, "text.word.spacing", "Contexto máximo",
                          "Cuántos tokens caben en el prompt: personaje, World Info, historial… Los mensajes más antiguos que no caben se quedan fuera. No debe superar el límite del modelo.")
        case .maxTokens:
            GlossaryEntry(.connection, "text.append", "Longitud de respuesta",
                          "Máximo de tokens que puede escribir el modelo en cada respuesta. Si se corta, usa Continuar.")

        // MARK: Connection profiles
        case .connectionProfile:
            GlossaryEntry(.profiles, "point.3.connected.trianglepath.dotted", "Perfil de conexión",
                          "Guarda juntos proveedor, URL, modelo, preset y razonamiento para cambiar de configuración con un toque.")
        case .profileCapture:
            GlossaryEntry(.profiles, "arrow.down.doc", "Capturar ajustes actuales",
                          "Rellena el perfil con la conexión que tienes puesta ahora. Las claves de API no se guardan en el perfil.")
        case .profilePinChat:
            GlossaryEntry(.profiles, "pin.fill", "Fijar en este chat",
                          "Este chat activa siempre ese perfil al abrirlo. [[person.crop.rectangle]] indica un perfil vinculado al personaje.")

        // MARK: Presets
        case .preset:
            GlossaryEntry(.presets, "slider.horizontal.3", "Preset",
                          "Configuración guardada: parámetros de muestreo, formato y la lista de prompts con su orden. Cambiar de preset cambia cómo se construye el prompt.")
        case .promptList:
            GlossaryEntry(.presets, "list.bullet", "Prompts",
                          "Las piezas que forman el prompt, de arriba abajo. Actívalas, desactívalas o arrástralas. Los marcadores (historial, descripción, World Info…) se rellenan solos.")
        case .promptPosition:
            GlossaryEntry(.presets, nil, "Posición",
                          "Relativa: en su lugar de la lista. En chat: dentro del historial, a la profundidad indicada.")
        case .promptDepth:
            GlossaryEntry(.presets, nil, "@ profundidad",
                          "Un prompt «en chat» va a ese número de mensajes del final. @0 = justo al final.")
        case .forbidOverrides:
            GlossaryEntry(.presets, "lock", "Bloquear sobrescrituras",
                          "Impide que la tarjeta del personaje sustituya este prompt con su propio sistema o sus instrucciones finales.")
        case .topP:
            GlossaryEntry(.presets, "chart.bar", "Top P",
                          "El modelo solo elige entre las palabras más probables que suman ese porcentaje. 1 = sin límite; valores bajos dan un texto más conservador.")
        case .topK:
            GlossaryEntry(.presets, "list.number", "Top K",
                          "El modelo solo elige entre las K palabras más probables. 0 = sin límite. Algunos proveedores responden con un error si no es 0.")
        case .minP:
            GlossaryEntry(.presets, "chart.bar.xaxis", "Min P",
                          "Descarta las palabras muy poco probables comparadas con la más probable. 0 = apagado. Algunos proveedores responden con un error si no es 0.")
        case .topA:
            GlossaryEntry(.presets, "chart.line.downtrend.xyaxis", "Top A",
                          "Como Min P, pero recorta más cuanto más seguro está el modelo de la siguiente palabra. 0 = apagado. Algunos proveedores responden con un error si no es 0.")
        case .repetitionPenalty:
            GlossaryEntry(.presets, "repeat", "Repetición",
                          "Castiga las palabras que ya aparecieron, también las del prompt. 1 = apagado. Algunos proveedores responden con un error si no es 1.")
        case .frequencyPenalty:
            GlossaryEntry(.presets, "waveform.path.ecg", "Frecuencia",
                          "Penalización de frecuencia: valores positivos castigan las palabras que ya se repitieron mucho, para evitar bucles; negativos fomentan la repetición.")
        case .presencePenalty:
            GlossaryEntry(.presets, "waveform.path", "Presencia",
                          "Penalización de presencia: valores positivos castigan cualquier palabra que ya apareció, empujando hacia temas nuevos.")
        case .namesBehavior:
            GlossaryEntry(.presets, "person.text.rectangle", "Nombres",
                          "Cómo se indica quién habla. Ninguno: no se indica. Predeterminado: solo en grupos y personas anteriores. Completado: en el campo «name» de cada mensaje. Contenido: «Nombre: texto» delante de cada mensaje.")
        case .wrapInQuotes:
            GlossaryEntry(.presets, "text.quote", "Comillas",
                          "Envuelve tu mensaje entre comillas antes de enviarlo.")
        case .squashSystem:
            GlossaryEntry(.presets, "rectangle.compress.vertical", "Combinar sistema",
                          "Junta en uno los mensajes de sistema seguidos antes de enviarlos. Algunos modelos lo agradecen.")
        case .continuePrefill:
            GlossaryEntry(.presets, "arrow.right.to.line", "Prefill al continuar",
                          "Al continuar, envía la respuesta a medias como inicio del mensaje del asistente, en vez de pedir que siga con una instrucción.")
        case .continuePostfix:
            GlossaryEntry(.presets, "text.append", "Sufijo al continuar",
                          "Qué se añade al final del texto antes de que el modelo siga: nada, un espacio, un salto de línea o dos.")
        case .seed:
            GlossaryEntry(.presets, "number", "Seed",
                          "Semilla aleatoria. Con el mismo valor y el mismo prompt, algunos modelos repiten la respuesta. -1 = aleatoria.")

        // MARK: World Info
        case .lorebook:
            GlossaryEntry(.worldInfo, "book.closed", "Libro",
                          "Una colección de entradas (lorebook) con datos del mundo: lugares, personajes, reglas. Solo se envía lo que hace falta en cada momento.")
        case .activeBooks:
            GlossaryEntry(.worldInfo, "books.vertical", "Libros activos",
                          "Global: en todos los chats. Chat: solo en este. Personaje: el libro de la tarjeta y los adicionales, en los chats de ese personaje.")
        case .wiEntry:
            GlossaryEntry(.worldInfo, "doc.text", "Entrada",
                          "Un texto que se añade al prompt solo cuando alguna de sus claves aparece en los mensajes recientes.")
        case .wiStatus:
            GlossaryEntry(.worldInfo, "circle", "Estado",
                          "[[circle]] Normal: se activa por sus claves. [[pin.fill]] Constante: está siempre en el prompt. [[link]] Vectorizada: se activa por parecido de significado (necesita vectores activos).")
        case .wiKeys:
            GlossaryEntry(.worldInfo, "key", "Claves",
                          "Palabras o frases que activan la entrada, separadas por comas. Admiten expresiones regulares como /drag(o|ón)/i.")
        case .wiSelective:
            GlossaryEntry(.worldInfo, nil, "Selectiva y lógica",
                          "Exige también las claves secundarias. AND ANY: alguna. AND ALL: todas. NOT ANY: ninguna. NOT ALL: no todas.")
        case .wiOrder:
            GlossaryEntry(.worldInfo, nil, "Orden",
                          "Entre entradas activas, las de orden más alto van más cerca del final del prompt (más influencia) y tienen preferencia si no caben todas.")
        case .wiPosition:
            GlossaryEntry(.worldInfo, nil, "Posición",
                          "Dónde se inserta: antes o después del personaje, antes o después de los ejemplos, junto a la nota del autor, dentro del chat a una profundidad, o en un outlet ({{outlet::nombre}}).")
        case .wiProbability:
            GlossaryEntry(.worldInfo, nil, "Probabilidad",
                          "Porcentaje de veces que la entrada se inserta cuando se activa. 100 = siempre.")
        case .wiInclusionGroup:
            GlossaryEntry(.worldInfo, nil, "Grupo de inclusión",
                          "Entre entradas activas del mismo grupo solo entra una: al azar según su peso, la de orden más alto si está en Priorizar, o la de más claves coincidentes con Puntuación de grupo.")
        case .wiTimers:
            GlossaryEntry(.worldInfo, "timer", "Temporizadores",
                          "Sticky: sigue activa ese número de mensajes tras activarse. Cooldown: después no puede volver a activarse durante ese número de mensajes. Delay: no se activa hasta que el chat tenga al menos ese número de mensajes.")
        case .wiRecursion:
            GlossaryEntry(.worldInfo, nil, "Recursión",
                          "Excluir de recursión: otras entradas no pueden activarla. Evitar recursión: su texto no activa otras. Retrasar hasta recursión: solo se activa en las pasadas recursivas.")
        case .wiOverrides:
            GlossaryEntry(.worldInfo, nil, "Anulaciones",
                          "Ajustes de escaneo propios de la entrada. En «Global» usan el ajuste general del libro.")
        case .wiIgnoreBudget:
            GlossaryEntry(.worldInfo, nil, "Ignorar presupuesto",
                          "La entrada se inserta aunque World Info ya haya llenado su presupuesto.")
        case .wiFilters:
            GlossaryEntry(.worldInfo, nil, "Filtros",
                          "Limitan la entrada a ciertos personajes o etiquetas (o los excluyen) y a ciertos tipos de generación: normal, continuar, swipe…")
        case .wiSources:
            GlossaryEntry(.worldInfo, nil, "Fuentes adicionales",
                          "Además de los mensajes, busca las claves en estos campos: descripción, personalidad o escenario del personaje, descripción de la persona, nota del personaje y notas del creador.")
        case .wiScanDepth:
            GlossaryEntry(.worldInfo, nil, "Profundidad de escaneo",
                          "Cuántos mensajes recientes se revisan buscando claves.")
        case .wiBudget:
            GlossaryEntry(.worldInfo, nil, "Presupuesto",
                          "Porcentaje del contexto máximo que puede ocupar World Info. El tope de tokens lo limita además a una cifra fija (0 = sin tope).")
        case .wiMinActivations:
            GlossaryEntry(.worldInfo, nil, "Activaciones mínimas",
                          "Si se activan menos entradas que este número, sigue buscando en mensajes más antiguos, hasta la profundidad máxima.")
        case .wiRecursionSteps:
            GlossaryEntry(.worldInfo, nil, "Pasos de recursión",
                          "Cuántas veces puede encadenarse la recursión. 0 = sin límite.")
        case .wiStrategy:
            GlossaryEntry(.worldInfo, nil, "Estrategia",
                          "Cómo se combinan los libros. Uniforme: todos juntos por orden. Personaje primero o Global primero: un grupo de libros entra antes que el otro.")
        case .wiIncludeNames:
            GlossaryEntry(.worldInfo, nil, "Incluir nombres",
                          "Al buscar claves, incluye el nombre de quien habla en cada mensaje.")
        case .wiRecursiveScan:
            GlossaryEntry(.worldInfo, nil, "Escaneo recursivo",
                          "El texto de las entradas activadas también puede activar otras entradas.")
        case .wiCaseSensitive:
            GlossaryEntry(.worldInfo, nil, "Sensible a mayúsculas",
                          "«Ana» no coincide con «ana».")
        case .wiWholeWords:
            GlossaryEntry(.worldInfo, nil, "Palabras completas",
                          "«gato» no coincide dentro de «gatos».")
        case .wiGroupScoring:
            GlossaryEntry(.worldInfo, nil, "Puntuación de grupo",
                          "En un grupo de inclusión gana la entrada con más claves coincidentes.")
        case .wiCategoryGroups:
            GlossaryEntry(.worldInfo, nil, "Grupo usado como categoría",
                          "[[exclamationmark.triangle.fill]] Varias entradas comparten un grupo de inclusión como si fuera una categoría (por ejemplo, «personajes»). Como de cada grupo entra solo una, el resto de ese lore no llega al modelo. Toca el triángulo del libro para sacarlas de esos grupos.")

        // MARK: Regex
        case .regexScript:
            GlossaryEntry(.regex, "text.magnifyingglass", "Script de regex",
                          "Busca un patrón (expresión regular de JavaScript, como /texto/gi) y lo sustituye por otro texto.")
        case .regexScopes:
            GlossaryEntry(.regex, nil, "Globales, de personaje y de preset",
                          "Los globales actúan siempre; los del personaje, solo en sus chats; los del preset, mientras ese preset esté activo.")
        case .regexReplace:
            GlossaryEntry(.regex, nil, "Reemplazar",
                          "El texto que sustituye a lo encontrado. {{match}} o $1, $2… insertan lo capturado.")
        case .regexTrim:
            GlossaryEntry(.regex, nil, "Recortar",
                          "Textos que se borran de lo encontrado antes de reemplazar, uno por línea.")
        case .regexPlacement:
            GlossaryEntry(.regex, nil, "Afecta a",
                          "En qué textos actúa: tus mensajes, las respuestas de la IA, los comandos /, World Info o el razonamiento.")
        case .regexDisplayOnly:
            GlossaryEntry(.regex, nil, "Solo visualización",
                          "Cambia solo cómo se ve el mensaje; lo guardado y lo que se envía no cambian.")
        case .regexPromptOnly:
            GlossaryEntry(.regex, nil, "Solo prompt",
                          "Cambia solo lo que se envía al modelo; el chat se ve y se guarda igual.")
        case .regexRunOnEdit:
            GlossaryEntry(.regex, nil, "Ejecutar al editar",
                          "También se aplica cuando editas un mensaje a mano.")
        case .regexMacros:
            GlossaryEntry(.regex, nil, "Macros",
                          "Si se sustituyen las macros {{…}} dentro del patrón: no, sí, o sí y escapadas para que cuenten como texto literal.")
        case .regexDepth:
            GlossaryEntry(.regex, nil, "Profundidad",
                          "Solo actúa en mensajes dentro de ese rango contando desde el final (0 = el último). Vacío o ∞ = sin límite.")
        case .regexTest:
            GlossaryEntry(.regex, nil, "Prueba",
                          "Escribe un texto y mira el resultado del script antes de guardarlo.")

        // MARK: Quick Replies and STscript
        case .quickReply:
            GlossaryEntry(.quickReplies, "bolt", "Respuesta rápida",
                          "Botón encima de la caja de texto que envía un texto o ejecuta un script.")
        case .quickReplySet:
            GlossaryEntry(.quickReplies, "square.stack", "Conjunto",
                          "Grupo de respuestas rápidas. Se activa para todos los chats, para un chat concreto o para un personaje.")
        case .stscript:
            GlossaryEntry(.quickReplies, "terminal", "STscript",
                          "El lenguaje de comandos de SillyTavern: /send, /gen, /setvar… El símbolo | pasa el resultado de un comando al siguiente.")
        case .scriptVariables:
            GlossaryEntry(.quickReplies, "x.squareroot", "Variables",
                          "Valores con nombre que guardan los scripts: locales (de este chat) o globales. Se leen con {{getvar::nombre}} y {{getglobalvar::nombre}}.")
        case .qrAutoRun:
            GlossaryEntry(.quickReplies, "bolt.badge.automatic", "Ejecución automática",
                          "La respuesta rápida se ejecuta sola al iniciar la app, al enviar un mensaje, al recibir respuesta, al cambiar de chat, al crear un chat o antes de generar.")
        case .qrCombineSets:
            GlossaryEntry(.quickReplies, "square.stack", "Combinar conjuntos",
                          "Muestra los botones de todos los conjuntos activos en una sola fila.")
        case .qrPlaceBefore:
            GlossaryEntry(.quickReplies, "arrow.left.to.line", "Colocar delante",
                          "Al enviar, el texto de la respuesta rápida va antes de lo que hayas escrito, no después.")
        case .qrInjectInput:
            GlossaryEntry(.quickReplies, "text.insert", "Combinar entrada",
                          "Añade lo que hayas escrito en la caja al texto de la respuesta rápida. Si está apagado, usa {{input}} para ponerlo donde quieras.")
        case .qrFillOnly:
            GlossaryEntry(.quickReplies, "square.and.pencil", "Solo rellenar",
                          "Pone el texto en la caja de entrada sin enviarlo.")
        case .qrPreventCascade:
            GlossaryEntry(.quickReplies, "hand.raised", "Evitar cascada",
                          "Lo que envía esta respuesta rápida no dispara la ejecución automática de otras.")
        case .qrShowLabel:
            GlossaryEntry(.quickReplies, "textformat", "Mostrar etiqueta",
                          "Con icono, muestra también el texto del botón.")
        case .qrHidden:
            GlossaryEntry(.quickReplies, "eye.slash", "Ocultar botón",
                          "No aparece en la barra, pero se puede ejecutar automáticamente o desde otros scripts.")

        // MARK: Groups
        case .group:
            GlossaryEntry(.groups, "person.3", "Grupo",
                          "Chat con varios personajes. Cada respuesta la da uno de ellos según la activación.")
        case .groupActivation:
            GlossaryEntry(.groups, nil, "Activación",
                          "Quién responde. Natural: los que mencionas o según la conversación. Lista: todos, por orden. Manual: solo quien eliges con [[bubble.left]]. Rotación: cada uno una vez antes de repetir.")
        case .groupSelfResponses:
            GlossaryEntry(.groups, nil, "Auto-respuestas",
                          "Permite que un personaje responda a su propio mensaje en el turno siguiente.")
        case .groupGeneration:
            GlossaryEntry(.groups, nil, "Generación",
                          "Intercambiar: solo se envía la tarjeta de quien habla. Unir: se envían las de todos los miembros activos, o también las de los silenciados.")
        case .groupJoinAffixes:
            GlossaryEntry(.groups, nil, "Prefijo y sufijo",
                          "Al unir tarjetas, texto que rodea a cada una. {{char}} es el nombre de ese miembro.")
        case .groupAutoDelay:
            GlossaryEntry(.groups, nil, "Retraso",
                          "En modo automático, segundos de espera entre un turno y el siguiente.")
        case .groupMute:
            GlossaryEntry(.groups, "speaker.slash.fill", "Silenciar",
                          "Un miembro silenciado no responde por su cuenta; puedes hacerle hablar a mano.")

        // MARK: Summarize
        case .summary:
            GlossaryEntry(.summarize, "text.quote", "Resumen",
                          "El modelo resume el chat y el resumen se añade al prompt, para que recuerde lo ocurrido aunque los mensajes antiguos ya no quepan.")
        case .summaryFreeze:
            GlossaryEntry(.summarize, nil, "Congelar resumen",
                          "El resumen deja de actualizarse solo; puedes editarlo a mano.")
        case .summaryInWorldInfo:
            GlossaryEntry(.summarize, nil, "Incluir en World Info",
                          "El resumen también se revisa al buscar claves de World Info.")
        case .summaryInjection:
            GlossaryEntry(.summarize, nil, "Inyección",
                          "Dónde se inserta el resumen: antes o después del prompt principal, o dentro del chat con una profundidad y un rol.")
        case .summaryAuto:
            GlossaryEntry(.summarize, nil, "Automático",
                          "El resumen se actualiza solo cada ese número de mensajes. 0 = nunca.")
        case .summaryLimits:
            GlossaryEntry(.summarize, nil, "Máx. mensajes y palabras",
                          "Cuántos mensajes recientes se resumen de una vez y qué longitud debe tener el resumen.")
        case .summaryTemplate:
            GlossaryEntry(.summarize, nil, "Plantilla",
                          "Cómo aparece el resumen en el prompt. {{summary}} es el texto del resumen.")
        case .summaryPrompt:
            GlossaryEntry(.summarize, nil, "Prompt de resumen",
                          "La instrucción que recibe el modelo para resumir. {{words}} es el máximo de palabras.")

        // MARK: Data Bank and vectors
        case .dataBank:
            GlossaryEntry(.dataBank, "books.vertical", "Data Bank",
                          "Documentos de texto que el modelo puede consultar: globales, del personaje o del chat actual. Se usan a través de los vectores.")
        case .vectors:
            GlossaryEntry(.dataBank, "point.3.filled.connected.trianglepath.dotted", "Vectores",
                          "Cada fragmento de texto se convierte en números que representan su significado, para encontrar los más parecidos a lo que se está hablando.")
        case .vectorSource:
            GlossaryEntry(.dataBank, nil, "Fuente",
                          "Quién calcula los vectores: el propio iPhone (gratis y sin conexión) o una API compatible con OpenAI, con su modelo y URL.")
        case .rag:
            GlossaryEntry(.dataBank, nil, "RAG",
                          "Antes de generar, se buscan los fragmentos más parecidos a la conversación y se añaden al prompt.")
        case .vectorChunk:
            GlossaryEntry(.dataBank, nil, "Tamaño",
                          "Longitud de cada fragmento en que se trocean los documentos y mensajes.")
        case .vectorResults:
            GlossaryEntry(.dataBank, nil, "Resultados",
                          "Cuántos fragmentos de los más parecidos se insertan.")
        case .vectorQuery:
            GlossaryEntry(.dataBank, nil, "Mensajes",
                          "Cuántos mensajes recientes se usan como consulta para buscar fragmentos.")
        case .vectorInsertion:
            GlossaryEntry(.dataBank, nil, "Posición, profundidad y rol",
                          "Dónde se insertan los fragmentos encontrados, como en la nota del autor. La plantilla los presenta en el prompt.")
        case .vectorChat:
            GlossaryEntry(.dataBank, nil, "Chat, Data Bank y World Info",
                          "Qué se vectoriza: los mensajes del chat (para recordar los antiguos), los documentos del Data Bank y las entradas de World Info vectorizadas.")
        case .vectorMaintenance:
            GlossaryEntry(.dataBank, nil, "Reindexar y purgar",
                          "Reindexar recalcula los vectores, por ejemplo tras cambiar de modelo. Purgar borra los vectores guardados.")
        case .vectorTest:
            GlossaryEntry(.dataBank, nil, "Prueba",
                          "Escribe una consulta para ver qué fragmentos se encontrarían.")

        // MARK: Appearance
        case .appColorScheme:
            GlossaryEntry(.appearance, "moon.stars", "Aspecto",
                          "Oscuro (obsidiana por defecto), Claro o seguir el modo del sistema. Solo lo usa esta app.")
        case .fontFamily:
            GlossaryEntry(.appearance, "textformat.alt", "Fuente",
                          "Familia tipográfica para leer los mensajes del chat: Sans, Serif editorial o Redondeada. Solo lo usa esta app.")
        case .chatDisplay:
            GlossaryEntry(.appearance, "bubble.left.and.bubble.right", "Mensajes",
                          "Presentación de los turnos en el chat: Burbujas, Con foto (con la cara de quien habla) o Documento (texto a todo lo ancho).")
        case .theme:
            GlossaryEntry(.appearance, "paintpalette", "Tema",
                          "Colores del texto, desenfoque y tamaño. Compatible con los temas .json de SillyTavern.")
        case .themeColors:
            GlossaryEntry(.appearance, "textformat", "Colores",
                          "[[textformat]] texto principal, [[italic]] narración (el texto en *cursiva*) y [[text.quote]] diálogo (el texto entre comillas).")
        case .blur:
            GlossaryEntry(.appearance, "aqi.medium", "Desenfoque",
                          "Cuánto se difumina el fondo detrás del chat.")
        case .fontSize:
            GlossaryEntry(.appearance, "textformat.size", "Tamaño",
                          "Escala del texto de los mensajes.")
        case .portraitMode:
            GlossaryEntry(.appearance, "person.crop.rectangle", "Modo retrato",
                          "Usa el retrato del personaje como fondo difuminado y oscurecido del chat cuando no hay un fondo manual. Se sincroniza con el modo waifu de SillyTavern.")
        case .backgroundFit:
            GlossaryEntry(.appearance, "rectangle.arrowtriangle.2.outward", "Ajuste",
                          "Cómo se adapta la imagen de fondo a la pantalla.")
        case .backgroundPin:
            GlossaryEntry(.appearance, "pin", "Fijar al chat",
                          "Este chat usa ese fondo en lugar del global. [[globe]] vuelve al global.")
        case .backgroundDim:
            GlossaryEntry(.appearance, "circle.lefthalf.filled", "Oscurecer",
                          "Un degradado sobre el fondo para que el texto se lea bien: oscuro si el texto del tema es claro, claro si es oscuro. Solo lo usa esta app.")
        case .tags:
            GlossaryEntry(.appearance, "tag", "Etiquetas",
                          "Agrupan personajes para filtrarlos. Sincronizar tarjetas crea etiquetas a partir de las que traen las tarjetas; Limpiar sin usar borra las que no tiene nadie.")

        // MARK: Backups
        case .backupZip:
            GlossaryEntry(.backup, "archivebox", "Copia completa",
                          "Exporta toda la carpeta de datos (personajes, chats, ajustes, mundos, fondos…) en un .zip compatible con SillyTavern. Restaurar la vuelve a cargar. Las claves de API no se incluyen.")
        case .backupRestoreMode:
            GlossaryEntry(.backup, nil, "Combinar o reemplazar",
                          "Combinar añade lo de la copia sin borrar lo que ya tienes. Reemplazar todo deja los datos exactamente como en la copia.")
        case .chatBackups:
            GlossaryEntry(.backup, "clock.arrow.circlepath", "Copias del chat",
                          "Copias automáticas que la app guarda mientras chateas. Restaurar en nuevo chat crea un chat a partir de una de ellas, sin tocar el actual.")
        case .sideloadExpiry:
            GlossaryEntry(.backup, "calendar", "Caducidad de la app",
                          "Instalada con un Apple ID gratuito, la app caduca a los 7 días. Reinstalarla conserva los datos, pero conviene exportar una copia de vez en cuando.")
        case .sillyTavernImport:
            GlossaryEntry(.backup, "square.and.arrow.down.on.square", "Importar desde SillyTavern",
                          "Elige un .zip con tu carpeta data/default-user de SillyTavern, entera o solo una parte (por ejemplo, personajes y lorebooks). Los .zip que copies a la carpeta de la app aparecen arriba. Encuentra los datos aunque el zip tenga carpetas de más; deja fuera las claves de API, las copias automáticas, las miniaturas y los .bak. Si un archivo ya existe, se queda el más reciente. Los ajustes conservan tu conexión actual, el orden de la biblioteca y el oscurecido del fondo, y los lorebooks incrustados en las tarjetas se importan y se vinculan.")

        // MARK: Prompt inspector
        case .inspector:
            GlossaryEntry(.inspector, "doc.text.magnifyingglass", "Inspector de prompt",
                          "Construye el prompt como si fueras a enviar, sin enviarlo: cada mensaje con sus tokens, la World Info activada y el JSON exacto de la petición.")
        case .inspectorMetrics:
            GlossaryEntry(.inspector, "gauge.with.dots.needle.33percent", "Tokens",
                          "Tokens del prompt y tokens de contexto que tiene disponibles. Al contexto ya se le restó lo reservado para la respuesta.")
        }
    }
}

// MARK: - Rendering

enum GlossaryText {
    /// Text with `[[symbol.name]]` drawn as inline SF Symbols.
    static func render(_ string: String) -> Text {
        var result = Text(verbatim: "")
        var rest = Substring(string)
        while let open = rest.range(of: "[["),
              let close = rest.range(of: "]]", range: open.upperBound..<rest.endIndex) {
            let before = Text(verbatim: String(rest[..<open.lowerBound]))
            let symbol = Text(Image(systemName: String(rest[open.upperBound..<close.lowerBound])))
            result = Text("\(result)\(before)\(symbol)")
            rest = rest[close.upperBound...]
        }
        let tail = Text(verbatim: String(rest))
        return Text("\(result)\(tail)")
    }
}

/// The explanation of one feature: icon, term and text.
struct GlossaryCard: View {
    let entry: GlossaryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let symbol = entry.symbol {
                    Image(systemName: symbol)
                        .foregroundStyle(.tint)
                }
                Text(entry.term)
                    .font(.headline)
            }
            GlossaryText.render(entry.text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The "!" next to a feature. Tapping it shows the explanation in a popover.
struct HelpMark: View {
    let key: GlossaryKey
    @State private var isPresented = false

    init(_ key: GlossaryKey) {
        self.key = key
    }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(verbatim: key.entry.term))
        .accessibilityHint(Text("Muestra la explicación"))
        .popover(isPresented: $isPresented) {
            GlossaryCard(entry: key.entry)
                .padding()
                .frame(minWidth: 240, idealWidth: 300, maxWidth: 320)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// Holding a label shows what it means; nothing on screen has to say so.
private struct Explained: ViewModifier {
    let key: GlossaryKey
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.35) { isPresented = true }
            .sensoryFeedback(.impact(weight: .light), trigger: isPresented) { _, shown in shown }
            .accessibilityAction(named: Text("Explicación")) { isPresented = true }
            .popover(isPresented: $isPresented) {
                GlossaryCard(entry: key.entry)
                    .padding()
                    .frame(minWidth: 240, idealWidth: 300, maxWidth: 320)
                    .presentationCompactAdaptation(.popover)
            }
    }
}

extension View {
    func explains(_ key: GlossaryKey) -> some View { modifier(Explained(key: key)) }
}

/// A row title (and optional icon); hold it for the explanation.
struct HelpLabel: View {
    let title: String
    let systemImage: String?
    let key: GlossaryKey

    init(_ title: String, systemImage: String? = nil, help key: GlossaryKey) {
        self.title = title
        self.systemImage = systemImage
        self.key = key
    }

    var body: some View {
        Group {
            if let systemImage {
                Label(title, systemImage: systemImage)
            } else {
                Text(verbatim: title)
            }
        }
        .explains(key)
    }
}

/// An icon-only row label; hold it for the explanation.
struct HelpIcon: View {
    let systemImage: String
    let key: GlossaryKey

    init(_ systemImage: String, help key: GlossaryKey) {
        self.systemImage = systemImage
        self.key = key
    }

    var body: some View {
        Image(systemName: systemImage)
            .accessibilityLabel(Text(verbatim: key.entry.term))
            .explains(key)
    }
}

// MARK: - Full glossary

/// Every explanation, grouped by feature, with search. Pushed from Settings.
struct GlossaryList: View {
    /// The topic shown first, when the glossary opens from a specific place.
    var focus: GlossaryTopic? = nil
    @State private var search = ""

    private var orderedTopics: [GlossaryTopic] {
        guard let focus else { return GlossaryTopic.allCases }
        return [focus] + GlossaryTopic.allCases.filter { $0 != focus }
    }

    private func keys(in topic: GlossaryTopic) -> [GlossaryKey] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !topic.title.localizedStandardContains(query) else { return topic.keys }
        return topic.keys.filter {
            $0.entry.term.localizedStandardContains(query) || $0.entry.text.localizedStandardContains(query)
        }
    }

    var body: some View {
        List {
            ForEach(orderedTopics) { topic in
                let topicKeys = keys(in: topic)
                if !topicKeys.isEmpty {
                    Section {
                        ForEach(topicKeys) { key in
                            GlossaryCard(entry: key.entry)
                                .padding(.vertical, 2)
                        }
                    } header: {
                        Label(topic.title, systemImage: topic.symbol)
                    }
                }
            }
        }
        .obsidianFormStyle()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic))
        .navigationTitle("Glosario")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The full glossary as a sheet with its own navigation (opened from the chat menu).
struct GlossarySheet: View {
    var focus: GlossaryTopic? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GlossaryList(focus: focus)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { dismiss() } label: { Image(systemName: "checkmark") }
                            .accessibilityLabel(Text("Cerrar"))
                    }
                }
        }
    }
}
