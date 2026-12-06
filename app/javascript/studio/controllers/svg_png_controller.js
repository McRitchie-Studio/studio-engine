// svg-png: a marketing-kit download whose only file is an SVG saves a PNG
// (studio/marketing_kit/_kit, Studio::MarketingKit#tile). It sits on the link:
//
//   <a href="/brand/navbar-light.svg" download data-studio-controller="svg-png"
//      data-svg-png-name-value="navbar-light.png"
//      data-studio-action="click->svg-png#download">Download Light</a>
//
// The click fetches the SVG, draws it on a canvas at its own shape (the longer
// side LONGEST px, transparent), and saves the PNG under `name`. When any step
// fails (an SVG on another origin the fetch may not read, say) it saves the SVG
// the href names, as the link does with no script. A modifier click is the
// browser's.
import { Controller } from "@hotwired/stimulus"
import { svgBox, pngSize, sizedSvg, plainClick } from "studio/svg_png"

function save(href, name) {
  const link = document.createElement("a")
  link.href = href
  link.download = name || ""
  document.body.appendChild(link)
  link.click()
  link.remove()
}

async function drawPng(href) {
  const response = await fetch(href, { credentials: "same-origin" })
  if (!response.ok) throw new Error(`${href}: ${response.status}`)

  const text = await response.text()
  const box = svgBox(text)
  if (!box) throw new Error(`${href}: no viewBox or size`)

  const size = pngSize(box)
  const url = URL.createObjectURL(new Blob([sizedSvg(text, box, size)], { type: "image/svg+xml" }))
  try {
    const image = new Image()
    image.src = url
    await image.decode()

    const canvas = document.createElement("canvas")
    canvas.width = size.width
    canvas.height = size.height
    canvas.getContext("2d").drawImage(image, 0, 0, size.width, size.height)
    const png = await new Promise((resolve) => canvas.toBlob(resolve, "image/png"))
    if (!png) throw new Error(`${href}: the canvas drew nothing`)
    return png
  } finally {
    URL.revokeObjectURL(url)
  }
}

export default class extends Controller {
  static values = { name: String }

  async download(event) {
    if (!plainClick(event)) return

    event.preventDefault()
    if (this.busy) return

    this.busy = true
    const href = this.element.href
    try {
      const url = URL.createObjectURL(await drawPng(href))
      save(url, this.nameValue)
      setTimeout(() => URL.revokeObjectURL(url), 1000)
    } catch (error) {
      console.warn("svg-png: saving the SVG instead", error)
      save(href, "")
    } finally {
      this.busy = false
    }
  }
}
