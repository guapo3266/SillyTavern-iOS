// Runs SillyTavern's own Chat Completion prompt assembly on fixed scenarios.
//
//   node ios/Tools/golden/prompt-assembly.mjs
//
// openai.js and PromptManager.js are browser modules tied to the whole app, so
// they cannot be imported in Node. Instead, the functions and classes that
// assemble the prompt are cut out of the source files verbatim and evaluated
// together with small stand-ins for the globals they read (settings, macro
// substitution, token counting). Token counting and macros use deliberately
// simple rules that the Swift test reproduces exactly; everything else is
// SillyTavern's code.
//
// Writes ios/Packages/STCore/Tests/STCoreTests/Fixtures/prompt-assembly.json.
// Prompt post-processing cases (src/prompt-converters.js, a plain Node module)
// go to prompt-converters.json in the same folder.

import fs from 'node:fs';

const fixtureDir = 'ios/Packages/STCore/Tests/STCoreTests/Fixtures';
const openai = fs.readFileSync('public/scripts/openai.js', 'utf8');
const promptManagerSource = fs.readFileSync('public/scripts/PromptManager.js', 'utf8');
const scriptSource = fs.readFileSync('public/script.js', 'utf8');
const utilsSource = fs.readFileSync('public/scripts/utils.js', 'utf8');

// --- Source extraction --------------------------------------------------------

/** Index just past the bracket that closes the one at `start`. */
function matchBracket(source, start) {
    const open = source[start];
    const close = { '{': '}', '(': ')', '[': ']' }[open];
    let depth = 0;
    for (let i = start; i < source.length; i++) {
        const ch = source[i];
        if (ch === '"' || ch === '\'') {
            i++;
            while (source[i] !== ch) { if (source[i] === '\\') i++; i++; }
            continue;
        }
        if (ch === '`') {
            i++;
            while (source[i] !== '`') {
                if (source[i] === '\\') { i += 2; continue; }
                if (source[i] === '$' && source[i + 1] === '{') { i = matchBracket(source, i + 1); continue; }
                i++;
            }
            continue;
        }
        if (ch === '/' && source[i + 1] === '/') { while (source[i] !== '\n') i++; continue; }
        if (ch === '/' && source[i + 1] === '*') { i = source.indexOf('*/', i) + 1; continue; }
        if (ch === open) depth++;
        if (ch === close) { depth--; if (depth === 0) return i + 1; }
    }
    throw new Error('Unbalanced bracket');
}

/** A top-level declaration (`function`, `class`, `const`) by name, without `export`. */
function declaration(source, name) {
    const pattern = new RegExp(`^(?:export )?(?:async )?(function|class|const|let) ${name}\\b`, 'm');
    const match = pattern.exec(source);
    if (!match) throw new Error(`Not found: ${name}`);
    let start = match.index;
    let i = start + match[0].length;
    if (match[1] === 'function') {
        i = matchBracket(source, source.indexOf('(', i));
        i = matchBracket(source, source.indexOf('{', i));
    } else if (match[1] === 'class') {
        i = matchBracket(source, source.indexOf('{', i));
    } else {
        const initializer = /^\s*=\s*/.exec(source.slice(i));
        i += initializer[0].length;
        if (source[i] === '{' || source[i] === '[') {
            i = matchBracket(source, i);
        } else {
            i = source.indexOf(';', i);
        }
        if (source[i] === ';') i++;
    }
    return source.slice(start, i).replace(/^export /, '');
}

/** A method of a class body by name (four-space indented). */
function method(source, name) {
    const pattern = new RegExp(`^    (?:async )?${name}\\(`, 'm');
    const match = pattern.exec(source);
    if (!match) throw new Error(`Method not found: ${name}`);
    let i = matchBracket(source, match.index + match[0].length - 1);
    i = matchBracket(source, source.indexOf('{', i));
    return source.slice(match.index, i);
}

