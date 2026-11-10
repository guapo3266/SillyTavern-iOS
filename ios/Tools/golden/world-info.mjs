// Runs SillyTavern's World Info scan on fixed scenarios.
//
//   node ios/Tools/golden/world-info.mjs
//
// checkWorldInfo, getSortedEntries, WorldInfoBuffer, WorldInfoTimedEffects and
// their helpers are cut verbatim out of public/scripts/world-info.js (plus
// getStringHash and escapeRegex from utils.js) and run with stand-ins for the
// app: World Info files come from the scenario, token counts are a quarter of
// the text length, macros are a fixed lookup, and Math.random follows a fixed
// sequence. The Swift test feeds the same stand-ins to WorldInfoScanner.
//
// Writes ios/Packages/STCore/Tests/STCoreTests/Fixtures/world-info.json.

import fs from 'node:fs';

const worldInfo = fs.readFileSync('public/scripts/world-info.js', 'utf8').replace(/\r\n/g, '\n');
const utils = fs.readFileSync('public/scripts/utils.js', 'utf8').replace(/\r\n/g, '\n');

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

/**
 * A top-level declaration by name, without `export`. SillyTavern's files are
 * consistently formatted, so a multi-line declaration ends at the first line
 * that starts with a closing bracket. This avoids parsing regex literals.
 */
function declaration(source, name) {
    const match = new RegExp(`^(?:export )?(?:async )?(function|class|const) ${name}\\b`, 'm').exec(source);
    if (!match) throw new Error(`Not found: ${name}`);
    const lineEnd = source.indexOf('\n', match.index);
    const header = source.slice(match.index, lineEnd);
    let end;
    if (/;\s*$/.test(header)) {
        end = lineEnd;
    } else {
        const closing = /\n[}\])][^\n]*/g;
        closing.lastIndex = lineEnd;
        const found = closing.exec(source);
        end = found.index + found[0].length;
    }
    return source.slice(match.index, end).replace(/^export /, '');
}

const extracted = [
    ...['world_info_insertion_strategy', 'world_info_logic', 'scan_state', 'sortFn', 'METADATA_KEY', 'DEFAULT_DEPTH',
        'DEFAULT_WEIGHT', 'MAX_SCAN_DEPTH', 'KNOWN_DECORATORS', 'defaultGlobalScanData', 'WorldInfoBuffer',
        'WorldInfoTimedEffects', 'world_info_position', 'wi_anchor_position', 'parseRegexFromString', 'getCharacterLore',
        'getGlobalLore', 'getChatLore', 'getPersonaLore', 'getSortedEntries', 'parseDecorators', 'checkWorldInfo', 'filterGroupsByScoring', 'filterGroupsByTimedEffects',
        'filterByInclusionGroups'].map(name => declaration(worldInfo, name)),
    ...['getStringHash', 'escapeRegex'].map(name => declaration(utils, name)),
];

