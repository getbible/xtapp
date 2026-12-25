#!/usr/bin/env node
// The official local XTApp MCP uses the author's signed-in Studio tab.
import { execFileSync, spawn } from 'node:child_process'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { join, parse, resolve, sep } from 'node:path'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'

const projectDir = fileURLToPath(new URL('../app', import.meta.url))
const mode = process.argv[2] ?? 'x4_pro'

function pluginDir() {
  if (process.env.XTAPP_MCP_DIR) return resolve(process.env.XTAPP_MCP_DIR)
  try {
    const info = JSON.parse(execFileSync('codex', ['mcp', 'get', 'xtapp_studio', '--json'], {
      encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], timeout: 15000,
    }))
    if (info.enabled && info.transport?.type === 'stdio' && info.transport.cwd) {
      return info.transport.cwd
    }
  } catch {
    // Keep host configuration and CLI diagnostics out of preview output.
  }
  throw new Error('Enable xtapp_studio in Codex or set XTAPP_MCP_DIR to the installed plugin folder.')
}

async function callStudio(cwd, name, args = {}) {
  const bundle = join(cwd, 'mcp', 'server.bundle.mjs')
  if (!existsSync(bundle)) throw new Error('The plugin folder must contain mcp/server.bundle.mjs.')
  const child = spawn(process.execPath, [bundle], { cwd, stdio: ['pipe', 'pipe', 'ignore'] })
  const lines = createInterface({ input: child.stdout })
  const timeout = setTimeout(() => child.kill(), 90000)
  child.on('error', () => lines.close())
  child.stdin.on('error', () => lines.close())
  function send(method, params, id) {
    child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n')
  }

  try {
    send('initialize', {
      protocolVersion: '2025-06-18', capabilities: {},
      clientInfo: { name: 'getBible', version: '1' },
    }, 1)
    for await (const line of lines) {
      let message
      try { message = JSON.parse(line) } catch { throw new Error('Invalid MCP response.') }
      if (message.error || message.result?.isError) {
        throw new Error('XTApp MCP rejected the request. Check the plugin version and app source.')
      }
      if (message.id === 1) {
        send('notifications/initialized', {})
        send('tools/call', { name, arguments: { projectDir, ...args } }, 2)
      } else if (message.id === 2) {
        return message.result?.structuredContent
      }
    }
    throw new Error('The XTApp MCP stopped or timed out before reporting preview status.')
  } finally {
    clearTimeout(timeout)
    lines.close()
    child.stdin.end()
    child.kill()
  }
}

async function preview(cwd, device) {
  const result = await callStudio(cwd, 'run_xtapp_preview', { device })
  if (result?.userStatus === 'error') {
    throw new Error('Studio failed to start the app. Inspect the Problems panel in the preview tab.')
  }
  if (result?.userStatus !== 'running' || ['not_connected', 'queued_timeout'].includes(result.status)) {
    if (typeof result?.previewUrl === 'string' && /^https:\/\/\S+$/.test(result.previewUrl)) {
      console.error('Open this private preview link. Sign in if prompted and return to the same URL.')
      console.error(result.previewUrl)
    }
    throw new Error('Preview is not running. Keep the signed-in Studio tab open and rerun this command.')
  }
  if (result.displayName !== 'getBible' || (result.device && result.device !== device)) {
    throw new Error('Studio reported a different app or device. Check the active preview.')
  }
  if (result.dropped?.length || result.warnings?.some(w => /skipped|truncated/i.test(w))) {
    throw new Error('Studio skipped source files or assets. Check the Studio project before continuing.')
  }
  console.log(`getBible is running on ${device} in Studio.`)
}

// The official pull compares source hashes and the original or converted
// image hashes. It never replaces a differing local file in this mode.
async function compare(cwd, selection) {
  const result = await callStudio(cwd, 'pull_xtapp_studio_source', { ...selection, overwrite: false })
  if (result?.status !== 'pulled' || result.errors?.length) {
    throw new Error('Could not verify the linked Studio project. Keep its signed-in preview open.')
  }
  const { missing, skipped, written } = result
  if (missing.length) console.error('Missing in Studio:', missing.join(', '))
  if (skipped.length) console.error('Different in Studio:', skipped.join(', '))
  if (written.length) console.error('New files imported from Studio:', written.join(', '))
  if (missing.length || skipped.length || written.length) {
    throw new Error('Review the differences and reconcile the project before continuing.')
  }
}

async function verify(cwd) {
  const paths = [], keys = []
  for (const file of readdirSync(projectDir, { recursive: true })) {
    const path = file.split(sep).join('/')
    if (/^assets\/[^/]+\.(png|xic)$/i.test(path)) keys.push(parse(path).name)
    else if (/\.lua$|^manifest\.json$|^(data|lang|widgets)\/.*\.(json|tsv|txt)$/.test(path)) paths.push(path)
  }
  // An explicit list detects missing entries. A second pass over the
  // Studio catalogue catches files and images added in the browser.
  await compare(cwd, { paths, keys })
  await compare(cwd)
  console.log(`Verified ${paths.length} source files and ${keys.length} images against the Studio project.`)
}

// Store artwork lives outside the device bundle. Validate both files before
// replacing either draft image. A normal preview never updates the listing.
async function uploadArtwork(cwd) {
  const artwork = [['icon', 512, 512], ['cover', 1200, 675]].map(([kind, width, height]) => {
    const sourcePath = resolve(projectDir, '../store', `getbible-store-${kind}.png`)
    const png = readFileSync(sourcePath)
    if (png.length < 33 || png.length > 4 * 1024 * 1024 ||
        png.toString('hex', 0, 8) !== '89504e470d0a1a0a' ||
        png.readUInt32BE(16) !== width || png.readUInt32BE(20) !== height) {
      throw new Error(`Expected a ${width}×${height} PNG up to 4 MiB for the store ${kind}.`)
    }
    return { action: 'upload', kind, sourcePath }
  })
  const draft = await callStudio(cwd, 'xtapp_store_listing', { action: 'get' })
  if (draft?.action !== 'store_get') throw new Error('Could not open the linked store listing.')
  for (const item of artwork) {
    const result = await callStudio(cwd, 'xtapp_store_media', item)
    if (result?.action !== 'media_upload') throw new Error(`Unconfirmed store ${item.kind} upload.`)
    console.log(`Uploaded the store ${item.kind} to the draft.`)
  }
}

try {
  if (process.env.CI || process.env.GITHUB_ACTIONS) {
    throw new Error('Run this preview locally. Studio session URLs must stay out of CI logs.')
  }
  if (process.argv.length > 3 || !['--check', '--store-media', 'x4_pro', 'x4_classic', 'x4_neo', 'x6'].includes(mode)) {
    throw new Error('Usage: node scripts/studio.mjs [--check|--store-media|x4_pro|x4_classic|x4_neo|x6]')
  }
  const cwd = pluginDir()
  if (!mode.startsWith('--')) await preview(cwd, mode)
  await verify(cwd)
  if (mode === '--store-media') await uploadArtwork(cwd)
} catch (error) {
  console.error(error.message)
  process.exitCode = 1
}
