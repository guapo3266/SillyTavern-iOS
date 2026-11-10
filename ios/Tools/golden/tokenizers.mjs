// Builds the tokenizer files bundled with the app and the fixture that checks them.
//
//   node ios/Tools/golden/tokenizers.mjs
//
// Writes:
//   ios/App/Resources/Tokenizers/cl100k.stbpe   tiktoken cl100k_base (OpenAI, default)
//   ios/App/Resources/Tokenizers/llama3.stbpe   Llama 3 (SillyTavern's fallback for DeepSeek)
//   ios/Packages/STCore/Tests/STCoreTests/Fixtures/tokenizer-cases.json
//
// The .stbpe format (little endian), read by BPETokenizer.swift:
//   "STBPE1" magic, u8 kind (0 = tiktoken ranks, 1 = merges),
//   u8 flags (bit 0: ignore merges, 1: NFKC, 2: NFC, 3: add prefix space)
//   u16 pattern count, then per pattern: u32 byte length + UTF-8
//   u32 token count, then per token (in id order): u16 byte length + raw bytes
//   kind 1 only: u32 merge count, then per merge: u32 left id + u32 right id
//
// Expected counts come from the libraries SillyTavern itself uses: `tiktoken` for
// cl100k and `@agnai/web-tokenizers` for the Hugging Face files. The script also
// re-implements the BPE that the Swift code uses and refuses to write anything if
// it disagrees with them.

import fs from 'node:fs';
import path from 'node:path';
import tiktoken from 'tiktoken';
import { Tokenizer } from '@agnai/web-tokenizers';

const outDir = 'ios/App/Resources/Tokenizers';
const fixturePath = 'ios/Packages/STCore/Tests/STCoreTests/Fixtures/tokenizer-cases.json';

// GPT-2 byte-level alphabet: byte -> character used in Hugging Face vocabularies.
function byteLevelAlphabet() {
    const bs = [];
    for (let b = 0x21; b <= 0x7E; b++) bs.push(b);
    for (let b = 0xA1; b <= 0xAC; b++) bs.push(b);
    for (let b = 0xAE; b <= 0xFF; b++) bs.push(b);
    const cs = [...bs];
    let n = 0;
    for (let b = 0; b < 256; b++) {
        if (!bs.includes(b)) {
            bs.push(b);
            cs.push(256 + n);
            n++;
        }
    }
    const toByte = new Map();
    bs.forEach((b, i) => toByte.set(String.fromCodePoint(cs[i]), b));
    return toByte;
}
const charToByte = byteLevelAlphabet();
function byteLevelKeyToBytes(key) {
    return Buffer.from(Array.from(key, ch => {
        const b = charToByte.get(ch);
        if (b === undefined) throw new Error(`Not a byte-level key: ${JSON.stringify(key)}`);
        return b;
    }));
}

function writeSTBPE(file, { kind, ignoreMerges, patterns, tokens, merges }) {
    const parts = [];
    const u8 = v => { const b = Buffer.alloc(1); b.writeUInt8(v); parts.push(b); };
    const u16 = v => { const b = Buffer.alloc(2); b.writeUInt16LE(v); parts.push(b); };
    const u32 = v => { const b = Buffer.alloc(4); b.writeUInt32LE(v); parts.push(b); };
    parts.push(Buffer.from('STBPE1', 'ascii'));
    u8(kind);
    u8(ignoreMerges ? 1 : 0);
    u16(patterns.length);
    for (const pattern of patterns) {
        const bytes = Buffer.from(pattern, 'utf8');
        u32(bytes.length);
        parts.push(bytes);
    }
    u32(tokens.length);
    for (const token of tokens) {
        u16(token.length);
        parts.push(token);
    }
    if (kind === 1) {
        u32(merges.length);
        for (const [left, right] of merges) {
            u32(left);
            u32(right);
        }
    }
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, Buffer.concat(parts));
    console.log(`${file}: ${fs.statSync(file).size} bytes, ${tokens.length} tokens`);
}

// tiktoken's _byte_pair_merge, counting only.
function rankBPECount(bytes, rankOf) {
    if (rankOf(bytes) !== undefined) return 1;
    let parts = [];
    for (let i = 0; i <= bytes.length; i++) parts.push(i);
    const rank = (i) => i + 2 < parts.length ? rankOf(bytes.subarray(parts[i], parts[i + 2])) ?? Infinity : Infinity;
    let ranks = parts.map((_, i) => rank(i));
    while (parts.length > 2) {
        let min = Infinity, at = -1;
        for (let i = 0; i < parts.length - 2; i++) if (ranks[i] < min) { min = ranks[i]; at = i; }
        if (at < 0) break;
        parts.splice(at + 1, 1);
        ranks.splice(at + 1, 1);
        ranks[at] = rank(at);
        if (at > 0) ranks[at - 1] = rank(at - 1);
    }
    return parts.length - 1;
}