const code = `
const settings = scenario.settings.world_info_settings;
let world_info = settings.world_info;
let selected_world_info = settings.world_info.globalSelect;
let world_info_depth = settings.world_info_depth;
let world_info_min_activations = settings.world_info_min_activations;
let world_info_min_activations_depth_max = settings.world_info_min_activations_depth_max;
let world_info_budget = settings.world_info_budget;
let world_info_include_names = settings.world_info_include_names;
let world_info_recursive = settings.world_info_recursive;
let world_info_overflow_alert = false;
let world_info_case_sensitive = settings.world_info_case_sensitive;
let world_info_match_whole_words = settings.world_info_match_whole_words;
let world_info_use_group_scoring = settings.world_info_use_group_scoring;
let world_info_character_strategy = settings.world_info_character_strategy;
let world_info_budget_cap = settings.world_info_budget_cap;
let world_info_max_recursion_steps = settings.world_info_max_recursion_steps;

const chat_metadata = { timedWorldInfo: structuredClone(scenario.timedWorldInfo) };
if (scenario.chatWorld) chat_metadata.world_info = scenario.chatWorld;
const power_user = { persona_description_lorebook: scenario.personaWorld ?? '' };
const extension_settings = { note: { allowWIScan: false } };
const this_chid = 0;
const characters = [{ name: 'Seraphina', avatar: scenario.character.avatar, data: { extensions: { world: scenario.character.world } } }];
const name1 = 'Alex';
const GENERATION_TYPE_TRIGGERS = ['normal', 'continue', 'impersonate', 'swipe', 'regenerate', 'quiet'];
const extension_prompt_roles = { SYSTEM: 0, USER: 1, ASSISTANT: 2 };
const NOTE_MODULE_NAME = '2_floating_prompt';
const metadata_keys = {};
const shouldWIAddPrompt = false;
const regex_placement = { WORLD_INFO: 5 };
const event_types = {};
const eventSource = { emit: async () => {} };
const toastr = { warning: () => {}, error: () => {} };
const extensionPrompts = {};
for (const p of scenario.extensionPrompts) extensionPrompts[p.key] = { value: p.value, position: 1, depth: 0, scan: p.scan, role: 0 };
const getContext = () => ({ extensionPrompts, tagMap: { [scenario.character.avatar]: scenario.character.tags } });
const getTagKeyForEntity = () => scenario.character.avatar;
const getCharaFilename = () => scenario.character.avatar.replace(/\\.[^/.]+$/, '');
async function loadWorldInfo(name) { return scenario.worlds[name] ? structuredClone(scenario.worlds[name]) : null; }
async function getExtensionPromptByName(key) { return substituteParams(extensionPrompts[key]?.value ?? ''); }
async function getTokenCountAsync(text) { return Math.ceil(String(text ?? '').length / 4); }
function getRegexedString(text) { return text; }
function substituteParams(content) {
    if (!content) return '';
    return String(content).replace(/\\{\\{([a-zA-Z]+)\\}\\}/g, (match, key) => Object.hasOwn(scenario.macros, key) ? scenario.macros[key] : match);
}
let randomIndex = 0;
const random = () => scenario.random[randomIndex++ % scenario.random.length];
const Math = Object.create(globalThis.Math, { random: { value: random } });

${extracted.join('\n\n')}

const result = await checkWorldInfo(scenario.chat, scenario.maxContext, scenario.isDryRun, { ...defaultGlobalScanData, ...scenario.globalScanData });
return {
    worldInfoBefore: result.worldInfoBefore,
    worldInfoAfter: result.worldInfoAfter,
    EMEntries: result.EMEntries,
    WIDepthEntries: result.WIDepthEntries,
    ANBeforeEntries: result.ANBeforeEntries,
    ANAfterEntries: result.ANAfterEntries,
    outletEntries: result.outletEntries,
    activated: [...result.allActivatedEntries].map(e => e.world + '.' + e.uid),
    timedWorldInfo: chat_metadata.timedWorldInfo,
    randomCalls: randomIndex,
};
`;
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
const run = new AsyncFunction('scenario', code);

// --- Scenarios ----------------------------------------------------------------

const template = Object.fromEntries(Object.entries({
    key: [], keysecondary: [], comment: '', content: '', constant: false, vectorized: false, selective: true,
    selectiveLogic: 0, addMemo: false, order: 100, position: 0, disable: false, ignoreBudget: false,
    excludeRecursion: false, preventRecursion: false, matchPersonaDescription: false, matchCharacterDescription: false,
    matchCharacterPersonality: false, matchCharacterDepthPrompt: false, matchScenario: false, matchCreatorNotes: false,
    delayUntilRecursion: 0, probability: 100, useProbability: true, depth: 4, outletName: '', group: '',
    groupOverride: false, groupWeight: 100, scanDepth: null, caseSensitive: null, matchWholeWords: null,
    useGroupScoring: null, automationId: '', role: 0, sticky: null, cooldown: null, delay: null, triggers: [],
}));
const entry = (uid, fields) => ({ uid, ...structuredClone(template), displayIndex: uid, ...fields });
const book = (...entries) => ({ entries: Object.fromEntries(entries.map(e => [String(e.uid), e])) });
const baseSettings = () => ({
    world_info_settings: {
        world_info: { globalSelect: ['Global'], charLore: [] },
        world_info_depth: 2,
        world_info_min_activations: 0,
        world_info_min_activations_depth_max: 0,
        world_info_budget: 25,
        world_info_include_names: true,
        world_info_recursive: false,
        world_info_case_sensitive: false,
        world_info_match_whole_words: false,
        world_info_use_group_scoring: false,
        world_info_character_strategy: 1,
        world_info_budget_cap: 0,
        world_info_max_recursion_steps: 0,
    },
});
const baseChat = () => [
    'Alex: Tell me about the dragon of the north.',
    'Seraphina: The forest is calm tonight.',
    'Alex: I found an old sword near the river.',
    'Seraphina: Welcome to the Glade, traveler.',
];

