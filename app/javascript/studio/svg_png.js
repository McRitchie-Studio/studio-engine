// svg_png: the pure half of the svg-png controller (studio/marketing_kit/_kit).
// A logo whose only file is an SVG is drawn to a PNG in the browser, so every
// marketing-kit download is a PNG (Alex McRitchie 2026-12-05: "PNGs are more
// useful"). It imports nothing, so a test loads it from source.

// The PNG's longer side, in pixels: the hub's kit PNGs are 2000 px wide
// (mcritchie-studio lib/marketing_kit/logo_pngs.rb).
export const LONGEST = 2000

const ROOT = /<svg\b[^>]*>/i

function attribute(tag, name) {
  const match = tag.match(new RegExp(`\\s${name}\\s*=\\s*(["'])(.*?)\\1`, "i"))
  return match ? match[2] : null
}

function length(value) {
  const number = parseFloat(value)
  return value && !/%\s*$/.test(value) && number > 0 ? number : null
}

// The SVG's own shape, { width, height }: its viewBox, else its width and
// height. Null when it has neither, as a percentage size is not a shape.
export function svgBox(text) {
  const tag = String(text).match(ROOT)?.[0]
  if (!tag) return null

  const view = (attribute(tag, "viewBox") || "").trim().split(/[\s,]+/).map(Number)
  if (view.length === 4 && view[2] > 0 && view[3] > 0) return { width: view[2], height: view[3] }

  const width = length(attribute(tag, "width"))
  const height = length(attribute(tag, "height"))
  return width && height ? { width, height } : null
}

// The PNG's size: the SVG's shape, its longer side `longest` px. A wide logo
// stays wide, never padded square.
export function pngSize(box, longest = LONGEST) {
  const scale = longest / Math.max(box.width, box.height)
  return {
    width: Math.max(1, Math.round(box.width * scale)),
    height: Math.max(1, Math.round(box.height * scale))
  }
}

// The SVG drawn at `size`: its root's width and height set to the PNG's pixels,
// and a viewBox kept (added from the shape when it had none), so the browser
// draws the vector at that size rather than scaling up a small bitmap.
export function sizedSvg(text, box, size) {
  return String(text).replace(ROOT, (tag) => {
    let out = tag.replace(/\s(width|height)\s*=\s*(["']).*?\2/gi, "")
    if (!attribute(tag, "viewBox")) out = out.replace(/^<svg\b/i, `<svg viewBox="0 0 ${box.width} ${box.height}"`)
    return out.replace(/^<svg\b/i, `<svg width="${size.width}" height="${size.height}"`)
  })
}

// True for a plain primary click: the controller draws the PNG. A modifier or
// middle click (open in a new tab, save the link) is the browser's, as the
// booking link's is (studio/booking.js).
export function plainClick(event) {
  return !(event.defaultPrevented || event.button !== 0 ||
           event.metaKey || event.ctrlKey || event.shiftKey || event.altKey)
}
