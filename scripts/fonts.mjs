// Build a tiny, offline index for the exact font files in a Git revision.
// The bytes and their licences stay in fonts/, outside the Studio archive.
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {createHash} from 'node:crypto'
import {readFileSync, writeFileSync} from 'node:fs'
import {fileURLToPath} from 'node:url'

const root = fileURLToPath(new URL('../',import.meta.url))
const git = (...args) => execFileSync('git',args,{cwd:root,maxBuffer:64*1024*1024})
const out = root + 'app/data/fonts.json'
const check = process.argv.includes('--check')
const ref = process.argv.slice(2).find(arg => arg !== '--check')
// CI has a shallow checkout. Validate the working files against the URLs
// already in the index, without repinning them after unrelated commits.
const local = check && !ref
const revision = local
    ? JSON.parse(readFileSync(out))[0].url.split('/')[5]
    : git('rev-parse','--verify','--end-of-options',(ref || 'HEAD') + '^{commit}').toString().trim()
assert.match(revision,/^[a-f0-9]{40}$/)
const source = path => local ? readFileSync(root+'fonts/'+path) : git('show',revision+':fonts/'+path)
const assignments = JSON.parse(source('languages.json'))
const enabled = new Set(Object.values(JSON.parse(readFileSync(root + 'app/data/languages.json'))))
const assigned = new Set()
const names = new Set()
const sha = bytes => createHash('sha256').update(bytes).digest()
const fonts = []
for (const [path,languages] of Object.entries(assignments)) {
    assert(path.split('/').every(part => /^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(part)),path)
    const name = path.split('/').at(-1)
    assert(name.endsWith('.ttf') && name.length <= 110 && !names.has(name.toLowerCase()),name)
    names.add(name.toLowerCase())
    assert(Array.isArray(languages) && languages.length,name)
    for (const lang of languages) {
        assert(enabled.has(lang) && !assigned.has(lang),'Unknown or repeated language ' + lang)
        assigned.add(lang)
    }
    const data = source(path)
    assert(data.readUInt32BE(0) === 0x00010000 && data.length >= 12,'Expected TrueType ' + name)
    const blocks = []
    for (let at=0; at<data.length; at+=65536) blocks.push(sha(data.subarray(at,at+65536)))
    const url = 'https://raw.githubusercontent.com/getbible/xtapp/' + revision + '/fonts/' + path
    assert(url.length <= 1024)
    fonts.push({name,languages,url,bytes:data.length,checksum:sha(Buffer.concat(blocks)).toString('hex')})
    console.log(name, data.length, sha(data).toString('hex'))
}
assert(fonts.length,'No font files were assigned')
const json = JSON.stringify(fonts,null,2) + '\n'
// Builds without a font catalogue need no shared-folder access.
const manifestPath = root + 'app/manifest.json'
const manifest = JSON.parse(readFileSync(manifestPath))
if (!manifest.permissions.includes('folders')) manifest.permissions.push('folders')
const entry = manifest.data_files.find(file => file.name === 'fonts.json')
if (!entry) manifest.data_files.push({name:'fonts.json',format:'json',max_bytes:32768})
assert(Buffer.byteLength(json) <= (entry?.max_bytes || 32768),'Font index exceeds package limit')
if (check) {
    assert.deepEqual(JSON.parse(readFileSync(manifestPath)),manifest,'Stale manifest')
    assert.equal(readFileSync(out,'utf8'),json,'Stale font index')
} else {
    writeFileSync(out,json)
    writeFileSync(manifestPath,JSON.stringify(manifest,null,2) + '\n')
}