function scenarioWith(name, changes) {
    const scenario = {
        name,
        settings: baseSettings(),
        worlds: {
            Global: book(
                entry(0, { key: ['dragon'], content: 'Dragons sleep in the northern peaks.', comment: 'Dragon' }),
                entry(1, { key: ['sword'], content: 'The river sword belonged to a fallen knight.', order: 50 }),
                entry(2, { key: ['castle'], content: 'Not mentioned.', order: 10 }),
                entry(3, { constant: true, content: 'The world is called Eldoria.', order: 200 }),
            ),
            'Seraphina Lore': book(
                entry(0, { key: ['glade'], content: 'The Glade is protected by {{char}}.', position: 1 }),
                entry(1, { key: ['forest'], content: 'The forest whispers.', position: 4, depth: 2, role: 1 }),
            ),
        },
        character: { avatar: 'Seraphina.png', world: 'Seraphina Lore', tags: ['tag-fantasy'] },
        chatWorld: '',
        personaWorld: '',
        chat: baseChat(),
        maxContext: 4096,
        globalScanData: {},
        extensionPrompts: [],
        timedWorldInfo: {},
        macros: { char: 'Seraphina', user: 'Alex' },
        random: [0.5, 0.1, 0.9, 0.3, 0.7, 0.2],
        isDryRun: false,
    };
    changes(scenario);
    return scenario;
}

