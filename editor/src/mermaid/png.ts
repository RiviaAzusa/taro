import { readDiagramPalette } from './theme.ts'

export function diagramSVG(diagram: SVGSVGElement) {
  const { width: viewWidth, height: viewHeight } = diagram.viewBox.baseVal
  const width = Math.ceil(viewWidth || diagram.width.baseVal.value)
  const height = Math.ceil(viewHeight || diagram.height.baseVal.value)
  const copy = diagram.cloneNode(true) as SVGSVGElement
  copy.style.removeProperty('width')
  copy.style.removeProperty('height')
  copy.style.removeProperty('max-width')
  copy.setAttribute('width', String(width))
  copy.setAttribute('height', String(height))
  return { copy, width, height }
}

export async function diagramPNG(diagram: SVGSVGElement, origin: HTMLElement): Promise<Blob> {
  const { copy, width, height } = diagramSVG(diagram)
  const padding = 12
  const scale = 2
  const canvas = document.createElement('canvas')
  canvas.width = (width + 2 * padding) * scale
  canvas.height = (height + 2 * padding) * scale
  const context = canvas.getContext('2d')
  if (!context || width <= 0 || height <= 0) throw new Error('Diagram has no renderable size')
  context.fillStyle = readDiagramPalette(origin).canvas
  context.fillRect(0, 0, canvas.width, canvas.height)

  const source = new XMLSerializer().serializeToString(copy)
  const url = URL.createObjectURL(new Blob([source], { type: 'image/svg+xml;charset=utf-8' }))
  try {
    const image = new Image()
    image.src = url
    await image.decode()
    context.drawImage(image, padding * scale, padding * scale, width * scale, height * scale)
    return await new Promise((resolve, reject) => {
      canvas.toBlob(blob => blob ? resolve(blob) : reject(new Error('PNG encoding failed')), 'image/png')
    })
  } finally {
    URL.revokeObjectURL(url)
  }
}
