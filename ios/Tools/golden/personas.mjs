// Runs the actual selection/locking functions from personas.js with UI and I/O
// replaced by no-ops. No replacement implementation of their state transitions.
// Run from the repository root: node ios/Tools/golden/personas.mjs
import fs from 'node:fs';

const source = fs.readFileSync('public/scripts/personas.js', 'utf8').replaceAll('\r\n', '\n');
function declaration(name, constant = false, code = source) {
    const start = code.search(new RegExp(`^(?:export )?(?:async )?${constant ? 'const' : 'function'} ${name}\\b`, 'm'));
    if (start < 0) throw new Error(`Missing ${name}`);
    const end = /\n};?(?=\n|$)/.exec(code.slice(start));
    if (!end) throw new Error(`Missing end of ${name}`);
    return code.slice(start, start + end.index + end[0].length).replace(/^export /, '');
}
const functions = ['selectCurrentPersona', 'setPersonaDescription', 'loadPersonaForCurrentChat', 'getConnectedPersonas',
    'initPersona', 'addMissingPersonas', 'toggleDefaultPersona', 'lockPersona', 'isPersonaConnectionLocked', 'deletePersona'];
const appSource = fs.readFileSync('public/script.js', 'utf8').replaceAll('\r\n', '\n');
const extracted = [declaration('persona_description_positions', true), ...functions.map(name => declaration(name)),
    declaration('getThumbnailUrl', false, appSource)].join('\n');
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
const run = new AsyncFunction('input', `
    let settings = structuredClone(input.settings);
    let power_user = settings.power_user;
    let name1 = settings.username;
    let user_avatar = settings.user_avatar;
    let chat_metadata = structuredClone(input.metadata ?? {});
    let avatars = [...input.avatars];
    const character = input.character ?? 'Ana.png';
    const name2 = 'Ana';
    const characters = [{ avatar: character }], this_chid = 0, selected_group = null;
    const DEFAULT_DEPTH = 2, DEFAULT_ROLE = 0;
    let personaLastLoadedChatId = null;
    const noop = () => {};
    const t = (parts, ...values) => parts.reduce((text, part, i) => text + part + (values[i] ?? ''), '');
    const console = { log: noop, warn: noop, debug: noop };
    const chain = new Proxy({}, { get: () => () => chain });
    const $ = () => chain;
    const updatePersonaUIStates = noop, updatePersonaConnectionsAvatarList = noop;
    const saveSettingsDebounced = noop, saveMetadataDebounced = noop, countPersonaDescriptionTokens = noop;
    const saveMetadata = async () => {};
    const eventSource = { emit: async () => {} }, event_types = {};
    const isPersonaPanelOpen = () => true;
    const getCurrentChatId = () => 'chat';
    const getCurrentConnectionObj = () => ({type: 'character', id: character});
    const getUserAvatars = async () => avatars;
    const setUserName = value => { name1 = value || 'User'; };
    const askForPersonaSelection = async () => input.choice ?? '';
    const uuidv4 = () => 'changed';
    const getRequestHeaders = () => ({});
    const fetch = async (_, options) => { avatars = avatars.filter(x => x !== JSON.parse(options.body).avatar); return {ok: true}; };
    async function setUserAvatar(avatar) { user_avatar = avatar; await selectCurrentPersona({toastPersonaNameChange: false}); }
    ${extracted}
    for (const action of input.actions) {
        switch (action.kind) {
            case 'select': await setUserAvatar(action.avatar); break;
            case 'load': await loadPersonaForCurrentChat(); break;
            case 'register': await addMissingPersonas(avatars); break;
            case 'default': await toggleDefaultPersona(action.avatar, {quiet: true}); break;
            case 'connection': await setUserAvatar(action.avatar); await lockPersona('character'); break;
            case 'remove': await deletePersona(action.avatar, {silent: true}); break;
        }
    }
    settings.username = name1;
    settings.user_avatar = user_avatar;
    return {settings, metadata: chat_metadata, avatarReference: getThumbnailUrl('persona', user_avatar)};
`);