const extracted = [
    ...['TokenHandler', 'IdentifierNotFoundError', 'TokenBudgetExceededError', 'InvalidCharacterNameError',
        'Message', 'MessageCollection', 'ChatCompletion', 'setOpenAIMessages', 'setOpenAIMessageExamples',
        'parseExampleIntoIndividual', 'formatWorldInfo', 'populationInjectionPrompts', 'populateChatHistory',
        'populateDialogueExamples', 'getPromptPosition', 'getPromptRole', 'populateChatCompletion',
        'preparePromptsForChatCompletion', 'prepareOpenAIMessages'].map(name => declaration(openai, name)),
    ...['DEFAULT_DEPTH', 'DEFAULT_ORDER', 'INJECTION_POSITION', 'Prompt', 'PromptCollection',
        'chatCompletionDefaultPrompts', 'promptManagerDefaultPromptOrder'].map(name => declaration(promptManagerSource, name)),
    ...['getExtensionPromptMaxDepth', 'getExtensionPrompt', 'getMediaDisplay', 'getMediaIndex'].map(name => declaration(scriptSource, name)),
    declaration(utilsSource, 'stringFormat'),
];
const promptManagerMethods = ['getPromptCollection', 'shouldTrigger', 'preparePrompt', 'isPromptDisabledForActiveCharacter',
    'getPromptOrderForCharacter', 'getPromptOrderEntry', 'getPromptById', 'getActiveGroupCharacters', 'isValidName',
    'sanitizeName', 'sanitizeServiceSettings', 'checkForMissingPrompts', 'addPromptOrderForCharacter', 'setPrompts']
    .map(name => method(promptManagerSource, name));

const harness = `
const extension_prompt_types = { NONE: -1, IN_PROMPT: 0, IN_CHAT: 1, BEFORE_PROMPT: 2 };
const extension_prompt_roles = { SYSTEM: 0, USER: 1, ASSISTANT: 2 };
const MAX_INJECTION_DEPTH = 10000;
const character_names_behavior = { NONE: -1, DEFAULT: 0, COMPLETION: 1, CONTENT: 2 };
const chat_completion_sources = { CLAUDE: 'claude', OPENROUTER: 'openrouter', CUSTOM: 'custom', DEEPSEEK: 'deepseek' };
const tool_reasoning_modes = { DISABLED: 'disabled', SINCE_LAST_USER: 'since_last_user', ACTIVE_CHAIN: 'active_chain' };
const interleaved_reasoning_providers = ['openrouter', 'custom'];
const persona_description_positions = { IN_PROMPT: 0, AFTER_CHAR: 1, TOP_AN: 2, BOTTOM_AN: 3, AT_DEPTH: 4, NONE: 9 };
const system_message_types = { NARRATOR: 'narrator' };
const MEDIA_DISPLAY = { LIST: 'list', GALLERY: 'gallery' };
const MEDIA_TYPE = { IMAGE: 'image', VIDEO: 'video', AUDIO: 'audio' };
const IGNORE_SYMBOL = Symbol.for('ignore');
const ToolManager = { isToolCallingSupported: () => false, canPerformToolCalls: () => false };
const isImageInliningSupported = () => false;
const isVideoInliningSupported = () => false;
const isAudioInliningSupported = () => false;
const isReasoningSignatureSupported = () => false;
const getEffectiveToolReasoningMode = () => 'disabled';
const getChatCompletionModel = () => oai_settings.deepseek_model;
const getGroupNames = () => scenario.groupMembers ?? [];
const eventSource = { emit: async () => {} };
const event_types = {};
let budgetError = false;
const toastr = { error: () => { budgetError = true; }, warning: () => {} };
const t = (strings, ...values) => strings.reduce((a, s, i) => a + s + (values[i] ?? ''), '');
let openai_messages_count = 0;

const oai_settings = scenario.oai;
const power_user = scenario.powerUser;
const selected_group = scenario.group ? 'group' : null;
const name1 = scenario.name1;
const name2 = scenario.name2;
let extension_prompts = {};
for (const p of scenario.extensionPrompts) {
    extension_prompts[p.key] = { value: String(p.value), position: Number(p.position), depth: Number(p.depth), scan: !!p.scan, role: Number(p.role ?? 0), filter: null };
}

function substituteParams(content, options = {}) {
    if (!content) return '';
    content = String(content);
    const dynamicMacros = options?.dynamicMacros ?? {};
    return content.replace(/\\{\\{([a-zA-Z]+)\\}\\}/g, (match, key) => {
        if (Object.hasOwn(dynamicMacros, key)) return String(dynamicMacros[key]);
        if (key === 'original') return options?.original ?? '';
        if (Object.hasOwn(scenario.macros, key)) return scenario.macros[key];
        return match;
    });
}
function substituteParamsExtended(content, additionalMacro = {}, postProcessFn = (x) => x) {
    return substituteParams(content, { dynamicMacros: additionalMacro, postProcessFn });
}
async function countTokensOpenAIAsync(messages, full = false) {
    if (!Array.isArray(messages)) messages = [messages];
    let count = 0;
    for (const message of messages) count += Math.ceil(Object.values(message).join('\\n\\n').length / 4);
    if (!full) count -= 2;
    return count;
}

${extracted.join('\n\n')}

const tokenHandler = new TokenHandler(countTokensOpenAIAsync);

class PromptManager {
    constructor() {
        this.configuration = { promptOrder: { strategy: 'global', dummyId: 100001 } };
        this.serviceSettings = oai_settings;
        this.activeCharacter = { id: 100001 };
        this.tokenHandler = tokenHandler;
        this.uuidCounter = 0;
    }
    getUuidv4() { return 'generated-' + (this.uuidCounter++); }
    log() {}
    render() {}
    setChatCompletion() {}
${promptManagerMethods.join('\n\n')}
}
const promptManager = new PromptManager();
promptManager.sanitizeServiceSettings();

const oaiMessages = setOpenAIMessages(scenario.chat);
const oaiMessageExamples = setOpenAIMessageExamples(scenario.mesExamples);
const [chat] = await prepareOpenAIMessages({
    ...scenario.input,
    name2,
    extensionPrompts: extension_prompts,
    messages: oaiMessages,
    messageExamples: oaiMessageExamples,
}, scenario.dryRun);
return { chat, budgetError, historyPrompts: oaiMessages, examples: oaiMessageExamples };
`;

