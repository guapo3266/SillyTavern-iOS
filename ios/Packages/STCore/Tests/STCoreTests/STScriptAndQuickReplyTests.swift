import Foundation
import Testing
@testable import STCore

private actor ScriptActionRecorder {
    var sends: [(text: String, name: String?, at: Int?, compact: Bool)] = []
    var sendAsCalls: [(text: String, name: String, avatar: String?)] = []
    var sysCalls: [(text: String, name: String?)] = []
    var echos: [(text: String, severity: String)] = []
    var triggers: [(member: String?, awaitCompletion: Bool)] = []
    var continues: [(prompt: String?, awaitCompletion: Bool)] = []
    var swipes: [(direction: String, awaitCompletion: Bool)] = []
    var regenerates = 0
    var impersonates: [String?] = []
    var cuts: [String] = []
    var deletes: [Int?] = []
    var edits: [(index: Int?, text: String)] = []
    var personaSelections: [(name: String, mode: String)] = []
    var charSelections: [String] = []
    var qrRuns: [(set: String?, target: String)] = []
    var qrToggles: [(name: String, scope: STScriptQRScope, visible: Bool?, enable: Bool?)] = []
    var summaries: [(text: String?, quiet: Bool)] = []

    func recordSend(text: String, name: String?, at: Int?, compact: Bool) -> String {
        sends.append((text, name, at, compact))
        return text
    }

    func recordSendAs(text: String, name: String, avatar: String?, at: Int?, compact: Bool) -> String {
        sendAsCalls.append((text, name, avatar))
        return text
    }

    func recordSys(text: String, name: String?, at: Int?, compact: Bool) -> String {
        sysCalls.append((text, name))
        return text
    }

    func recordEcho(text: String, severity: String) {
        echos.append((text, severity))
    }

    func recordTrigger(member: String?, awaitCompletion: Bool) {
        triggers.append((member, awaitCompletion))
    }

    func recordContinue(prompt: String?, awaitCompletion: Bool) {
        continues.append((prompt, awaitCompletion))
    }

    func recordSwipe(direction: String, awaitCompletion: Bool) {
        swipes.append((direction, awaitCompletion))
    }

    func recordRegenerate() {
        regenerates += 1
    }

    func recordImpersonate(prompt: String?) {
        impersonates.append(prompt)
    }

    func recordCut(_ range: String) -> String {
        cuts.append(range)
        return "cut:\(range)"
    }

    func recordDelete(_ count: Int?) -> String {
        deletes.append(count)
        return "deleted:\(count ?? 0)"
    }

    func recordEdit(index: Int?, text: String) -> String {
        edits.append((index, text))
        return text
    }

    func recordPersona(name: String, mode: String) -> String {
        personaSelections.append((name, mode))
        return name
    }

    func recordChar(_ target: String) -> String {
        charSelections.append(target)
        return target
    }

    func recordQRRun(set: String?, target: String) -> String {
        qrRuns.append((set, target))
        return "qr:\(target)"
    }

    func recordQRToggle(name: String, scope: STScriptQRScope, visible: Bool?, enable: Bool?) {
        qrToggles.append((name, scope, visible, enable))
    }

    func recordSummarize(text: String?, quiet: Bool) -> String {
        summaries.append((text, quiet))
        return "resumen"
    }
}

@Suite("STscript engine and Quick Replies")
struct STScriptAndQuickReplyTests {
    @Test("Pipes, double pipes, comments, and macro substitutions")
    func pipesAndComments() async throws {
        var context = STScriptContext(userName: "Guapo", characterName: "Seraphina")
        let result = try await STScriptEngine.execute(
            """
            // initial setup |
            /* ignore block *|
            /pass Hola {{user}} | /echo severity=success | /pass {{pipe}}! || /echo
            """,
            context: &context
        )
        #expect(result.echoMessages.count == 1)
        #expect(result.echoMessages[0].text == "Hola Guapo")
        #expect(result.echoMessages[0].severity == "success")
        // Double pipe `||` suppresses pipe injection into trailing `/echo`, whose result is empty.
        #expect(result.pipe == "")
    }