// Hugging Face BPE: merge the adjacent pair with the lowest merge rank, leftmost first.
function mergesBPECount(bytes, byteToID, pairRank) {
    let symbols = Array.from(bytes, b => byteToID[b]);
    while (symbols.length > 1) {
        let best = Infinity, at = -1, result = -1;
        for (let i = 0; i < symbols.length - 1; i++) {
            const entry = pairRank.get(symbols[i] * 0x100000 + symbols[i + 1]);
            if (entry && entry[0] < best) { best = entry[0]; at = i; result = entry[1]; }
        }
        if (at < 0) break;
        symbols.splice(at, 2, result);
    }
    return symbols.length;
}

// GPT-2's pre-tokenizer (ByteLevel with use_regex).
const gpt2Pattern = "'s|'t|'re|'ve|'m|'ll|'d| ?\\p{L}+| ?\\p{N}+| ?[^\\s\\p{L}\\p{N}]+|\\s+(?!\\S)|\\s+";

function splitPieces(text, pattern) {
    const regex = new RegExp(pattern, 'gu');
    return Array.from(text.matchAll(regex), m => m[0]);
}

// --- cl100k ---------------------------------------------------------------
const cl = JSON.parse(fs.readFileSync('node_modules/tiktoken/encoders/cl100k_base.json', 'utf8'));
const clTokens = [];
for (const line of cl.bpe_ranks.split('\n').filter(Boolean)) {
    const [, offsetText, ...tokens] = line.split(' ');
    const offset = Number.parseInt(offsetText, 10);
    tokens.forEach((token, i) => { clTokens[offset + i] = Buffer.from(token, 'base64'); });
}
for (let i = 0; i < clTokens.length; i++) if (!clTokens[i]) throw new Error(`cl100k gap at ${i}`);
const clIndex = new Map(clTokens.map((t, i) => [t.toString('latin1'), i]));
const clPattern = cl.pat_str;

// --- llama3 ---------------------------------------------------------------
const llamaBuffer = fs.readFileSync('src/tokenizers/llama3.json');
const llamaJSON = JSON.parse(llamaBuffer.toString('utf8'));
const llamaTokens = [];
for (const [key, id] of Object.entries(llamaJSON.model.vocab)) llamaTokens[id] = byteLevelKeyToBytes(key);
for (let i = 0; i < llamaTokens.length; i++) if (!llamaTokens[i]) throw new Error(`llama3 gap at ${i}`);
const llamaIndex = new Map(llamaTokens.map((t, i) => [t.toString('latin1'), i]));
const llamaPattern = llamaJSON.pre_tokenizer.pretokenizers[0].pattern.Regex;

// --- claude (Hugging Face merges; checks the algorithm DeepSeek's file needs) ---
const claudeBuffer = fs.readFileSync('src/tokenizers/claude.json');
const claudeJSON = JSON.parse(claudeBuffer.toString('utf8'));
const claudeIDs = new Map();
for (const [key, id] of Object.entries(claudeJSON.model.vocab)) claudeIDs.set(byteLevelKeyToBytes(key).toString('latin1'), id);
const claudeByteToID = [];
for (let b = 0; b < 256; b++) claudeByteToID[b] = claudeIDs.get(Buffer.from([b]).toString('latin1'));
const claudePairs = new Map();
claudeJSON.model.merges.forEach((merge, rank) => {
    const [left, right] = typeof merge === 'string' ? merge.split(' ') : merge;
    const l = byteLevelKeyToBytes(left), r = byteLevelKeyToBytes(right);
    const result = claudeIDs.get(Buffer.concat([l, r]).toString('latin1'));
    claudePairs.set(claudeIDs.get(l.toString('latin1')) * 0x100000 + claudeIDs.get(r.toString('latin1')), [rank, result]);
});

// --- Reference counts --------------------------------------------------------
const encoder = tiktoken.encoding_for_model('gpt-3.5-turbo');
const llama = await Tokenizer.fromJSON(llamaBuffer);
const claude = await Tokenizer.fromJSON(fs.readFileSync('src/tokenizers/claude.json'));

