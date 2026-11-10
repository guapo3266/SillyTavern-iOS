// Extracts input/expected pairs from SillyTavern's macro engine e2e tests.
//
//   node ios/Tools/golden/macro-cases.mjs
//
// tests/frontend/MacroEngine.e2e.js runs in a browser through Playwright. Here its
// test bodies run against a fake `page`: every call to the file's own
// evaluateWithEngine / evaluateWithEngineAndVariables helpers returns a marker
// instead of evaluating, and every expectation on a marker is recorded. Expected
// values computed in the test body (e.g. reversed strings) come out exact. Tests
// that need the browser for anything else are skipped and counted.

import fs from 'node:fs';
import path from 'node:path';

const source = fs.readFileSync('tests/frontend/MacroEngine.e2e.js', 'utf8')
    .split('\n')
    .filter(line => !/^import /.test(line))
    .join('\n');

class Marker {
    constructor(input, variables) {
        this.input = input;
        this.variables = variables;
    }
}
class SkipTest extends Error {}

const cases = [];
const skipped = [];
const registered = [];
let currentName = '';
const describeStack = [];

const fakePage = {
    async evaluate(fn, arg) {
        const text = fn.toString();
        const isPlainEngine = text.includes('MacroEnvBuilder.buildFromRawEnv(rawEnv)')
            && text.includes("name1Override: 'User'") && !text.includes('registerMacro')
            && !text.includes('dynamicMacros') && !text.includes('addPreProcessor') && !text.includes('addPostProcessor');
        if (isPlainEngine && typeof arg === 'string') {
            return new Marker(arg, null);
        }
        if (isPlainEngine && arg && typeof arg === 'object' && 'variables' in arg) {
            return new Marker(arg.input, arg.variables);
        }
        throw new SkipTest('needs the browser');
    },
    on() {},
    off() {},
};

function record(marker, kind, expected) {
    if (expected instanceof Marker) {
        // Comparing two evaluations with each other (stability checks); there is no
        // literal expected value to record.
        return;
    }
    cases.push({
        name: currentName,
        input: marker.input,
        variables: marker.variables,
        kind,
        expected: expected instanceof RegExp ? { source: expected.source, flags: expected.flags } : expected,
    });
}

function expect(actual) {
    const make = (negated) => {
        const kindOf = (name) => (negated ? `not.${name}` : name);
        const api = {
            toBe(expected) { if (actual instanceof Marker) record(actual, kindOf('toBe'), expected); },
            toEqual(expected) { if (actual instanceof Marker) record(actual, kindOf('toBe'), expected); },
            toMatch(expected) { if (actual instanceof Marker) record(actual, kindOf('toMatch'), expected); },
            toContain(expected) { if (actual instanceof Marker) record(actual, kindOf('toContain'), expected); },
            toBeTruthy() {}, toBeFalsy() {}, toBeGreaterThan() {}, toBeLessThan() {}, toBeGreaterThanOrEqual() {},
            toBeLessThanOrEqual() {}, toHaveLength() {}, toBeDefined() {}, toBeUndefined() {}, toBeNull() {},
            toBeCloseTo() {},
        };
        return api;
    };
    const api = make(false);
    api.not = make(true);
    return api;
}

const test = (name, fn) => registered.push({ name: [...describeStack, name].join(' › '), fn });
test.describe = (name, fn) => {
    describeStack.push(name);
    fn();
    describeStack.pop();
};
test.beforeEach = () => {};
test.afterEach = () => {};
test.skip = () => {};
test.describe.serial = test.describe;
const testSetup = { awaitST: () => {} };

const run = new Function('test', 'expect', 'testSetup', source);
run(test, expect, testSetup);

for (const { name, fn } of registered) {
    currentName = name;
    const before = cases.length;
    try {
        await fn({ page: fakePage });
    } catch (error) {
        if (!(error instanceof SkipTest)) {
            // Assertions on computed values (Number(output) etc.) fail on markers; keep what was recorded.
        }
        if (cases.length === before) {
            skipped.push(name);
        }
    }
}

const outFile = 'ios/Packages/STCore/Tests/STCoreTests/Fixtures/macro-engine-cases.json';
fs.mkdirSync(path.dirname(outFile), { recursive: true });
fs.writeFileSync(outFile, JSON.stringify({
    generatedFrom: 'ios/Tools/golden/macro-cases.mjs (tests/frontend/MacroEngine.e2e.js)',
    env: { user: 'User', char: 'Character' },
    cases,
    skippedTests: skipped,
}, null, 2) + '\n');
console.log(`${registered.length} tests, ${cases.length} recorded expectations, ${skipped.length} tests skipped`);