const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
const run = new AsyncFunction('scenario', harness);

// --- Scenarios ----------------------------------------------------------------

const defaults = JSON.parse(JSON.stringify(eval(`(${declaration(promptManagerSource, 'chatCompletionDefaultPrompts').replace(/^const chatCompletionDefaultPrompts = /, '').replace(/;$/, '')})`)));
const baseOAI = () => ({
    openai_max_context: 4095,
    openai_max_tokens: 300,
    prompts: structuredClone(defaults.prompts),
    prompt_order: [],
    send_if_empty: '',
    impersonation_prompt: '[Write your next reply from the point of view of {{user}}.]',
    new_chat_prompt: '[Start a new Chat]',
    new_group_chat_prompt: '[Start a new group chat. Group members: {{group}}]',
    new_example_chat_prompt: '[Example Chat]',
    continue_nudge_prompt: '[Continue your last message without repeating its original content.]',
    wi_format: '{0}',
    scenario_format: '{{scenario}}',
    personality_format: '{{personality}}',
    group_nudge_prompt: '[Write the next reply only as {{char}}.]',
    names_behavior: 0,
    squash_system_messages: false,
    continue_prefill: false,
    assistant_prefill: '',
    chat_completion_source: 'deepseek',
    deepseek_model: 'deepseek-v4-flash',
    media_inlining: false,
});
const basePowerUser = () => ({ pin_examples: false, persona_description: '', persona_description_position: 0, console_log_prompts: false, media_display: 'list' });
const macros = { char: 'Seraphina', user: 'Alex', charIfNotGroup: 'Seraphina', group: 'Seraphina', scenario: 'A quiet forest glade.', personality: 'Kind and protective.' };
const message = (name, isUser, mes, extra = {}) => ({ name, is_user: isUser, is_system: false, mes, extra });
const baseChat = () => [
    message('Seraphina', false, '*Seraphina smiles.* Welcome, traveler.'),
    message('Alex', true, 'Hi! Where am I?'),
    message('Seraphina', false, 'You are in my glade.\r\nRest here.'),
    message('Alex', true, 'Thank you, {{char}}.'),
];
const baseInput = () => ({
    charDescription: 'Seraphina is a forest guardian.',
    charPersonality: 'Kind and protective.',
    scenario: 'A quiet forest glade.',
    worldInfoBefore: 'The glade is enchanted.',
    worldInfoAfter: 'Wolves roam at night.',
    bias: '',
    type: 'normal',
    quietPrompt: '',
    cyclePrompt: '',
    systemPromptOverride: '',
    jailbreakPromptOverride: '',
});
const examples = ['<START>\nAlex: Hello?\nSeraphina: *waves* Hi there.\nAlex: Nice to meet you.', '<start>\nSeraphina: Stay safe.\nAlex: I will.'];
const order = (entries) => [{ character_id: 100001, order: entries }];
const defaultOrder = () => JSON.parse(JSON.stringify(eval(`(${declaration(promptManagerSource, 'promptManagerDefaultPromptOrder').replace(/^const promptManagerDefaultPromptOrder = /, '').replace(/;$/, '')})`)));

