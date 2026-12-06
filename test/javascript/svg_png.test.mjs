// [unit] studio/svg_png: the shape an SVG-only marketing-kit logo is drawn to
// as a PNG, and the SVG sized for that drawing. Loaded from source as a data:
// module, like footer_map.test.mjs.
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"

const source = readFileSync(new URL("../../app/javascript/studio/svg_png.js", import.meta.url), "utf8")
const { LONGEST, svgBox, pngSize, sizedSvg, plainClick } = await import(`data:text/javascript,${encodeURIComponent(source)}`)

test("the module imports nothing", () => {
  assert.doesNotMatch(source, /^\s*import\s/m)
})

test("the shape is the viewBox, else the width and height", () => {
  assert.deepEqual(svgBox('<?xml version="1.0"?><svg xmlns="x" viewBox="139.32 117.32 1314.36 428.36" width="10">'),
                   { width: 1314.36, height: 428.36 })
  assert.deepEqual(svgBox("<svg width='300px' height='100'>"), { width: 300, height: 100 })
  assert.equal(svgBox('<svg width="100%" height="100%">'), null)
  assert.equal(svgBox("<html></html>"), null)
})

test("a wide logo stays wide at its own aspect, and an icon is square", () => {
  assert.equal(LONGEST, 2000)
  assert.deepEqual(pngSize({ width: 2596.82, height: 300 }), { width: 2000, height: 231 })
  assert.deepEqual(pngSize({ width: 978.43, height: 907.06 }), { width: 2000, height: 1854 })
  assert.deepEqual(pngSize({ width: 40, height: 40 }), { width: 2000, height: 2000 })
  assert.deepEqual(pngSize({ width: 100, height: 900 }), { width: 222, height: 2000 })
})

test("the sized SVG draws at the PNG's pixels and keeps a viewBox", () => {
  const kept = sizedSvg('<svg xmlns="x" viewBox="0 0 40 20" width="40" height="20"><rect/></svg>', { width: 40, height: 20 }, { width: 2000, height: 1000 })
  assert.equal(kept, '<svg width="2000" height="1000" xmlns="x" viewBox="0 0 40 20"><rect/></svg>')

  const added = sizedSvg("<svg xmlns='x' width='40' height='20'><g width='3'/></svg>", { width: 40, height: 20 }, { width: 2000, height: 1000 })
  assert.equal(added, `<svg width="2000" height="1000" viewBox="0 0 40 20" xmlns='x'><g width='3'/></svg>`)
})

test("only a plain primary click is drawn; a modifier or middle click is the browser's", () => {
  const click = (over = {}) => ({ button: 0, metaKey: false, ctrlKey: false, shiftKey: false, altKey: false, defaultPrevented: false, ...over })
  assert.equal(plainClick(click()), true)
  for (const over of [{ metaKey: true }, { ctrlKey: true }, { shiftKey: true }, { altKey: true }, { button: 1 }, { defaultPrevented: true }]) {
    assert.equal(plainClick(click(over)), false, JSON.stringify(over))
  }
})

// A logo on another origin (Studio::MarketingKit#locate takes an http(s) URL at
// its word) fails the fetch; the controller's catch then saves the href as is.
test("a failed draw falls back to saving the SVG the href names", () => {
  const controller = readFileSync(new URL("../../app/javascript/studio/controllers/svg_png_controller.js", import.meta.url), "utf8")
  assert.match(controller, /catch \(error\) \{[^}]*save\(href, ""\)/s)
})
