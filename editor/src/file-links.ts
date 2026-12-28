export function linkKind(href: string) {
  if (/^(?:[a-z][\w+.-]*:|\/\/)/i.test(href)) return 'external'
  if (href.includes('#')) return 'local-anchor'
  return /\.(?:md|markdown|mdown|mkd|mkdn|mdwn|mdtxt|mdtext|mdx)(?:\?|$)/i.test(href)
    ? 'local-doc' : 'local-file'
}

export function referenceAtCaret(before: string, after: string) {
  const match = /(?<![!\\])\[([^\[\]\n]*)\]\(([^():\n]*)(\)?)$/.exec(before)
  if (!match || (match[3] && match[2]) || match[2]!.startsWith('//')) return
  return {
    label: match[1]!, query: match[2]!, length: match[0].length,
    extra: !match[3] && after.startsWith(')') ? 1 : 0,
  }
}

export function observeLinks(root: HTMLElement, signal: AbortSignal, check: (paths: string[]) => void) {
  const observer = new MutationObserver(records => {
    const links = new Set<Element>()
    for (const record of records) {
      if (record.type === 'attributes') links.add(record.target as Element)
      for (const node of record.addedNodes) {
        if (!(node instanceof Element)) continue
        if (node.matches('a[href]')) links.add(node)
        node.querySelectorAll('a[href]').forEach(link => links.add(link))
      }
    }
    const paths = new Set<string>()
    for (const link of links) {
      const href = link.getAttribute('href')
      if (!href || !root.contains(link)) continue
      const kind = linkKind(href)
      link.setAttribute('data-link-kind', kind)
      if (kind !== 'external' && !href.startsWith('#')) paths.add(href)
    }
    if (paths.size) check([...paths])
  })
  observer.observe(root, { subtree: true, childList: true, attributeFilter: ['href'] })
  signal.addEventListener('abort', () => observer.disconnect())
}

export function navigationGestures(root: HTMLElement, signal: AbortSignal, navigate: (back: boolean) => void) {
  let distance = 0
  let last = -Infinity
  root.addEventListener('wheel', event => {
    if (event.timeStamp - last > 250) distance = 0
    last = event.timeStamp
    if (event.ctrlKey || Math.abs(event.deltaX) <= Math.abs(event.deltaY)) return
    for (let el = event.target as HTMLElement | null; el; el = el.parentElement) {
      if (el.scrollWidth > el.clientWidth && /auto|scroll/.test(getComputedStyle(el).overflowX)) {
        distance = NaN
        return
      }
    }
    distance += event.deltaX
    if (Math.abs(distance) >= 90) {
      navigate(distance < 0)
      distance = NaN
    }
  }, { passive: true, signal })
}
