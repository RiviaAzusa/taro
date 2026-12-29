import { readFileSync, writeFileSync } from 'node:fs'

const template = readFileSync('src/page.html', 'utf8')
for (const [index, name] of ['index.html', 'en.html'].entries()) {
  const page = template.replace(/\{\{([^|]*?)\|([^}]*?)\}\}/g, (_, zh, en) => index ? en : zh)
  const title = page.match(/<title>(.*?)<\/title>/)[1]
  const description = page.match(/name="description" content="([^"]+)"/)[1]
  const url = page.match(/rel="canonical" href="([^"]+)"/)[1]
  writeFileSync(name, page.replace('</title>', `</title>
    <meta property="og:title" content="${title}">
    <meta property="og:description" content="${description}">
    <meta property="og:url" content="${url}">`))
}