const scenarios = [
    scenarioWith('keys, constants and positions', () => {}),
    scenarioWith('scan depth limits the messages', s => {
        s.settings.world_info_settings.world_info_depth = 1;
    }),
    scenarioWith('case sensitivity and whole words', s => {
        s.worlds.Global = book(
            entry(0, { key: ['Dragon'], content: 'Case sensitive miss.', caseSensitive: true }),
            entry(1, { key: ['drag'], content: 'Whole word miss.', matchWholeWords: true }),
            entry(2, { key: ['drag'], content: 'Partial match hit.' }),
            entry(3, { key: ['old sword'], content: 'Multi-word key hit.', matchWholeWords: true }),
        );
    }),
    scenarioWith('regex keys', s => {
        s.worlds.Global = book(
            entry(0, { key: ['/drag(on|ons)/i'], content: 'Regex hit.' }),
            entry(1, { key: ['/^Alex:/m'], content: 'Anchored regex hit.' }),
            entry(2, { key: ['/unicorn/'], content: 'Regex miss.' }),
        );
    }),
    scenarioWith('secondary key logic', s => {
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], keysecondary: ['north'], selectiveLogic: 0, content: 'AND ANY hit.' }),
            entry(1, { key: ['dragon'], keysecondary: ['north', 'south'], selectiveLogic: 3, content: 'AND ALL miss.' }),
            entry(2, { key: ['dragon'], keysecondary: ['south'], selectiveLogic: 2, content: 'NOT ANY hit.' }),
            entry(3, { key: ['dragon'], keysecondary: ['north', 'river'], selectiveLogic: 1, content: 'NOT ALL miss.' }),
            entry(4, { key: ['dragon'], keysecondary: ['north'], selective: false, content: 'Not selective hit.' }),
        );
    }),
    scenarioWith('recursion', s => {
        s.settings.world_info_settings.world_info_recursive = true;
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], content: 'The dragon guards a crystal.' }),
            entry(1, { key: ['crystal'], content: 'The crystal hums with magic.' }),
            entry(2, { key: ['magic'], content: 'Magic is fading.', excludeRecursion: true }),
            entry(3, { key: ['magic'], content: 'Magic comes from the moon.', preventRecursion: true }),
            entry(4, { key: ['moon'], content: 'Never reached.' }),
            entry(5, { key: ['crystal'], content: 'Delayed until recursion.', delayUntilRecursion: 1 }),
        );
    }),
    scenarioWith('budget', s => {
        s.maxContext = 200;
        s.settings.world_info_settings.world_info_budget = 10;
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], content: 'A long description of the northern dragon and its many deeds.', order: 300 }),
            entry(1, { key: ['sword'], content: 'Short sword note.', order: 200 }),
            entry(2, { key: ['forest'], content: 'Ignores the budget.', ignoreBudget: true, order: 100 }),
        );
    }),
    scenarioWith('probability', s => {
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], content: 'Passes the roll.', probability: 60 }),
            entry(1, { key: ['calm'], content: 'Fails the roll.', probability: 5 }),
            entry(2, { key: ['forest'], content: 'Probability off.', probability: 1, useProbability: false }),
            entry(3, { key: ['north'], content: 'Second roll passes.', probability: 20 }),
        );
    }),
    scenarioWith('inclusion groups', s => {
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], content: 'Group A heavy.', group: 'A', groupWeight: 100 }),
            entry(1, { key: ['north'], content: 'Group A light.', group: 'A', groupWeight: 1 }),
            entry(6, { key: ['tell'], content: 'Group A medium.', group: 'A', groupWeight: 30 }),
            entry(2, { key: ['forest'], content: 'Group B override.', group: 'B', groupOverride: true, order: 50 }),
            entry(3, { key: ['calm'], content: 'Group B other.', group: 'B', order: 10 }),
            entry(7, { key: ['dragon'], content: 'Group D first.', group: 'D, E', groupWeight: 50 }),
            entry(8, { key: ['calm'], content: 'Group E only.', group: 'E', groupWeight: 50 }),
            entry(4, { key: ['dragon'], content: 'Group scoring loser.', group: 'C', useGroupScoring: true }),
            entry(5, { key: ['dragon', 'north'], content: 'Group scoring winner.', group: 'C', useGroupScoring: true }),
        );
    }),
    scenarioWith('timed effects start', s => {
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], content: 'Sticky entry.', sticky: 3 }),
            entry(1, { key: ['calm'], content: 'Cooldown entry.', cooldown: 2 }),
            entry(2, { key: ['forest'], content: 'Delayed entry.', delay: 10 }),
            entry(3, { key: ['north'], content: 'Short delay passes.', delay: 2 }),
        );
    }),
    scenarioWith('timed effects carried over', s => {
        // Same entries as the previous scenario, one message later, with its timed
        // effects as input: the sticky entry stays without a match and the
        // cooldown entry is suppressed despite matching.
        s.chainFrom = 'timed effects start';
        s.settings.world_info_settings.world_info_depth = 1;
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], content: 'Sticky entry.', sticky: 3 }),
            entry(1, { key: ['calm'], content: 'Cooldown entry.', cooldown: 2 }),
            entry(2, { key: ['forest'], content: 'Delayed entry.', delay: 10 }),
            entry(3, { key: ['north'], content: 'Short delay passes.', delay: 2 }),
        );
        s.chat = ['Alex: so calm here', ...baseChat()];
    }),
    scenarioWith('decorators', s => {
        s.worlds.Global = book(
            entry(0, { key: ['unicorn'], content: '@@activate\nForced on.' }),
            entry(1, { key: ['dragon'], content: '@@dont_activate\nForced off.' }),
            entry(2, { key: ['dragon'], content: '@@@unknown\n@@activate\nFallback decorator.' }),
        );
    }),
    scenarioWith('character filters and triggers', s => {
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], content: 'Only for Seraphina.', characterFilter: { isExclude: false, names: ['Seraphina'], tags: [] } }),
            entry(1, { key: ['dragon'], content: 'Excluded for Seraphina.', characterFilter: { isExclude: true, names: ['Seraphina'], tags: [] } }),
            entry(2, { key: ['dragon'], content: 'Needs another tag.', characterFilter: { isExclude: false, names: [], tags: ['tag-scifi'] } }),
            entry(3, { key: ['dragon'], content: 'Only on swipes.', triggers: ['swipe'] }),
            entry(4, { key: ['dragon'], content: 'On normal.', triggers: ['normal'] }),
        );
    }),
    scenarioWith('global scan data and injections', s => {
        s.globalScanData = { personaDescription: 'Alex owns a lantern.', characterDescription: 'Seraphina has wings.', scenario: 'A storm approaches.' };
        s.extensionPrompts = [
            { key: '2_floating_prompt', value: 'Remember the comet.', scan: true },
            { key: 'other', value: 'Not scanned meteor.', scan: false },
        ];
        s.worlds.Global = book(
            entry(0, { key: ['lantern'], content: 'Persona match.', matchPersonaDescription: true }),
            entry(1, { key: ['lantern'], content: 'Persona not enabled.' }),
            entry(2, { key: ['wings'], content: 'Description match.', matchCharacterDescription: true }),
            entry(3, { key: ['storm'], content: 'Scenario match.', matchScenario: true }),
            entry(4, { key: ['comet'], content: 'Injected prompt match.' }),
            entry(5, { key: ['meteor'], content: 'Not scanned.' }),
        );
    }),
    scenarioWith('all positions', s => {
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], content: 'Before.', position: 0 }),
            entry(1, { key: ['dragon'], content: 'After.', position: 1 }),
            entry(2, { key: ['dragon'], content: 'AN top.', position: 2 }),
            entry(3, { key: ['dragon'], content: 'AN bottom.', position: 3 }),
            entry(4, { key: ['dragon'], content: 'Depth 0 system.', position: 4, depth: 0 }),
            entry(5, { key: ['dragon'], content: 'Depth 0 system, second.', position: 4, depth: 0, order: 90 }),
            entry(6, { key: ['dragon'], content: 'Depth 3 assistant.', position: 4, depth: 3, role: 2 }),
            entry(7, { key: ['dragon'], content: 'Examples top.', position: 5 }),
            entry(8, { key: ['dragon'], content: 'Examples bottom.', position: 6 }),
            entry(9, { key: ['dragon'], content: 'Outlet one.', position: 7, outletName: 'mood' }),
            entry(10, { key: ['dragon'], content: 'Outlet two.', position: 7, outletName: 'mood', order: 50 }),
            entry(11, { key: ['dragon'], content: 'Outlet without a name.', position: 7 }),
        );
    }),
    scenarioWith('chat and persona lore go first', s => {
        s.chatWorld = 'Chat Lore';
        s.personaWorld = 'Persona Lore';
        s.worlds['Chat Lore'] = book(entry(0, { key: ['dragon'], content: 'Chat lore.', order: 1 }));
        s.worlds['Persona Lore'] = book(entry(0, { key: ['dragon'], content: 'Persona lore.', order: 2 }));
        s.settings.world_info_settings.world_info.charLore = [{ name: 'Seraphina', extraBooks: ['Extra Book'] }];
        s.worlds['Extra Book'] = book(entry(0, { key: ['dragon'], content: 'Extra character book.', order: 400 }));
    }),
    scenarioWith('global first strategy', s => {
        s.settings.world_info_settings.world_info_character_strategy = 2;
    }),
    scenarioWith('evenly strategy', s => {
        s.settings.world_info_settings.world_info_character_strategy = 0;
    }),
    scenarioWith('minimum activations scan deeper', s => {
        s.settings.world_info_settings.world_info_depth = 1;
        s.settings.world_info_settings.world_info_min_activations = 2;
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], content: 'Newest message.' }),
            entry(1, { key: ['river'], content: 'Third message.' }),
            entry(2, { key: ['Glade'], content: 'Oldest message.' }),
        );
    }),
    scenarioWith('dry run keeps timed effects', s => {
        s.isDryRun = true;
        s.worlds.Global = book(entry(0, { key: ['dragon'], content: 'Sticky on a dry run.', sticky: 2 }));
    }),
    scenarioWith('disabled and empty entries', s => {
        s.worlds.Global = book(
            entry(0, { key: ['dragon'], content: 'Disabled.', disable: true }),
            entry(1, { key: ['dragon'], content: '' }),
            entry(2, { key: [], content: 'No keys.' }),
            entry(3, { key: ['{{user}}'], content: 'Macro key.' }),
        );
    }),
];

const results = [];
for (const scenario of scenarios) {
    if (scenario.chainFrom) {
        scenario.timedWorldInfo = structuredClone(results.find(r => r.name === scenario.chainFrom).expected.timedWorldInfo);
        delete scenario.chainFrom;
    }
    const input = structuredClone(scenario);
    const expected = await run(structuredClone(scenario));
    results.push({ ...input, expected });
}
fs.writeFileSync('ios/Packages/STCore/Tests/STCoreTests/Fixtures/world-info.json', JSON.stringify({ scenarios: results }, null, 2) + '\n');
console.log(`world-info.json: ${results.length} scenarios`);
for (const r of results) console.log(`  ${r.name}: ${r.expected.activated.join(', ')} | random ${r.expected.randomCalls}`);
