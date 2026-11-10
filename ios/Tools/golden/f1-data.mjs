// Generates the golden fixtures for phase F1 (data layer) from SillyTavern's own code.
//
//   node ios/Tools/golden/f1-data.mjs
//
// Run from the repository root. Exported functions are imported as-is; the
// character conversion helpers are not exported, so their source text is taken
// verbatim from src/endpoints/characters.js and evaluated with the same helpers
// they import. The Swift tests then check that the port gives identical results.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import _ from 'lodash';
import sanitize from 'sanitize-filename';
import bytes from 'bytes';

const util = await import('../../../src/util.js');
util.setConfigFilePath('./default/config.yaml');
const { getBackupKey, getChatInfo } = await import('../../../src/endpoints/chats.js');
const cardParser = await import('../../../src/character-card-parser.js');
const { TavernCardValidator } = await import('../../../src/validator/TavernCardValidator.js');

const FIXED_HUMANIZED = '2026-11-09@12h00m00s000ms';
const outDir = 'ios/Packages/STCore/Tests/STCoreTests/Fixtures';

// ---------------------------------------------------------------------------
// Character helpers, evaluated from the original source text.

function extractFunction(source, name) {
    const start = source.indexOf(`function ${name}(`);
    if (start < 0) throw new Error(`function ${name} not found`);
    let depth = 0;
    for (let i = source.indexOf('{', start); i < source.length; i++) {
        if (source[i] === '{') depth++;
        if (source[i] === '}' && --depth === 0) return source.slice(start, i + 1);
    }
    throw new Error(`unbalanced ${name}`);
}

const charactersSource = fs.readFileSync('src/endpoints/characters.js', 'utf8');
const helperNames = ['getCharaCardV2', 'convertToV2', 'readFromV2', 'charaFormatData', 'unsetPrivateFields'];
const helperSource = helperNames.map(n => extractFunction(charactersSource, n)).join('\n\n');
const helpers = new Function(
    '_', 'humanizedDateTime', 'tryParse', 'deepMerge', 'readWorldInfoFile', 'convertWorldInfoToCharacterBook', 'console',
    `${helperSource}\nreturn { ${helperNames.join(', ')} };`,
)(
    _,
    () => FIXED_HUMANIZED,
    util.tryParse,
    util.deepMerge,
    () => null,
    () => null,
    { warn() {}, info() {}, log() {}, error() {}, debug() {} },
);

// ---------------------------------------------------------------------------
// JSON: parsing and JSON.stringify output.

const jsonSources = [
    '0', '-0', '1', '-1', '0.1', '0.5', '1.5e3', '1e21', '1e20', '123e18', '1e-6', '1e-7', '1.5e-7',
    '123456789.123', '9007199254740991', '9007199254740993', '1152921504606846976',
    '123456789012345678901234', '5e-324', '1.7976931348623157e308', '0.000001234', '100', '2.50',
    '-123.456e-10', '1E2', '1e+2', '0.1e1', '3.14159265358979323846',
    'true', 'false', 'null', '""',
    '"plain"', '"quote \\" backslash \\\\ slash \\/"', '"\\u0001\\u001f\\b\\f\\n\\r\\t"',
    '"\\u00e9 é \\ud83d\\ude00 😀 \\u2028 \\u2029"', '"\\u0000x"', '"\\u007f\\u0080\\u009f"',
    '[]', '{}', '[1,[2,[3,[]]],{}]',
    '{"b":1,"a":2,"10":3,"2":4,"01":5,"-1":6,"4294967294":7,"4294967295":8,"1.5":9}',
    '{"a":1,"a":2,"b":3}',
    '{"nested":{"z":[1,2,{"y":null}],"x":{}},"e":[],"s":"t"}',
    ' \t\r\n{ "spaced" : [ 1 , 2 ] } \n',
];

const invalidJson = [
    '', ' ', '{', '[1,]', '{"a":1,}', '{"a" 1}', '{a:1}', "'a'", '"unterminated', '"\\u00"', '"\\x41"',
    '"tab\there"', '"line\nbreak"', '01', '1.', '.5', '+1', '-', '1e', '1e+', 'NaN', 'Infinity', 'undefined',
    'tru', 'nul', '1 2', '{} []', '[1 2]', '"\\ud800"x',
];

const json = jsonSources.map(source => {
    const value = JSON.parse(source);
    return { source, compact: JSON.stringify(value), pretty: JSON.stringify(value, null, 4) };
});
const invalid = invalidJson.filter(source => {
    try { JSON.parse(source); return false; } catch { return true; }
});
if (invalid.length !== invalidJson.length) {
    throw new Error('an "invalid" JSON sample is accepted by JSON.parse');
}

// ---------------------------------------------------------------------------
// PNG card read/write, byte for byte.

