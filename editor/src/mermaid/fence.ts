const openingFence = /^( {0,3})(`{3,}|~{3,})[ \t]*mermaid(?=[ \t]|$).*$/i

export function isMermaidFence(raw: string): boolean {
  return openingFence.test(raw.split(/\r\n|\n|\r/, 1)[0] ?? '')
}

export function mermaidFence(raw: string) {
  const [opening = '', ...lines] = raw.split(/\r\n|\n|\r/)
  const match = openingFence.exec(opening)
  if (!match) return null

  const [, indent = '', marker = ''] = match
  const end = new RegExp(`^ {0,3}(${marker[0]}{${marker.length},})[ \\t]*$`)
  const last = lines.at(-1) ?? ''
  const closing = end.test(last) ? lines.pop() : undefined
  const padding = new RegExp(`^ {0,${indent.length}}`)
  const source = lines.map(line => line.replace(padding, '')).join('\n')

  return {
    source,
    replaceSource(next: string) {
      if (next === source) return raw

      const body = next.split('\n')
      const length = body.reduce((size, line) => {
        const run = end.exec(indent + line)?.[1]
        return run ? Math.max(size, run.length + 1) : size
      }, marker.length)
      const fence = marker[0]!.repeat(length)
      return [
        indent + fence + opening.slice(indent.length + marker.length),
        ...body.map(line => indent + line),
        ...(closing === undefined ? [] : [closing.replace(/[`~]+/, run => run.length < length ? fence : run)]),
      ].join(raw.match(/\r\n|\n|\r/)?.[0] ?? '\n')
    },
  }
}