    @Test("Local, global, and scoped variables round-trip cleanly")
    func variableCommandsAndPersistence() async throws {
        var settings = JSONObject()
        var metadata = JSONObject()
        var context = STScriptContext(settings: settings, chatMetadata: metadata, userName: "Ana", characterName: "Bot")

        let script = """
        /setvar key=hp 10 |
        /addvar key=hp 5 |
        /incvar hp |
        /decvar hp |
        /setglobalvar key=gold 100 |
        /addglobalvar key=gold -25 |
        /incglobalvar gold |
        /setvar key=bag {} |
        /setvar key=bag index=coins as=number 42 |
        /let temp alpha |
        /var temp beta |
        /pass {{getvar::hp}}-{{getglobalvar::gold}}-{{getvarkey::bag::coins}}-{{var::temp}}
        """

        let result = try await STScriptEngine.execute(script, context: &context)
        #expect(result.pipe == "15-76-42-beta")

        STScriptEngine.setLocalVariables(context.localVariables, in: &metadata)
        STScriptEngine.setGlobalVariables(context.globalVariables, in: &settings)
        #expect(STScriptEngine.localVariables(in: metadata)["hp"] != nil)
        #expect(STScriptEngine.globalVariables(in: settings)["gold"] != nil)

        var flushContext = STScriptContext(settings: settings, chatMetadata: metadata)
        let afterFlush = try await STScriptEngine.execute(
            "/flushvar hp | /flushglobalvar gold | /pass {{getvar::hp}}\\|{{getglobalvar::gold}}",
            context: &flushContext
        )
        #expect(afterFlush.pipe == "|")
    }

    @Test("Control flow: /if rules, /while, /times, /break, /abort, and closures")
    func controlFlow() async throws {
        var context = STScriptContext()
        let script = """
        /setvar key=score 0 |
        /while left=score right=10 rule=lt {:
            /incvar score |
            /if left=score right=4 rule=eq {: /break {{getvar::score}} :}
        :} |
        /setvar key=stoppedAt {{pipe}} |
        /times 5 {: /setvar key=lastIdx {{timesIndex}} :} |
        /if left=stoppedAt right=4 rule=eq else="/pass fail" { /pass ok:{{getvar::lastIdx}} }
        """
        let result = try await STScriptEngine.execute(script, context: &context)
        #expect(result.pipe == "ok:4")

        var ifContext = STScriptContext()
        let ifCases = try await STScriptEngine.execute(
            """
            /let word "SillyTavern" |
            /if left=word rule=in right="tavern" {: /pass matched :} else={: /pass missed :} |
            /let branch {{pipe}} |
            /if left="" rule=not {: /echo empty-ok :} |
            /pass {{var::branch}}:{{pipe}}
            """,
            context: &ifContext
        )
        #expect(ifCases.pipe == "matched:empty-ok")

        var abortContext = STScriptContext()
        let aborted = try await STScriptEngine.execute(
            "/pass kept | /abort reason-here | /echo should-not-run",
            context: &abortContext
        )
        #expect(aborted.isAborted == true)
        #expect(aborted.pipe == "")
        #expect(aborted.echoMessages.isEmpty)
    }

    @Test("Scoped app commands and clean no-ops for out-of-scope commands")
    func appCommandsAndNoOps() async throws {
        let recorder = ScriptActionRecorder()
        let actions = STScriptActions(
            send: { text, name, at, compact in await recorder.recordSend(text: text, name: name, at: at, compact: compact) },
            sendAs: { text, name, avatar, at, compact in await recorder.recordSendAs(text: text, name: name, avatar: avatar, at: at, compact: compact) },
            sendSystem: { text, name, at, compact in await recorder.recordSys(text: text, name: name, at: at, compact: compact) },
            echo: { text, severity, _ in await recorder.recordEcho(text: text, severity: severity) },
            input: { prompt, fallback in prompt.isEmpty ? fallback : "respuesta" },
            trigger: { member, wait in await recorder.recordTrigger(member: member, awaitCompletion: wait) },
            continueGeneration: { prompt, wait in await recorder.recordContinue(prompt: prompt, awaitCompletion: wait) },
            swipe: { dir, wait in await recorder.recordSwipe(direction: dir, awaitCompletion: wait) },
            regenerate: { _ in await recorder.recordRegenerate() },
            impersonate: { prompt, _ in await recorder.recordImpersonate(prompt: prompt) },
            cutMessages: { range in await recorder.recordCut(range) },
            deleteMessages: { count in await recorder.recordDelete(count) },
            editMessage: { index, text in await recorder.recordEdit(index: index, text: text) },
            selectPersona: { name, mode in await recorder.recordPersona(name: name, mode: mode) },
            selectCharacter: { target in await recorder.recordChar(target) },
            runQuickReply: { set, target, _ in await recorder.recordQRRun(set: set, target: target) },
            toggleQuickReplySet: { name, scope, visible, enable in await recorder.recordQRToggle(name: name, scope: scope, visible: visible, enable: enable) },
            summarize: { text, quiet, _, _ in await recorder.recordSummarize(text: text, quiet: quiet) }
        )

        var context = STScriptContext(characterName: "Seraphina")
        let result = try await STScriptEngine.execute(
            """
            /send Hola mundo |
            /sendas name="Alice" avatar="alice.png" Encantada |
            /sys El viento sopla |
            /input default="def" Pregunta |
            /edit at=-1 Editado |
            /cut 0-1 |
            /del 2 |
            /trigger await=true Seraphina |
            /continue Sigue |
            /swipe direction=left |
            /regenerate |
            /impersonate Pensamiento |
            /note Recuerda el mapa |
            /depth 3 |
            /role assistant |
            /freq 2 |
            /persona Alice |
            /char Seraphina |
            /qr 0 |
            /qr-set-on visible=true Combate |
            /qr-set Combate |
            /qr-set-off Combate |
            /summarize quiet=true |
            /speak Esto es TTS fuera de alcance |
            /imagine retrato |
            /return {{pipe}}
            """,
            context: &context,
            actions: actions
        )

        // Out-of-scope `/speak` and `/imagine` return empty string cleanly without throwing,
        // while `/note`, `/depth`, `/role`, `/freq` fall back cleanly to chatMetadata.
        #expect(result.pipe == "")
        #expect(context.chatMetadata[AuthorsNote.Key.prompt] == .string("Recuerda el mapa"))
        #expect(context.chatMetadata[AuthorsNote.Key.depth] == .number(3))
        #expect(context.chatMetadata[AuthorsNote.Key.role] == .number(2))
        #expect(context.chatMetadata[AuthorsNote.Key.interval] == .number(2))

        #expect(await recorder.sends.count == 1)
        #expect(await recorder.sendAsCalls.first?.name == "Alice")
        #expect(await recorder.sysCalls.first?.text == "El viento sopla")
        #expect(await recorder.edits.first?.index == -1)
        #expect(await recorder.cuts == ["0-1"])
        #expect(await recorder.deletes == [2])
        #expect(await recorder.triggers.first?.member == "Seraphina")
        #expect(await recorder.swipes.first?.direction == "left")
        #expect(await recorder.regenerates == 1)
        #expect(await recorder.qrToggles.count == 3)
        #expect(await recorder.summaries.first?.quiet == true)
    }

