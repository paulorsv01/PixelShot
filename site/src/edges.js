// The detection of the app, step by step: EdgeDetector.swift and EdgeScanner.swift at their normal level. A gradient is a slope
// and an edge is a jump, so each pixel is compared with the ones right before it. A small jump has to go on to both sides of the
// line, or it is noise.
const step = (gray) => Math.round(10 * gray * gray)
const quarters = (gray) => Math.round(160 * gray * gray)
const SLOPE = step(4.5)
const FAINT = step(5.2)
const FAINT_FROM_GROUND = quarters(5.5)
const CLEAR = step(11)
const CLEAR_FROM_GROUND = quarters(11)
const DRIFT = quarters(12)

// Squared, and with the weights of the eye.
const distance = (a, b) => 3 * (a[0] - b[0]) ** 2 + 6 * (a[1] - b[1]) ** 2 + (a[2] - b[2]) ** 2
// Quarters of a step, so that an average doesn't lose what is less than one.
const inQuarters = (color) => [color[0] << 2, color[1] << 2, color[2] << 2]
const averaged = (a, b) => [(a[0] + b[0] + 1) >> 1, (a[1] + b[1] + 1) >> 1, (a[2] + b[2] + 1) >> 1]
const median = (a, b, c) => Math.max(Math.min(a, b), Math.min(Math.max(a, b), c))
const clamp = (value, limit) => Math.min(Math.max(value, 0), limit - 1)

export class EdgeDetector {
  constructor({ data, width, height }) {
    Object.assign(this, { data, width, height })
  }

  color(x, y) {
    const offset = (y * this.width + x) * 4
    return [this.data[offset], this.data[offset + 1], this.data[offset + 2]]
  }

  hex(x, y) {
    return '#' + this.color(x, y).map((value) => value.toString(16).padStart(2, '0')).join('').toUpperCase()
  }

  isLight(x, y) {
    const [r, g, b] = this.color(x, y)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b > 140
  }

  // The free space around a point, up to the first edge in each direction.
  span(x, y) {
    return {
      left: x - this.steps(x, y, -1, 0, x),
      right: x + this.steps(x, y, 1, 0, this.width - 1 - x) + 1,
      top: y - this.steps(x, y, 0, -1, y),
      bottom: y + this.steps(x, y, 0, 1, this.height - 1 - y) + 1,
    }
  }

  // Shrinks a loose selection to what is in it. Null when nothing stands out.
  object({ left, top, right, bottom }) {
    const area = { left, top, right, bottom }
    const rowIsEmpty = (y, after) => !this.hasEdge(area.left, y, 1, 0, area.right - area.left, 0, after)
    while (top < bottom && rowIsEmpty(top, top > area.top ? 1 : 0)) top++
    while (bottom > top && rowIsEmpty(bottom - 1, bottom < area.bottom ? -1 : 0)) bottom--
    if (top >= bottom) return null

    // With an empty row on each side, a column also shows where something begins that fills all of it.
    const first = Math.max(area.top, top - 1)
    const length = Math.min(area.bottom, bottom + 1) - first
    const columnIsEmpty = (x, after) => !this.hasEdge(x, first, 0, 1, length, after, 0)
    while (left < right && columnIsEmpty(left, left > area.left ? 1 : 0)) left++
    while (right > left && columnIsEmpty(right - 1, right < area.right ? -1 : 0)) right--
    return left < right ? { left, top, right, bottom } : null
  }

  // Whether there is an edge along a line, or between it and the empty one it comes after.
  hasEdge(x, y, dx, dy, length, afterX, afterY) {
    const last = length - 1
    if (afterX || afterY) {
      // Something that fills the whole line has no edge along it.
      for (const place of [0, last >> 1, last]) if (this.isStep(x + dx * place, y + dy * place, afterX, afterY)) return true
    }
    return this.steps(x, y, dx, dy, last) < last
  }

  // Whether one pixel begins something that the one before it isn't part of.
  isStep(x, y, dx, dy) {
    const before = this.color(x - dx, y - dy)
    const jump = distance(this.color(x, y), before)
    if (jump <= SLOPE) return false
    if (jump > CLEAR) return true
    return jump * 16 > FAINT_FROM_GROUND && this.faintEdge(x, y, dx, dy, inQuarters(before)) === null
  }

  // How many pixels after a point belong with it.
  steps(startX, startY, dx, dy, count) {
    const { data } = this
    const stride = (dy * this.width + dx) * 4
    let offset = (startY * this.width + startX) * 4
    let previous = this.color(startX, startY)
    // What the line has been like until here, which follows a slope and forgets where that began.
    let ground = inQuarters(previous)
    let isSettled = true
    for (let done = 0; done < count; done++) {
      offset += stride
      // Most of a screen is one plain color.
      if (isSettled && data[offset] === previous[0] && data[offset + 1] === previous[1] && data[offset + 2] === previous[2]) continue
      const color = [data[offset], data[offset + 1], data[offset + 2]]
      const fine = inQuarters(color)
      const jump = distance(color, previous)
      const away = distance(fine, ground)
      if (jump <= SLOPE) {
        if (away > DRIFT) return done
        ground = averaged(ground, fine)
        isSettled = away === 0
      } else if (away > CLEAR_FROM_GROUND || jump > CLEAR) {
        return done
      } else {
        if (away > FAINT_FROM_GROUND) {
          const noise = this.faintEdge(startX + dx * (done + 1), startY + dy * (done + 1), dx, dy, ground)
          if (!noise) return done
          ground = noise
        }
        isSettled = false
      }
      previous = color
    }
    return Math.max(count, 0)
  }

  // Null when a small jump is an edge. Otherwise it is noise, and this is what the line is like there without it.
  faintEdge(x, y, dx, dy, ground) {
    const isNear = (i, j) => i >= 0 && j >= 0 && i < this.width && j < this.height
    const stands = (color) => distance(inQuarters(color), ground) > FAINT * 16
    const here = this.middle(x, y, dy, dx)
    if (stands(here)) {
      if (distance(here, this.middle(x - dx, y - dy, dy, dx)) > FAINT) return null
      // Smoothed over two pixels, an edge is half as high in each of them.
      if (isNear(x - dx * 2, y - dy * 2) && distance(here, this.middle(x - dx * 2, y - dy * 2, dy, dx)) > FAINT) return null
    }
    // A line of one pixel that is followed along its length has nothing at its sides, but it goes on.
    const own = this.color(x, y)
    const goesOn = (ahead) => {
      if (!isNear(x + dx * ahead, y + dy * ahead)) return false
      const next = this.color(x + dx * ahead, y + dy * ahead)
      return distance(next, own) <= SLOPE && stands(next)
    }
    return stands(own) && goesOn(1) && goesOn(2) ? null : inQuarters(here)
  }

  // The median of a pixel and the ones at its sides. Unlike an average, it leaves out noise without moving an edge.
  middle(x, y, dx, dy) {
    const near = (side) => this.color(clamp(x + dx * side, this.width), clamp(y + dy * side, this.height))
    const [a, b, c] = [near(-1), near(0), near(1)]
    return [0, 1, 2].map((channel) => median(a[channel], b[channel], c[channel]))
  }
}
