// The Telegram reader uses the Bookmarks v1 all.json document. Verify the
// same snapshot before extracting just coordinates, topic IDs and names.
// Run with the directory containing the downloaded index.json and all.json.
import { readFileSync, writeFileSync } from 'node:fs'
import { strict as assert } from 'node:assert'
import { createHash } from 'node:crypto'
import { join } from 'node:path'

const load = file => readFileSync(join(process.argv[2], file))
const index = JSON.parse(load('index.json'))
const raw = load('all.json')
assert.equal(createHash('sha256').update(raw).digest('hex'), index.checksum)
const catalog = JSON.parse(raw)
assert.equal(index.schema_version, 1)
assert.equal(catalog.schema_version, 1)
const topics = catalog.topics.map(({ id, name, verses }) => ({ id, name, verses }))
assert.equal(topics.length, index.counts.topics)
assert.equal(new Set(topics.map(t => t.id)).size, topics.length)
assert.equal(topics.reduce((sum, t) => sum + t.verses.length, 0), index.counts.verses)
assert.equal(index.locales.length, index.counts.locales)

// Key the columns by public ID. A reordered API response cannot put the
// wrong translation on a topic. One language row is read at a time in Lua.
const rows = [topics.map(t => t.id)]
for (const code of index.locales) {
  const pack = catalog.locales[code]
  assert.equal(pack.locale, code)
  const names = topics.map(t => pack.topics[t.id] || t.name)
  for (const name of names) assert(name.trim() && !/[\r\n\t]/.test(name))
  rows.push([code, ...names])
}
const save = (name, data) => writeFileSync(new URL('../app/data/' + name, import.meta.url), data + '\n')
save('topic-names.tsv', rows.map(row => row.join('\t')).join('\n'))
save('topics.json', JSON.stringify({index, topics, names: {}}))