// A valid 1x1 RGBA PNG with an existing tEXt "chara" chunk to be replaced.
function chunk(name, data) {
    const out = Buffer.alloc(12 + data.length);
    out.writeUInt32BE(data.length, 0);
    out.write(name, 4, 'latin1');
    data.copy(out, 8);
    const crcInput = Buffer.concat([Buffer.from(name, 'latin1'), data]);
    out.writeInt32BE(crc32(crcInput), 8 + data.length);
    return out;
}
function crc32(buf) {
    let c, crc = 0xFFFFFFFF;
    for (let n = 0; n < buf.length; n++) {
        c = (crc ^ buf[n]) & 0xFF;
        for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
        crc = (crc >>> 8) ^ c;
    }
    return (crc ^ 0xFFFFFFFF) | 0;
}
const ihdr = Buffer.from([0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0]);
const idat = Buffer.from([0x78, 0x9c, 0x63, 0x60, 0x60, 0x60, 0xf8, 0x0f, 0x00, 0x01, 0x04, 0x01, 0x00]);
const oldChara = Buffer.from('chara\0' + Buffer.from('{"name":"Old"}').toString('base64'), 'latin1');
const otherText = Buffer.from('Comment\0keep me', 'latin1');
const basePng = Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
    chunk('IHDR', ihdr), chunk('tEXt', otherText), chunk('tEXt', oldChara), chunk('IDAT', idat), chunk('IEND', Buffer.alloc(0)),
]);

const cardForWrite = JSON.stringify({
    name: 'Añá 😀', description: 'Line 1\nLine 2', spec: 'chara_card_v2', spec_version: '2.0',
    data: { name: 'Añá 😀', tags: ['a', 'b'], extensions: { fav: true, talkativeness: 0.5 } },
});
const writtenPng = cardParser.write(basePng, cardForWrite);

const seraphinaPng = fs.readFileSync('default/content/default_Seraphina.png');
const seraphinaRaw = cardParser.read(seraphinaPng);

// ---------------------------------------------------------------------------
// Character normalisation (getCharaCardV2 with hoistDate = false, as the list does).

const v1Card = {
    name: 'Legacy', description: 'desc', personality: '', scenario: 'scn', first_mes: 'Hi', mes_example: '',
    creatorcomment: 'notes', talkativeness: '0.8', fav: true, tags: 'one, two ,,three', create_date: '2020-01-01',
    depth_prompt_prompt: 'dp', depth_prompt_depth: '', depth_prompt_role: null, unknown_field: 42,
};
const v2Card = {
    name: 'V1 name', spec: 'chara_card_v2', spec_version: '2.0', json_data: 'drop me', chat: 'Existing chat',
    data: {
        name: 'V2 name', description: 'v2 desc', personality: 'p', scenario: 's', first_mes: 'f', mes_example: 'm',
        tags: ['x'], alternate_greetings: ['g1'], extensions: { fav: true, world: 'Book' },
    },
};
const v2WithoutExtensions = {
    spec: 'chara_card_v2', spec_version: '2.0',
    data: { name: 'Bare', description: '', personality: '', scenario: '', first_mes: '', mes_example: '', tags: [] },
};
const v3Card = {
    spec: 'chara_card_v3', spec_version: '3.0',
    data: {
        name: 'Three', description: 'd', personality: '', scenario: '', first_mes: 'hello', mes_example: '',
        tags: [], extensions: { talkativeness: 0.2, fav: false }, group_only_greetings: ['x'],
    },
};
const specWithoutData = { spec: 'chara_card_v2', name: 'Broken' };

const normalizeCases = [v1Card, v2Card, v2WithoutExtensions, v3Card, specWithoutData, JSON.parse(seraphinaRaw)]
    .map(card => ({ input: card, output: helpers.getCharaCardV2(_.cloneDeep(card), {}, false) }));

const formCases = [
    {
        json_data: JSON.stringify({ keep: 'foreign key', data: { extensions: { custom: { a: 1 } }, character_book: { entries: [] } } }),
        ch_name: 'Form', description: 'D', personality: 'P', scenario: '', first_mes: 'F', mes_example: '',
        creator_notes: 'N', system_prompt: 'S', post_history_instructions: 'J', tags: 'a, b', creator: 'me',
        character_version: '1', alternate_greetings: 'only one', talkativeness: '0.3', fav: 'true',
        world: '', depth_prompt_prompt: 'deep', depth_prompt_depth: '2', depth_prompt_role: 'user',
        extensions: JSON.stringify({ custom: { b: 2 }, newone: true }),
    },
    { ch_name: 'Minimal' },
    { json_data: 'not json', ch_name: 'Bad json', tags: ['x', 'y'], alternate_greetings: ['g1', 'g2'], fav: true, talkativeness: 0 },
].map(form => ({ input: form, output: helpers.charaFormatData(_.cloneDeep(form), {}) }));