function scenarioWith(name, changes) {
    const scenario = {
        name,
        oai: baseOAI(),
        powerUser: basePowerUser(),
        group: false,
        groupMembers: [],
        name1: 'Alex',
        name2: 'Seraphina',
        macros: { ...macros },
        extensionPrompts: [],
        chat: baseChat(),
        mesExamples: [...examples],
        input: baseInput(),
        dryRun: false,
    };
    changes(scenario);
    return scenario;
}

const scenarios = [
    scenarioWith('default prompt order', () => {}),
    scenarioWith('tight budget drops old messages and examples', s => {
        s.oai.openai_max_context = 380;
        s.oai.openai_max_tokens = 200;
    }),
    scenarioWith('mandatory prompts exceed the budget', s => {
        s.oai.openai_max_context = 120;
        s.oai.openai_max_tokens = 100;
    }),
    scenarioWith('in-chat extension prompts at depth', s => {
        s.extensionPrompts = [
            { key: '2_floating_prompt', value: '[Author note: keep it short]', position: 1, depth: 2, role: 0 },
            { key: 'DEPTH_PROMPT', value: '{{char}} is secretly a dragon.', position: 1, depth: 0, role: 0 },
            { key: 'customDepthWI_1_1', value: 'Lore entry for the user.', position: 1, depth: 1, role: 1 },
            { key: 'customDepthWI_1_0', value: 'Lore entry, system.', position: 1, depth: 1, role: 0 },
            { key: 'PERSONA_DESCRIPTION', value: 'Alex is a lost hiker.', position: 1, depth: 3, role: 0 },
            { key: 'customDepthWI_9_2', value: 'Too deep to fit.', position: 1, depth: 9, role: 2 },
        ];
    }),
    scenarioWith('custom prompts, absolute prompts and toggles', s => {
        s.oai.prompts.find(p => p.identifier === 'jailbreak').content = 'Stay in character as {{char}}.';
        s.oai.prompts.find(p => p.identifier === 'nsfw').content = 'Mature themes are allowed.';
        s.oai.prompts.push({ identifier: 'custom-relative', name: 'Style', role: 'system', content: 'Write vivid prose.', system_prompt: false, marker: false });
        s.oai.prompts.push({ identifier: 'custom-depth', name: 'Reminder', role: 'user', content: '(Reminder for {{user}})', system_prompt: false, marker: false, injection_position: 1, injection_depth: 1, injection_order: 50 });
        s.oai.prompts.push({ identifier: 'custom-depth-high', name: 'Priority', role: 'system', content: 'High priority note.', system_prompt: false, marker: false, injection_position: 1, injection_depth: 1, injection_order: 200 });
        s.oai.prompts.push({ identifier: 'impersonate-only', name: 'Only on impersonate', role: 'system', content: 'Impersonation hint.', system_prompt: false, injection_trigger: ['impersonate'] });
        const charDescription = s.oai.prompts.find(p => p.identifier === 'charDescription');
        Object.assign(charDescription, { injection_position: 1, injection_depth: 3, role: 'user' });
        const entries = defaultOrder();
        entries.find(e => e.identifier === 'enhanceDefinitions').enabled = true;
        entries.find(e => e.identifier === 'worldInfoAfter').enabled = false;
        entries.splice(2, 0, { identifier: 'custom-relative', enabled: true }, { identifier: 'custom-depth', enabled: true }, { identifier: 'custom-depth-high', enabled: true }, { identifier: 'impersonate-only', enabled: true });
        s.oai.prompt_order = order(entries);
        s.extensionPrompts = [{ key: '2_floating_prompt', value: 'Same depth as the reminder.', position: 1, depth: 1, role: 1 }];
    }),
    scenarioWith('relative extension prompts attach to main', s => {
        s.extensionPrompts = [
            { key: '2_floating_prompt', value: 'Author note before.', position: 2, depth: 4, role: 0 },
            { key: '1_memory', value: 'Summary: they met.', position: 0, depth: 2, role: 0 },
            { key: 'my-extension!', value: 'Extension text.', position: 0, depth: 0, role: 1 },
            { key: 'ignored-none', value: 'Not used.', position: -1, depth: 0, role: 0 },
        ];
    }),
    scenarioWith('relative extension prompts with an in-chat main prompt', s => {
        Object.assign(s.oai.prompts.find(p => p.identifier === 'main'), { injection_position: 1, injection_depth: 2, injection_order: 100 });
        s.extensionPrompts = [
            { key: '2_floating_prompt', value: 'Author note before.', position: 2, depth: 4, role: 0 },
            { key: '1_memory', value: 'Summary after.', position: 0, depth: 2, role: 0 },
        ];
    }),
    scenarioWith('disabled main prompt keeps relative inserts', s => {
        const entries = defaultOrder();
        entries.find(e => e.identifier === 'main').enabled = false;
        s.oai.prompt_order = order(entries);
        s.extensionPrompts = [{ key: '2_floating_prompt', value: 'Author note.', position: 0, depth: 4, role: 0 }];
    }),
    scenarioWith('continue with nudge', s => {
        s.input.type = 'continue';
        s.input.cyclePrompt = 'Thank you, {{char}}.  ';
        s.extensionPrompts = [{ key: 'DEPTH_PROMPT', value: 'Depth zero note.', position: 1, depth: 0, role: 0 }];
    }),
    scenarioWith('continue with prefill', s => {
        s.oai.continue_prefill = true;
        s.oai.names_behavior = 1;
        s.input.type = 'continue';
        s.input.cyclePrompt = 'You are in my glade.';
        s.chat.pop();
    }),
    scenarioWith('impersonate and quiet prompts', s => {
        s.input.type = 'impersonate';
        s.input.quietPrompt = 'Answer briefly as {{user}}.';
    }),
    scenarioWith('names in completion field', s => {
        s.oai.names_behavior = 1;
        s.chat.push(message('Señor López', false, 'Greetings from me.', { type: 'narrator' }));
        s.chat.push(message('Alex', true, 'Who are you?'));
    }),
    scenarioWith('names in content with narrator', s => {
        s.oai.names_behavior = 2;
        s.chat.push(message('System', false, 'The wind howls.', { type: 'narrator' }));
    }),
    scenarioWith('group chat', s => {
        s.group = true;
        s.groupMembers = ['Seraphina', 'Lumen'];
        s.macros.charIfNotGroup = 'Seraphina, Lumen';
        s.macros.group = 'Seraphina, Lumen';
        s.chat.push(message('Lumen', false, 'I am Lumen.'));
        s.chat.push(message('Alex', true, 'Hello both.'));
        s.mesExamples = ['<START>\nAlex: Hi\nLumen: Hey\nSeraphina: Hello'];
    }),
    scenarioWith('squash system messages', s => {
        s.oai.squash_system_messages = true;
        s.oai.prompts.find(p => p.identifier === 'nsfw').content = 'Aux prompt.';
    }),
    scenarioWith('squash is skipped on dry runs', s => {
        s.oai.squash_system_messages = true;
        s.dryRun = true;
    }),
    scenarioWith('character overrides', s => {
        s.input.systemPromptOverride = 'Card main prompt. Original: {{original}}';
        s.input.jailbreakPromptOverride = 'Card post-history for {{char}}.';
        Object.assign(s.oai.prompts.find(p => p.identifier === 'jailbreak'), { content: 'Preset PHI.', forbid_overrides: true });
    }),
    scenarioWith('send if empty and bias', s => {
        s.oai.send_if_empty = '[Continue]';
        s.chat.push(message('Seraphina', false, 'Is something wrong?'));
        s.input.bias = 'Seraphina says:';
    }),
    scenarioWith('pinned examples with a small budget', s => {
        s.powerUser.pin_examples = true;
        s.oai.openai_max_context = 420;
        s.oai.openai_max_tokens = 200;
    }),
    scenarioWith('persona in prompt and formats', s => {
        s.powerUser.persona_description = 'Alex is a curious hiker.';
        s.oai.wi_format = '[Lore: {0}] {1}';
        s.oai.scenario_format = 'Scenario: {{scenario}}';
        s.oai.personality_format = '';
    }),
    scenarioWith('empty prompts list falls back to defaults', s => {
        s.oai.prompts = [];
        s.input.worldInfoBefore = '';
    }),
];

