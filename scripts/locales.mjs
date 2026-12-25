// Offline import from a getbible/app checkout. Source snapshot used initially:
// b1ed703375643c84dcdf840401a75d9cbc55f078. Upstream translations are machine
// assisted. The additional XTApp labels are AI assisted and await human review.
// Rebuild: node scripts/locales.mjs ../app   (append --check to compare only)
import assert from 'node:assert/strict'
import {readFileSync, writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {fileURLToPath} from 'node:url'

const script = fileURLToPath(new URL('.', import.meta.url))
const flutter = resolve(process.argv[2] || '../app')
const read = (name) => readFileSync(name, 'utf8')
const local = (file) => read(resolve(script, file))
const source = (file) => JSON.parse(read(resolve(flutter, file)))
const keys = JSON.parse(local('ui-keys.json'))
assert.equal(new Set(keys).size, keys.length, 'Duplicate UI label')

// The web packs use positions. Verify their key order against the upstream
// contract before matching any translations. The native packs use named keys.
const dart = read(resolve(flutter, 'lib/core/web_ui_catalog.dart'))
const block = dart.match(/webUiMessages\s*=\s*<String, String>(\{[\s\S]*?\n\});/)
assert(block, 'Cannot read the web catalogue')
const web = JSON.parse(block[1].replace(/,\s*}$/, '}'))
assert.deepEqual(Object.keys(web), source('test/fixtures/ui_locale_contract.json').messageKeys)
const native = source('assets/native_locales/en.json')
const {locales} = source('assets/native_locales/provenance.json')
const extra = new Map()
for (const filename of ['locales.tsv', 'locales.asia.tsv']) {
    const [header, ...rows] = local(filename).trimEnd().split(/\r?\n/)
    const labels = header.split('\t').slice(1)
    assert.equal(labels.length, new Set(labels).size)
    for (const label of labels) assert(keys.includes(label), 'Unknown label ' + label)
    for (const row of rows) {
        const [target, ...values] = row.split('\t')
        assert(!extra.has(target), 'Duplicate target ' + target)
        assert.equal(values.length, labels.length, target)
        extra.set(target, Object.fromEntries(labels.map((key, i) => [key, values[i]])))
    }
}
const corrections = JSON.parse(local('locales.corrections.json'))
const placeholders = (text) => (text.match(/\{[^}]*\}/g) || []).sort()
const packs = new Map()
for (const code of source('assets/locales/index.json')) {
    const {target} = locales[code]
    if (target === 'en') continue // English is built in, including the 16 deliberate fallbacks.
    assert(extra.has(target), 'Missing XTApp translations for ' + target)
    const positional = source('assets/locales/' + code + '.json')
    const named = source('assets/native_locales/' + code + '.json')
    assert.equal(positional.length, Object.keys(web).length, code)
    const messages = new Map(Object.entries(native).map(([id, key]) => [key, named[id]]))
    Object.values(web).forEach((key, i) => messages.set(key, positional[i]))
    const pack = {}
    for (const key of keys) {
        const value = corrections[target]?.[key] ?? extra.get(target)[key] ?? messages.get(key)
        const context = code + ' / ' + key
        assert(typeof value === 'string' && value.trim(), context)
        assert.deepEqual(placeholders(value), placeholders(key), context)
        pack[key] = value.trim()
    }
    packs.set(code, JSON.stringify(pack) + '\n')
}
assert.equal(packs.size, 52)
for (const [code, text] of packs) {
    const file = resolve(script, '../app/data/ui-' + code + '.json')
    if (process.argv.includes('--check')) assert.equal(read(file), text, 'Stale pack ' + file)
    else writeFileSync(file, text)
}
console.log(packs.size + ' translated UI packs × ' + keys.length + ' labels')