    @Test("QuickReplySet CRUD, ordering, storage round-trip, and active scope resolution")
    func quickReplyLibraryRoundTrip() throws {
        let root = try TestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DataStore(root: root)

        var set = QuickReplySet(
            name: "Acciones",
            disableSend: false,
            placeBeforeInput: true,
            injectInput: true,
            qrList: [
                QuickReplyItem(id: 1, label: "Atacar", message: "/send *ataca*", isHidden: false, executeOnUser: true),
                QuickReplyItem(id: 2, label: "Oculto", message: "/echo secret", isHidden: true, executeOnAi: true),
            ]
        )
        let added = set.addItem(QuickReplyItem(id: 0, label: "Mirar", icon: "eye", message: "/echo {{user}} observa"))
        #expect(added.id == 3)

        set.moveItems(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(set.qrList.map(\.label) == ["Mirar", "Atacar", "Oculto"])

        try QuickReplyLibrary.saveSet(set, to: store)
        let reloaded = try QuickReplyLibrary.loadSet(named: "Acciones", from: store)
        #expect(reloaded == set)

        var library = QuickReplyLibrary(settings: JSONObject())
        library.isEnabled = true
        library.applyGlobalSet("Acciones", visible: true, enable: true)

        var metadata = JSONObject()
        var chatSet = QuickReplySet(
            name: "Escena",
            disableSend: true,
            qrList: [QuickReplyItem(id: 1, label: "Nota", message: "Texto plano")]
        )
        try QuickReplyLibrary.saveSet(chatSet, to: store)
        QuickReplyLibrary.applyChatSet("Escena", visible: true, enable: true, in: &metadata)

        let setsByName = QuickReplyLibrary.loadSetsDictionary(from: store)
        let visible = library.visibleButtons(setsByName: setsByName, chatMetadata: metadata)
        #expect(visible.map(\.item.label) == ["Mirar", "Atacar", "Nota"])

        let onAi = library.autoExecuteItems(for: .aiMessage, setsByName: setsByName, chatMetadata: metadata)
        #expect(onAi.map(\.item.label) == ["Oculto"])

        let injectAction = QuickReplyLibrary.resolveAction(
            for: set.qrList[1],
            in: set,
            currentDraft: "con la espada"
        )
        #expect(injectAction == .executeScript("/send *ataca* con la espada"))

        let draftAction = QuickReplyLibrary.resolveAction(
            for: chatSet.qrList[0],
            in: chatSet,
            currentDraft: ""
        )
        #expect(draftAction == .fillDraft("Texto plano", shouldSend: false))

        let exported = QuickReplyLibrary.exportSetData(set)
        let imported = try QuickReplyLibrary.importSet(from: exported, fallbackName: "Backup")
        #expect(imported.name == set.name)
        #expect(imported.qrList.count == 3)
        chatSet.removeItem(id: 1)
        #expect(chatSet.qrList.isEmpty)
    }
}
