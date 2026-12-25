// Regenerate the small fallback for readers unable to fetch the full v1
// manifest. Keep one checksum per book, with chapters in numeric order.
import { createHash } from 'node:crypto'
import { readFileSync, writeFileSync } from 'node:fs'
import { strict as assert } from 'node:assert'

const { schema, algorithm, files } = JSON.parse(readFileSync(process.argv[2], 'utf8'))
assert.equal(schema, 'getbible-hashes-v1')
assert.equal(algorithm, 'sha256')
const titles = new Map()
for (const [path, hash] of Object.entries(files)) {
  assert.match(hash, /^[0-9a-f]{64}$/)
  const parts = /^([a-z0-9_-]+)\/(\d+)\/(\d+)\.json$/.exec(path)
  if (!parts) continue
  const [, id, book, chapter] = parts
  if (!titles.has(id)) titles.set(id, new Map())
  const books = titles.get(id)
  if (!books.has(book)) books.set(book, [])
  books.get(book)[Number(chapter)] = hash
}
assert(titles.size)
const snapshot = Object.create(null)
for (const [id, books] of titles) {
  const row = { module: files[id + '.json'], books: files[id + '/books.json'] }
  assert(row.module && row.books)
  for (const [book, chapters] of books) {
    assert(files[id + '/' + book + '.json'])
    row[book] = createHash('sha256').update(chapters.join('')).digest('hex')
  }
  snapshot[id] = row
}
const data = JSON.stringify(snapshot) + '\n'
assert(data.length <= 131072)
writeFileSync(new URL('../app/data/commentary-checksums.json', import.meta.url), data)
console.log(titles.size, 'commentaries,', data.length, 'bytes')
