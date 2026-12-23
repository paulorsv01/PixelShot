import { EdgeDetector } from './edges.js'

// The ruler of the app over a picture of a frozen screen. It reads the pixels like the app does: rays leave the pointer
// until something else begins, and a loose drag shrinks to what is in it.
const WIDTH = 2560
const HEIGHT = 1600
const SCALE = 2
// Where the window is in the picture. It has a copy without compression losses, so its edges are exact.
const WINDOW = { x: 500, y: 240 }
const BAR = { x: 540, y: 1270, right: 2080, bottom: 1530 }

// What the app itself measured on this screen.
const HELD = [
  { type: 'distance', from: [1400, 542], to: [1400, 646] },
  { type: 'distance', from: [1727, 1046], to: [1743, 1046] },
  { type: 'bounds', rect: [1743, 1015, 257, 56] },
]

const points = (pixels) => String(pixels / SCALE)
const percent = (value, total) => `${(value / total) * 100}%`

const load = (src) => new Promise((resolve, reject) => {
  const image = new Image()
  image.onload = () => resolve(image)
  image.onerror = reject
  image.src = src
})

async function read(stage) {
  const appearance = matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'
  const [screen, window] = await Promise.all([load(stage.dataset[`${appearance}Screen`]), load(stage.dataset[`${appearance}Window`])])
  const canvas = new OffscreenCanvas(WIDTH, HEIGHT)
  const context = canvas.getContext('2d', { willReadFrequently: true })
  context.drawImage(screen, 0, 0)
  context.drawImage(window, WINDOW.x, WINDOW.y)
  return new EdgeDetector(context.getImageData(0, 0, WIDTH, HEIGHT))
}

function line(from, to, faint) {
  const element = document.createElement('i')
  const across = from[1] === to[1]
  element.dataset.axis = across ? 'x' : 'y'
  if (faint) element.dataset.faint = ''
  element.style.left = percent(from[0], WIDTH)
  element.style.top = percent(from[1], HEIGHT)
  element.style[across ? 'width' : 'height'] = across ? percent(to[0] - from[0], WIDTH) : percent(to[1] - from[1], HEIGHT)
  return element
}

function pill(text, x, y, place) {
  const element = document.createElement('b')
  element.dataset.place = place
  element.textContent = text
  element.style.left = percent(x, WIDTH)
  element.style.top = percent(y, HEIGHT)
  return element
}

function draw(measure) {
  const group = document.createElement('div')
  group.className = 'measure'
  if (measure.light) group.dataset.light = ''
  if (measure.type === 'distance') {
    const { from, to } = measure
    const across = from[1] === to[1]
    group.append(line(from, to), pill(`${points(across ? to[0] - from[0] : to[1] - from[1])} pt`, (from[0] + to[0]) / 2, (from[1] + to[1]) / 2, across ? 'above' : 'right'))
  } else {
    const [x, y, width, height] = measure.rect
    const box = document.createElement('s')
    Object.assign(box.style, { left: percent(x, WIDTH), top: percent(y, HEIGHT), width: percent(width, WIDTH), height: percent(height, HEIGHT) })
    group.append(box)
    if (measure.type === 'bounds') group.append(pill(`${points(width)} × ${points(height)} pt`, x + width / 2, y + height, 'below'))
  }
  return group
}

