export interface MermaidRenderer {
  render(source: string, origin: HTMLElement, signal: AbortSignal): Promise<string>
}

declare global {
  interface Window {
    __taroMermaid?: MermaidRenderer
  }
}

let pending: Promise<MermaidRenderer> | undefined

export function loadMermaid(): Promise<MermaidRenderer> {
  if (window.__taroMermaid) return Promise.resolve(window.__taroMermaid)
  if (import.meta.env.DEV && import.meta.env.MODE === 'development') {
    return import('./render.ts').then(() => window.__taroMermaid!)
  }

  pending ??= new Promise<MermaidRenderer>((resolve, reject) => {
    const script = document.createElement('script')
    // The document's <base> can point at its local Markdown asset directory.
    script.src = new URL('./mermaid.js', window.location.href).href
    const failed = () => {
      script.remove()
      reject(new Error('Mermaid renderer failed to load'))
    }
    script.onload = () => {
      script.remove()
      if (window.__taroMermaid) resolve(window.__taroMermaid)
      else failed()
    }
    script.onerror = failed
    document.head.append(script)
  }).finally(() => {
    pending = undefined
  })
  return pending
}