const samples = [
    '', 'hi', 'Hello world', 'system\n\nWrite {{char}}\'s next reply in a fictional chat between {{charIfNotGroup}} and {{user}}.',
    'Añá 😀 niño', '   leading spaces', 'trailing spaces   ', 'tabs\tand\nnew\r\nlines\n\n\n',
    'Numbers 1234567 and 3.14159, 1,000,000.', 'CamelCaseWordsAndSNAKE_CASE_words', 'don\'t won\'t I\'ll we\'ve they\'re',
    'DON\'T WON\'T', '日本語のテキストと中文文本', 'Русский текст с пунктуацией!', 'العربية', '🧑‍🤝‍🧑 family emoji',
    '"Quoted" — em dash – en dash … ellipsis', '<START>\n{{user}}: Hi!\n{{char}}: *waves* Hello.', 'a'.repeat(300),
    '    '.repeat(40) + 'x', '!!!???...,,,;;;', 'https://example.com/path?query=1&b=2#hash', '```js\nconst x = 1;\n```',
    'Ünïcödé çømbïnïng: é ä', ' non-breaking em space',
];
for (const file of ['default/content/default_Seraphina.png']) {
    // Character text gives realistic prose; read it from the PNG's chara chunk if present.
    const data = fs.readFileSync(file);
    const at = data.indexOf(Buffer.from('chara\0'));
    if (at > 0) {
        const end = data.indexOf(Buffer.from('IEND'), at);
        const base64 = data.subarray(at + 6, end - 8).toString('latin1').replace(/[^A-Za-z0-9+/=]/g, '');
        try {
            const card = JSON.parse(Buffer.from(base64, 'base64').toString('utf8'));
            for (const field of ['description', 'personality', 'first_mes', 'mes_example', 'scenario']) {
                if (card[field]) samples.push(card[field]);
            }
        } catch { /* not decodable this way; skip */ }
    }
}

const cases = [];
let mismatches = 0;
for (const text of samples) {
    const expectedCl = encoder.encode(text).length;
    const expectedLlama = llama.encode(text).length;
    const expectedClaude = claude.encode(text).length;
    const ourCl = splitPieces(text, clPattern).reduce((n, p) => n + rankBPECount(Buffer.from(p, 'utf8'), b => clIndex.get(b.toString('latin1'))), 0);
    const ourLlama = splitPieces(text, llamaPattern).reduce((n, p) => n + rankBPECount(Buffer.from(p, 'utf8'), b => llamaIndex.get(b.toString('latin1'))), 0);
    const ourClaude = splitPieces(text.normalize('NFKC'), gpt2Pattern).reduce((n, p) => n + mergesBPECount(Buffer.from(p, 'utf8'), claudeByteToID, claudePairs), 0);
    if (ourCl !== expectedCl || ourLlama !== expectedLlama || ourClaude !== expectedClaude) {
        mismatches++;
        console.error('Mismatch', JSON.stringify(text.slice(0, 60)), { expectedCl, ourCl, expectedLlama, ourLlama, expectedClaude, ourClaude });
    }
    cases.push({ text, cl100k: expectedCl, llama3: expectedLlama, claude: expectedClaude });
}
if (mismatches) {
    console.error(`${mismatches} mismatches; nothing written.`);
    process.exit(1);
}

// Message counts as /api/tokenizers/openai/count computes them, minus 2 unless `full`.
const messageSamples = [
    [{ role: 'system', content: 'Hello world' }, false],
    [{ role: 'system', content: 'Write {{char}}\'s next reply.' }, false],
    [{ role: 'system', content: 'Hi there.', name: 'example_assistant' }, false],
    [{ role: 'user', content: 'Añá 😀 niño' }, false],
    [{ content: 'World Info entry text for budget counting.' }, true],
];
const messageCases = messageSamples.map(([message, full]) => {
    const values = Object.values(message);
    let tiktokenCount = 3;
    for (const [key, value] of Object.entries(message)) {
        tiktokenCount += encoder.encode(value).length;
        if (key === 'name') tiktokenCount += 1;
    }
    tiktokenCount += 3;
    const webCount = llama.encode(values.join('\n\n')).length;
    const adjust = full ? 0 : 2;
    return { fields: Object.entries(message), full, cl100k: tiktokenCount - adjust, llama3: webCount - adjust };
});

writeSTBPE(path.join(outDir, 'cl100k.stbpe'), { kind: 0, ignoreMerges: true, patterns: [clPattern], tokens: clTokens });
writeSTBPE(path.join(outDir, 'llama3.stbpe'), { kind: 0, ignoreMerges: true, patterns: [llamaPattern], tokens: llamaTokens });
fs.writeFileSync(fixturePath, JSON.stringify({ cases, messageCases }, null, 2) + '\n');
console.log(`${fixturePath}: ${cases.length} cases`);