const validatorCases = [v1Card, v2Card, v2WithoutExtensions, v3Card, specWithoutData, JSON.parse(seraphinaRaw),
    { spec: 'chara_card_v3', spec_version: '4.0', data: {} }, { spec: 'chara_card_v3', spec_version: '3.5' },
    {
        spec: 'chara_card_v2', spec_version: '2.0', data: {
            name: '', description: '', personality: '', scenario: '', first_mes: '', mes_example: '', creator_notes: '',
            system_prompt: '', post_history_instructions: '', alternate_greetings: [], tags: [], creator: '',
            character_version: '', extensions: {}, character_book: { entries: [] },
        },
    },
].map(card => {
    const validator = new TavernCardValidator(card);
    return { input: card, version: validator.validate(), error: validator.lastValidationError };
});

// ---------------------------------------------------------------------------
// Small utilities.

const backupKeys = ['Seraphina', 'Seraphina - 2026-11-09@12h00m00s000ms', 'セラフィナ', 'Añá', 'a/b:c*d?', 'Mixed 字 Name', ''].map(name => ({ name, key: getBackupKey(name) }));
const sanitized = ['normal.png', 'a/b\\c:d*e?f"g<h>i|j', 'ctrl\u0001\u001f\u0080\u009fend', '.', '..', '...', 'CON', 'con.txt', 'lpt9.png', 'COM10', 'trailing. . ', 'x'.repeat(300), 'é'.repeat(200), '😀'.repeat(70), ' lead', 'ok.jsonl']
    .map(input => ({ input, output: sanitize(input) }));
const byteSizes = [0, 1, 1023, 1024, 1536, 10240, 1048575, 1048576, 1572864, 123456789, 1073741824, 5e12, 2 ** 50 * 3, 1.005 * 1024]
    .map(value => ({ value, text: bytes.format(value) }));
const humanized = [0, 1762689600123, 1700000000000, 951782400999].map(timestamp => ({ timestamp, text: util.humanizedDateTime(timestamp) }));

// ---------------------------------------------------------------------------
// Chat list entries (getChatInfo), from real files.

const chatDir = fs.mkdtempSync(path.join(os.tmpdir(), 'st-golden-'));
const chatFiles = {
    'normal.jsonl': [
        { chat_metadata: { integrity: 'abc', note: 1 }, user_name: 'unused', character_name: 'unused' },
        { name: 'User', is_user: true, mes: 'hello', send_date: '2026-11-09T10:00:00.000Z' },
        { name: 'Seraphina', is_user: false, mes: 'x'.repeat(500), send_date: '2026-11-09T10:00:05.000Z' },
    ].map(x => JSON.stringify(x)).join('\n'),
    'header-only.jsonl': JSON.stringify({ chat_metadata: {}, user_name: 'unused', character_name: 'unused' }),
    'corrupt-tail.jsonl': [
        JSON.stringify({ chat_metadata: {}, user_name: 'unused', character_name: 'unused' }),
        JSON.stringify({ name: 'A', mes: 'ok', send_date: 1700000000000 }),
        '{"name":"B","mes":"trunc',
    ].join('\n'),
    'empty-message.jsonl': [
        JSON.stringify({ chat_metadata: {}, user_name: 'unused', character_name: 'unused' }),
        JSON.stringify({ name: 'A', mes: '', send_date: '2026-01-01T00:00:00.000Z' }),
    ].join('\n'),
};
const chatInfos = [];
for (const [name, content] of Object.entries(chatFiles)) {
    const file = path.join(chatDir, name);
    fs.writeFileSync(file, content);
    const info = await getChatInfo(file, {}, true);
    delete info.last_mes; // falls back to the file's mtime when the last line has no date; checked separately
    chatInfos.push({ name, content, info });
}
fs.rmSync(chatDir, { recursive: true, force: true });

// ---------------------------------------------------------------------------

const golden = {
    generatedFrom: 'ios/Tools/golden/f1-data.mjs',
    fixedHumanizedDateTime: FIXED_HUMANIZED,
    json,
    invalidJson,
    png: {
        base: basePng.toString('base64'),
        cardForWrite,
        written: Buffer.from(writtenPng).toString('base64'),
        seraphinaRaw,
    },
    normalizeCases,
    formCases,
    validatorCases,
    backupKeys,
    sanitized,
    byteSizes,
    humanized,
    chatInfos,
};

fs.mkdirSync(outDir, { recursive: true });
fs.writeFileSync(path.join(outDir, 'golden-f1.json'), JSON.stringify(golden, null, 2) + '\n');
console.log(`wrote ${path.join(outDir, 'golden-f1.json')}`);
process.exit(0);