export function measureStage(stage) {
  const held = stage.querySelector('[data-held]')
  const live = stage.querySelector('[data-live]')
  const appearance = matchMedia('(prefers-color-scheme: dark)')
  let detector
  let start
  let last

  // The app takes a deeper shade over light content, and in this window everything is light or everything is dark.
  const drawHeld = () => held.replaceChildren(...HELD.map((measure) => draw({ ...measure, light: !appearance.matches })))
  drawHeld()
  appearance.addEventListener('change', () => { detector = undefined; drawHeld() })

  const ready = () => (detector ??= read(stage).then((value) => (detector = value), () => (detector = undefined)))
  const at = (event) => {
    const box = stage.getBoundingClientRect()
    const clamp = (value, limit) => Math.max(0, Math.min(limit - 1, Math.floor(value)))
    return [clamp(((event.clientX - box.left) / box.width) * WIDTH, WIDTH), clamp(((event.clientY - box.top) / box.height) * HEIGHT, HEIGHT)]
  }
  const overBar = ([x, y]) => x > BAR.x && x < BAR.right && y > BAR.y && y < BAR.bottom
  const selection = (a, b) => ({ left: Math.min(a[0], b[0]), top: Math.min(a[1], b[1]), right: Math.max(a[0], b[0]) + 1, bottom: Math.max(a[1], b[1]) + 1 })
  const isDrag = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]) > 12

  function show(point) {
    last = undefined
    if (!(detector instanceof EdgeDetector)) return
    if (start && isDrag(start, point)) {
      const { left, top, right, bottom } = selection(start, point)
      live.replaceChildren(draw({ type: 'area', rect: [left, top, right - left, bottom - top], light: detector.isLight(...start) }))
      return
    }
    if (overBar(point)) return live.replaceChildren()
    last = point
    const [x, y] = point
    const span = detector.span(x, y)
    const width = span.right - span.left
    const height = span.bottom - span.top
    const group = document.createElement('div')
    group.className = 'measure'
    if (detector.isLight(x, y)) group.dataset.light = ''
    const label = pill(`${points(width)} × ${points(height)} pt`, x, y, x > WIDTH * 0.8 ? 'pointer-left' : 'pointer')
    const swatch = document.createElement('u')
    swatch.style.background = detector.hex(x, y)
    label.append(swatch, detector.hex(x, y))
    group.append(line([span.left, y], [span.right, y], width > height), line([x, span.top], [x, span.bottom], height >= width), label)
    live.replaceChildren(group)
  }

  function keep(point, other) {
    const [x, y] = point
    const span = detector.span(x, y)
    const across = (span.right - span.left <= span.bottom - span.top) !== other
    held.append(draw({ type: 'distance', from: across ? [span.left, y] : [x, span.top], to: across ? [span.right, y] : [x, span.bottom], light: detector.isLight(x, y) }))
  }

  stage.addEventListener('pointerenter', (event) => { if (event.pointerType !== 'touch') { stage.dataset.measuring = ''; ready() } })
  stage.addEventListener('pointerleave', () => { if (!start) { delete stage.dataset.measuring; last = undefined; live.replaceChildren() } })
  stage.addEventListener('pointermove', async (event) => {
    if (event.pointerType === 'touch') return
    const point = at(event)
    if (!(detector instanceof EdgeDetector)) await ready()
    show(point)
  })
  stage.addEventListener('pointerdown', (event) => {
    if (event.pointerType === 'touch' || event.button !== 0 || overBar(at(event))) return
    event.preventDefault()
    stage.setPointerCapture(event.pointerId)
    start = at(event)
  })
  stage.addEventListener('pointerup', async (event) => {
    const point = at(event)
    // A tap on a phone keeps the gap under it, and a swipe goes on scrolling the page.
    if (event.pointerType === 'touch') {
      await ready()
      if (detector instanceof EdgeDetector && !overBar(point)) keep(point, false)
      return
    }
    if (!start || !(detector instanceof EdgeDetector)) return (start = undefined)
    if (isDrag(start, point)) {
      const found = detector.object(selection(start, point))
      if (found) held.append(draw({ type: 'bounds', rect: [found.left, found.top, found.right - found.left, found.bottom - found.top], light: detector.isLight(...start) }))
    } else {
      keep(point, event.shiftKey)
    }
    start = undefined
    show(point)
  })
  stage.addEventListener('pointercancel', () => { start = undefined; live.replaceChildren() })
  addEventListener('keydown', async (event) => {
    if (!('measuring' in stage.dataset)) return
    if (event.key === 'Escape') held.replaceChildren()
    if (event.key.toLowerCase() === 'c' && last && !event.metaKey && !event.ctrlKey) {
      await navigator.clipboard.writeText(detector.hex(...last))
      live.querySelector('b')?.replaceChildren('Copied')
    }
  })
}
