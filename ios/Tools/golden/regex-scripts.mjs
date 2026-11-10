// Runs SillyTavern's regex script engine on fixed cases.
//
//   node ios/Tools/golden/regex-scripts.mjs
//
// getRegexedString, runRegexScript and their helpers are cut verbatim out of
// public/scripts/extensions/regex/engine.js and public/scripts/utils.js and
// evaluated with stand-ins for the script list and macro substitution. The
// expected strings therefore come from V8's own RegExp, which is what the Swift
// side (NSRegularExpression plus a JavaScript-to-ICU translation) has to match.
//
// Writes ios/Packages/STCore/Tests/STCoreTests/Fixtures/regex-scripts.json.

import fs from 'node:fs';

// The checkout may use CRLF line endings; the extraction below expects LF.
const engine = fs.readFileSync('public/scripts/extensions/regex/engine.js', 'utf8').replace(/\r\n/g, '\n');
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

function declaration(source, name) {
    const match = new RegExp(`^(?:export )?(?:async )?(function|class|const) ${name}\\b`, 'm').exec(source);
    if (!match) throw new Error(`Not found: ${name}`);
    let i = match.index + match[0].length;
    if (match[1] === 'function') {
        i = matchBracket(source, source.indexOf('(', i));
        i = matchBracket(source, source.indexOf('{', i));
    } else if (match[1] === 'class') {
        i = matchBracket(source, source.indexOf('{', i));
    } else {
        i += /^\s*=\s*/.exec(source.slice(i))[0].length;
        i = source[i] === '{' || source[i] === '[' ? matchBracket(source, i) : source.indexOf(';', i);
        if (source[i] === ';') i++;
    }
    return source.slice(match.index, i).replace(/^export /, '');
}

// The sanitizer's regex has an unbalanced `[` inside a character class, which the
// bracket matcher cannot see through, so it is cut by its known end instead.
function sanitizeRegexMacroSource() {
    const start = engine.indexOf('function sanitizeRegexMacro(');
    const end = engine.indexOf('\n}\n', start) + 2;
    return engine.slice(start, end).replace(/\r/g, '');
}

const code = `
const extension_settings = { disabledExtensions: [] };
const substitute_find_regex = { NONE: 0, RAW: 1, ESCAPED: 2 };
function getRegexScripts() { return testCase.scripts; }
function substituteParams(content, options = {}) {
    if (!content) return '';
    const post = options?.postProcessFn ?? ((x) => x);
    return String(content).replace(/\\{\\{([a-zA-Z]+)\\}\\}/g, (match, key) => {
        if (key === 'char' && options?.name2Override) return post(options.name2Override);
        if (Object.hasOwn(testCase.macros, key)) return post(testCase.macros[key]);
        return match;
    });
}
function substituteParamsExtended(content, additionalMacro = {}, postProcessFn = (x) => x) {
    return substituteParams(content, { dynamicMacros: additionalMacro, postProcessFn });
}
${declaration(utils, 'regexFromString')}
${declaration(engine, 'RegexProvider')}
${sanitizeRegexMacroSource()}
${declaration(engine, 'getRegexedString')}
${declaration(engine, 'runRegexScript')}
${declaration(engine, 'filterString')}
return getRegexedString(testCase.input, testCase.placement, testCase.options);
`;
const run = new Function('testCase', code);

const script = (fields) => ({
    id: fields.id ?? 'id',
    scriptName: fields.scriptName ?? 'script',
    findRegex: '',
    replaceString: '',
    trimStrings: [],
    placement: [2],
    disabled: false,
    markdownOnly: false,
    promptOnly: false,
    runOnEdit: true,
    substituteRegex: 0,
    minDepth: null,
    maxDepth: null,
    ...fields,
});
const macros = { char: 'Seraphina', user: 'Alex' };
const AI = 2, USER = 1, REASONING = 6, WORLD_INFO = 5;