function base() {
    return {
        username: 'Alice', user_avatar: 'a.png', unrelated: {keep: true},
        power_user: {
            personas: {'a.png': 'Alice', 'b.png': 'Bea', 'c.png': 'Cora'},
            persona_descriptions: {
                'a.png': {description: 'Alice description', position: 0, depth: 2, role: 0, lorebook: '', connections: [], title: ''},
                'b.png': {description: 'Bea description', position: 4, depth: 5, role: 1, lorebook: 'Bea lore', connections: [], title: 'Explorer', foreign: {keep: true}},
                'c.png': {description: 'Cora description', connections: [], title: ''},
            },
            persona_description: 'Alice description', persona_description_position: 0,
            persona_description_depth: 2, persona_description_role: 0, persona_description_lorebook: '',
            persona_show_notifications: false,
        },
    };
}
const scenarios = [];
function scenario(name, actions, change = () => {}, extra = {}) {
    const settings = base(); change(settings.power_user, settings);
    scenarios.push({name, settings, avatars: ['a.png', 'b.png', 'c.png'], character: 'Ana.png', metadata: {}, actions, ...extra});
}
scenario('descriptor and unknown keys', [{kind: 'select', avatar: 'b.png'}]);
scenario('descriptor defaults', [{kind: 'select', avatar: 'c.png'}]);
scenario('missing descriptor', [{kind: 'select', avatar: 'b.png'}], p => delete p.persona_descriptions['b.png']);
scenario('deprecated position', [{kind: 'select', avatar: 'b.png'}], p => p.persona_descriptions['b.png'].position = 1);
scenario('automatic lock', [{kind: 'select', avatar: 'b.png'}], p => p.persona_auto_lock = true);
scenario('chat lock beats default and connection', [{kind: 'load'}], p => {
    p.default_persona = 'c.png'; p.persona_descriptions['a.png'].connections = [{type: 'character', id: 'Ana.png'}];
}, {metadata: {persona: 'b.png', foreign: 7}});
scenario('character beats default', [{kind: 'load'}], p => {
    p.default_persona = 'c.png'; p.persona_descriptions['b.png'].connections = [{type: 'character', id: 'Ana.png'}];
});
scenario('missing lock falls back to default', [{kind: 'load'}], p => p.default_persona = 'b.png', {metadata: {persona: 'gone.png', foreign: 7}});
scenario('same default auto-locks', [{kind: 'load'}], p => {p.default_persona = 'a.png'; p.persona_auto_lock = true;});
scenario('multiple connections choose', [{kind: 'load'}], p => {
    p.persona_allow_multi_connections = true; p.default_persona = 'a.png';
    for (const key of ['b.png', 'c.png']) p.persona_descriptions[key].connections = [{type: 'character', id: 'Ana.png'}];
}, {choice: 'c.png'});
scenario('multiple connections cancel', [{kind: 'load'}], p => {
    p.persona_allow_multi_connections = true; p.default_persona = 'a.png';
    for (const key of ['b.png', 'c.png']) p.persona_descriptions[key].connections = [{type: 'character', id: 'Ana.png'}];
});
scenario('default toggle removes the key', [{kind: 'default', avatar: 'b.png'}, {kind: 'default', avatar: 'b.png'}]);
scenario('single character connection displaces the old one', [{kind: 'connection', avatar: 'b.png'}], p => {
    p.persona_descriptions['a.png'].connections = [{type: 'character', id: 'Ana.png'}, {type: 'group', id: 'keep'}];
});
scenario('delete locked default and load fallback', [{kind: 'remove', avatar: 'b.png'}], p => p.default_persona = 'b.png', {metadata: {persona: 'b.png'}});
scenario('copied-in avatars are registered', [{kind: 'register'}], p => {p.personas = {}; p.persona_descriptions = {};});
for (const item of scenarios) item.expected = await run(item);
fs.writeFileSync('ios/Packages/STCore/Tests/STCoreTests/Fixtures/personas.json', JSON.stringify(scenarios, null, 2) + '\n');
console.log(`Generated ${scenarios.length} persona scenarios from SillyTavern`);
