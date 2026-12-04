import { readFileSync, statSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const bundlePath = process.argv[2]
const entryPath = join(bundlePath, 'index.html')
const entryURL = pathToFileURL(entryPath)
const bundleURL = new URL('.', entryURL)
const entry = readFileSync(entryPath, 'utf8')
const assets = new Set([new URL('mermaid.js', bundleURL).href])

// Vite emits script and link assets as standalone tags in index.html.
for (const tag of entry.replace(/<!--[\s\S]*?-->/g, '').matchAll(/<(script|link)\b((?:[^>"']|"[^"]*"|'[^']*')*)>/gi)) {
    const attributes = new Map()
    for (const [, name, doubleQuoted, singleQuoted, unquoted] of tag[2].matchAll(
        /([^\s=]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/g,
    )) {
        attributes.set(name.toLowerCase(), doubleQuoted ?? singleQuoted ?? unquoted)
    }

    const rel = (attributes.get('rel') ?? '').toLowerCase().split(/\s+/)
    const as = attributes.get('as')?.toLowerCase()
    const isAssetLink = rel.includes('stylesheet') || rel.includes('modulepreload')
        || (rel.includes('preload') && (as === 'script' || as === 'style'))
    let reference
    if (tag[1].toLowerCase() === 'script') {
        reference = attributes.get('src')
    } else if (isAssetLink) {
        reference = attributes.get('href')
    }
    if (!reference || reference.startsWith('//')) continue
    const asset = new URL(reference, entryURL)
    if (asset.protocol === 'file:') {
        asset.search = ''
        asset.hash = ''
        assets.add(asset.href)
    }
}

for (const reference of assets) {
    if (!reference.startsWith(bundleURL.href) || !statSync(fileURLToPath(reference), { throwIfNoEntry: false })?.isFile()) {
        console.error(`error: EditorBundle asset missing or outside the bundle: ${reference}`)
        process.exitCode = 1
    }
}