const cases = [
    { name: 'global literal', scripts: [script({ findRegex: '/foo/g', replaceString: 'bar' })], input: 'foo food foo', placement: AI },
    { name: 'first match only without g', scripts: [script({ findRegex: '/foo/', replaceString: 'bar' })], input: 'foo foo', placement: AI },
    { name: 'bare pattern', scripts: [script({ findRegex: 'o+', replaceString: '0' })], input: 'foo boo', placement: AI },
    { name: 'multiline anchors', scripts: [script({ findRegex: '/^hello/gim', replaceString: 'Hi' })], input: 'Hello there\nhello again\nsay hello', placement: AI },
    { name: 'dollar without m ignores trailing newline', scripts: [script({ findRegex: '/end$/g', replaceString: 'END' })], input: 'the end\n', placement: AI },
    { name: 'dollar at the very end', scripts: [script({ findRegex: '/end$/g', replaceString: 'END' })], input: 'the end', placement: AI },
    { name: 'swap groups', scripts: [script({ findRegex: '/(\\w+) (\\w+)/', replaceString: '$2 $1' })], input: 'hello world!', placement: AI },
    { name: 'named groups', scripts: [script({ findRegex: '/(?<word>\\w+)!/g', replaceString: '<$<word>>' })], input: 'wow! yes! no', placement: AI },
    { name: 'match macro', scripts: [script({ findRegex: '/\\*([^*]+)\\*/g', replaceString: '<i>{{match}}</i>' })], input: '*smiles* and *waves*', placement: AI },
    { name: 'trim strings with macros', scripts: [script({ findRegex: '/"(.+?)"/g', replaceString: '“$1”', trimStrings: ['{{char}}: '] })], input: '"Seraphina: hi" and "bye"', placement: AI },
    { name: 'macros in the replacement', scripts: [script({ findRegex: '/you/gi', replaceString: '{{user}}' })], input: 'You and you', placement: AI },
    { name: 'raw macros in find', scripts: [script({ findRegex: '/{{char}}/g', replaceString: 'she', substituteRegex: 1 })], input: 'Seraphina waves. Seraphina smiles.', placement: AI },
    { name: 'escaped macros in find', scripts: [script({ findRegex: '/{{char}}/g', replaceString: 'X', substituteRegex: 2 })], input: 'S.e (x)? and Sxe (x)?', placement: AI, macros: { char: 'S.e (x)?' } },
    { name: 'unescaped macros break on special characters', scripts: [script({ findRegex: '/{{char}}/g', replaceString: 'X', substituteRegex: 1 })], input: 'S.e (x)? and Sxe x', placement: AI, macros: { char: 'S.e (x)?' } },
    { name: 'placement filter', scripts: [script({ findRegex: '/a/g', replaceString: 'b', placement: [USER] })], input: 'banana', placement: AI },
    { name: 'user input placement', scripts: [script({ findRegex: '/a/g', replaceString: 'b', placement: [USER, AI] })], input: 'banana', placement: USER },
    { name: 'disabled script', scripts: [script({ findRegex: '/a/g', replaceString: 'b', disabled: true })], input: 'banana', placement: AI },
    { name: 'markdown only skipped for prompts', scripts: [script({ findRegex: '/a/g', replaceString: 'b', markdownOnly: true })], input: 'banana', placement: AI, options: { isPrompt: true } },
    { name: 'markdown only applies to markdown', scripts: [script({ findRegex: '/a/g', replaceString: 'b', markdownOnly: true })], input: 'banana', placement: AI, options: { isMarkdown: true } },
    { name: 'prompt only applies to prompts', scripts: [script({ findRegex: '/a/g', replaceString: 'b', promptOnly: true })], input: 'banana', placement: AI, options: { isPrompt: true } },
    { name: 'plain scripts skip prompts', scripts: [script({ findRegex: '/a/g', replaceString: 'b' })], input: 'banana', placement: AI, options: { isPrompt: true } },
    { name: 'edit skips scripts not run on edit', scripts: [script({ findRegex: '/a/g', replaceString: 'b', runOnEdit: false })], input: 'banana', placement: AI, options: { isEdit: true } },
    { name: 'min depth', scripts: [script({ findRegex: '/a/g', replaceString: 'b', promptOnly: true, minDepth: 2 })], input: 'banana', placement: AI, options: { isPrompt: true, depth: 1 } },
    { name: 'max depth', scripts: [script({ findRegex: '/a/g', replaceString: 'b', promptOnly: true, maxDepth: 3 })], input: 'banana', placement: AI, options: { isPrompt: true, depth: 3 } },
    { name: 'beyond max depth', scripts: [script({ findRegex: '/a/g', replaceString: 'b', promptOnly: true, maxDepth: 3 })], input: 'banana', placement: AI, options: { isPrompt: true, depth: 4 } },
    { name: 'scripts chain in order', scripts: [script({ findRegex: '/a/g', replaceString: 'b' }), script({ findRegex: '/b/g', replaceString: 'c' })], input: 'aab', placement: AI },
    { name: 'reasoning placement', scripts: [script({ findRegex: '/secret/g', replaceString: '***', placement: [REASONING] })], input: 'a secret thought', placement: REASONING },
    { name: 'world info placement', scripts: [script({ findRegex: '/dragon/gi', replaceString: 'wyrm', placement: [WORLD_INFO] })], input: 'The Dragon sleeps.', placement: WORLD_INFO },
    { name: 'ASCII digits only', scripts: [script({ findRegex: '/\\d+/g', replaceString: '#' })], input: 'room 42 and ٣٤', placement: AI },
    { name: 'ASCII word characters only', scripts: [script({ findRegex: '/\\w+/g', replaceString: 'w' })], input: 'café niño', placement: AI },
    { name: 'word boundary is ASCII', scripts: [script({ findRegex: '/\\bcaf\\b/g', replaceString: 'X' })], input: 'café caf', placement: AI },
    { name: 'non-boundary', scripts: [script({ findRegex: '/\\Bna/g', replaceString: 'NA' })], input: 'banana nap', placement: AI },
    { name: 'any character class', scripts: [script({ findRegex: '/<[^]*?>/g', replaceString: '' })], input: 'a<b\nc>d<e>', placement: AI },
    { name: 'dot all flag', scripts: [script({ findRegex: '/<think>.*<\\/think>/s', replaceString: '' })], input: '<think>a\nb</think>Answer', placement: AI },
    { name: 'lookbehind', scripts: [script({ findRegex: '/(?<=\\$)\\d+/g', replaceString: 'N' })], input: 'cost $15 or 20', placement: AI },
    { name: 'literal brace', scripts: [script({ findRegex: '/{x}/g', replaceString: 'y' })], input: '{x} and {x}', placement: AI },
    { name: 'quantifier braces', scripts: [script({ findRegex: '/a{2,3}/g', replaceString: 'A' })], input: 'a aa aaaa', placement: AI },
    { name: 'unicode escapes', scripts: [script({ findRegex: '/\\u00e9/g', replaceString: 'e' })], input: 'café', placement: AI },
    { name: 'emoji with u flag', scripts: [script({ findRegex: '/😀+/gu', replaceString: ':)' })], input: 'hi 😀😀 there', placement: AI },
    { name: 'group number beyond captures reads the offset', scripts: [script({ findRegex: '/b(a)/', replaceString: '[$1|$2]' })], input: 'xxba', placement: AI },
    { name: 'group number beyond the offset reads the string', scripts: [script({ findRegex: '/b(a)/', replaceString: '[$3]' })], input: 'xxba', placement: AI },
    { name: 'missing group is empty', scripts: [script({ findRegex: '/(a)|(b)/g', replaceString: '[$1$2]' })], input: 'ab', placement: AI },
    { name: 'dollar ampersand stays literal', scripts: [script({ findRegex: '/a/', replaceString: '$&-$$' })], input: 'a', placement: AI },
    { name: 'invalid flags use the whole input', scripts: [script({ findRegex: '/a/zz', replaceString: 'b' })], input: '/a/zz and a', placement: AI },
    { name: 'invalid regex does nothing', scripts: [script({ findRegex: '/(unclosed/g', replaceString: 'b' })], input: '(unclosed', placement: AI },
    { name: 'case insensitive unicode', scripts: [script({ findRegex: '/ÑANDÚ/gi', replaceString: 'bird' })], input: 'un ñandú', placement: AI },
    { name: 'character override in trim strings', scripts: [script({ findRegex: '/(.+)/', replaceString: '$1', trimStrings: ['{{char}}'] })], input: 'Lumen says hi', placement: AI, options: { characterOverride: 'Lumen' } },
];

const results = cases.map(testCase => {
    const input = { ...testCase, macros: testCase.macros ?? macros, options: testCase.options ?? {} };
    const expected = run(structuredClone(input));
    return { ...input, expected };
});
fs.writeFileSync('ios/Packages/STCore/Tests/STCoreTests/Fixtures/regex-scripts.json', JSON.stringify({ cases: results }, null, 2) + '\n');
console.log(`regex-scripts.json: ${results.length} cases`);
for (const r of results) console.log(`  ${r.name}: ${JSON.stringify(r.input)} -> ${JSON.stringify(r.expected)}`);
