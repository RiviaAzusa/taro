export type RGB = readonly [number, number, number]

function mix(base: RGB, tint: RGB, amount: number): RGB {
  return [
    Math.round(base[0] + (tint[0] - base[0]) * amount),
    Math.round(base[1] + (tint[1] - base[1]) * amount),
    Math.round(base[2] + (tint[2] - base[2]) * amount),
  ]
}

function hex(color: RGB): string {
  return '#' + color.map(value => value.toString(16).padStart(2, '0')).join('')
}

export function diagramPalette(page: RGB, text: RGB, surface: RGB, secondary: RGB, grid: RGB, border: RGB) {
  return {
    canvas: hex(page),
    text: hex(text),
    surface: hex(surface),
    nodeBorder: hex(mix(page, text, 0.32)),
    line: hex(mix(page, text, 0.64)),
    cluster: hex(mix(page, surface, 0.56)),
    clusterBorder: hex(mix(grid, border, 0.4)),
    clusterText: hex(secondary),
    grid: hex(grid),
    categories: [0.12, 0.28, 0.42, 0.19, 0.34, 0.09, 0.39, 0.25, 0.15, 0.31, 0.05, 0.22]
      .map(amount => hex(mix(page, text, amount))),
  }
}

export type DiagramPalette = ReturnType<typeof diagramPalette>

export function readDiagramPalette(element: HTMLElement) {
  // CSS resolves custom properties, semantic colors and light-dark(). The
  // canvas converts the result to opaque sRGB, compositing translucent tokens.
  const probe = document.createElement('span')
  probe.hidden = true
  element.append(probe)
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = 1
  const context = canvas.getContext('2d')!
  const dark = document.documentElement.dataset.mdpColorScheme === 'dark'

  function read(expression: string, background: string): RGB {
    probe.style.color = expression
    context.fillStyle = background
    context.fillRect(0, 0, 1, 1)
    context.fillStyle = getComputedStyle(probe).color
    context.fillRect(0, 0, 1, 1)
    const [r = 0, g = 0, b = 0] = context.getImageData(0, 0, 1, 1).data
    return [r, g, b]
  }

  try {
    const fallback = dark ? '#1c1c1c' : '#ffffff'
    const page = read(`var(--mdp-page-bg, ${fallback})`, fallback)
    const background = hex(page)
    return diagramPalette(
      page,
      read('var(--text, CanvasText)', background),
      read('var(--code-bg, Canvas)', background),
      read('var(--secondary, CanvasText)', background),
      read('var(--grid, CanvasText)', background),
      read('var(--code-border, CanvasText)', background),
    )
  } finally {
    probe.remove()
  }
}