const results = [];
for (const scenario of scenarios) {
    const input = structuredClone(scenario);
    const output = await run(structuredClone(scenario));
    results.push({ ...input, expected: output.chat, budgetError: output.budgetError });
}
fs.writeFileSync(`${fixtureDir}/prompt-assembly.json`, JSON.stringify({ scenarios: results }, null, 2) + '\n');
console.log(`prompt-assembly.json: ${results.length} scenarios`);

// --- Prompt converters -------------------------------------------------------------

const util = await import('../../../src/util.js');
util.setConfigFilePath('./default/config.yaml');
const converters = await import('../../../src/prompt-converters.js');
const names = (charName, userName, groupNames = []) => ({
    charName, userName, groupNames,
    startsWithGroupName(text) { return this.groupNames.some(n => text.startsWith(`${n}: `)); },
});
const conversationSamples = [
    [
        { role: 'system', content: 'Main prompt.' },
        { role: 'system', content: 'Description.' },
        { role: 'system', name: 'example_user', content: 'Hello?' },
        { role: 'system', name: 'example_assistant', content: 'Hi there.' },
        { role: 'system', content: '[Start a new Chat]' },
        { role: 'assistant', content: 'Welcome.' },
        { role: 'user', name: 'Alex', content: 'Thanks.' },
        { role: 'user', content: 'More text.' },
        { role: 'system', content: 'Post-history.' },
    ],
    [
        { role: 'assistant', content: 'Assistant first.' },
        { role: 'assistant', name: 'Lumen', content: 'Lumen: already prefixed' },
        { role: 'assistant', name: 'Lumen', content: 'not prefixed' },
        { role: 'user', content: '' },
        { role: 'user', content: 'after empty' },
        { role: 'assistant', content: 'Prefill' },
    ],
    [
        { role: 'user', content: [{ type: 'text', text: 'Look at this' }, { type: 'image_url', image_url: { url: 'data:image/png;base64,AAAA', detail: 'auto' } }] },
        { role: 'user', content: 'and this text' },
        { role: 'system', content: 'Mid system.' },
        { role: 'assistant', content: 'Nice picture.' },
    ],
    [
        { role: 'system', content: 'Only system.' },
    ],
    [],
    [
        { role: 'system', name: 'example_assistant', content: 'Lumen: group example' },
        { role: 'system', name: 'example_user', content: 'Alex: already named' },
        { role: 'tool', content: 'tool output', tool_call_id: 'x' },
        { role: 'assistant', content: 'calling', tool_calls: [{ id: 'x' }] },
    ],
];
const converterCases = [];
for (const [index, messages] of conversationSamples.entries()) {
    for (const type of ['', 'merge', 'merge_tools', 'semi', 'semi_tools', 'strict', 'strict_tools', 'single']) {
        const input = structuredClone(messages);
        const output = converters.postProcessPrompt(structuredClone(messages), type, names('Seraphina', 'Alex', ['Lumen']));
        const prefixed = converters.addAssistantPrefix(structuredClone(output), [], 'prefix');
        converterCases.push({ sample: index, type, input, expected: output, prefixed });
    }
}
fs.writeFileSync(`${fixtureDir}/prompt-converters.json`, JSON.stringify({ cases: converterCases }, null, 2) + '\n');
console.log(`prompt-converters.json: ${converterCases.length} cases`);
