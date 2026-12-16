import bwipjs from "../../vendor/bwip-js"

// Saves one serial's label (the drawer preview) as SVG, PNG or PDF.
// The SVG is the source; PNG rasterises it, PDF wraps a JPEG of it in a
// single-page document sized to the label (50 x 25 mm at 4:2 proportions).
const FONT = "Arial, Helvetica, sans-serif"
const WIDTH = 400
const HEIGHT = 200
const SCALE = 4

function esc(value) {
  return String(value ?? "")
    .replace(/[\x00-\x08\x0B\x0C\x0E-\x1F]/g, "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
}

function buildSvg(d, bw) {
  const barcode = bw.toSVG({bcid: "gs1datamatrix", text: d.gs1Text, parse: true, scale: 4})
  const inner = barcode.replace(/^[\s\S]*?<svg[^>]*>/, "").replace(/<\/svg>\s*$/, "")
  const viewBox = barcode.match(/viewBox="([^"]+)"/)?.[1] || "0 0 100 100"
  const hri = JSON.parse(d.hri || "[]")
  const dm = 160
  const textX = 20 + dm + 18
  const lines = hri
    .map(
      ([label, value], i) =>
        `<text x="${textX}" y="${66 + i * 20}" font-family="${FONT}" font-size="13" fill="#000">` +
        `<tspan font-weight="bold">${esc(label)}</tspan><tspan x="${textX + 46}">${esc(value)}</tspan></text>`,
    )
    .join("")

  return (
    `<svg xmlns="http://www.w3.org/2000/svg" width="${WIDTH}" height="${HEIGHT}" viewBox="0 0 ${WIDTH} ${HEIGHT}">` +
    `<rect width="${WIDTH}" height="${HEIGHT}" fill="#fff"/>` +
    `<svg x="20" y="20" width="${dm}" height="${dm}" viewBox="${viewBox}" preserveAspectRatio="xMidYMid meet">${inner}</svg>` +
    `<text x="${textX}" y="40" font-family="${FONT}" font-size="15" font-weight="bold" fill="#000">${esc(d.name)}</text>` +
    lines +
    `</svg>`
  )
}

function svgToCanvas(svg) {
  return new Promise((resolve, reject) => {
    const img = new Image()
    const url = URL.createObjectURL(new Blob([svg], {type: "image/svg+xml;charset=utf-8"}))
    img.onload = () => {
      const canvas = document.createElement("canvas")
      canvas.width = WIDTH * SCALE
      canvas.height = HEIGHT * SCALE
      const ctx = canvas.getContext("2d")
      ctx.fillStyle = "#fff"
      ctx.fillRect(0, 0, canvas.width, canvas.height)
      ctx.drawImage(img, 0, 0, canvas.width, canvas.height)
      URL.revokeObjectURL(url)
      resolve(canvas)
    }
    img.onerror = (e) => {
      URL.revokeObjectURL(url)
      reject(e)
    }
    img.src = url
  })
}

function canvasBlob(canvas, type, quality) {
  return new Promise((resolve) => canvas.toBlob(resolve, type, quality))
}

// Minimal one-page PDF holding a single DCT (JPEG) image.
async function jpegToPdf(jpegBlob, pxW, pxH) {
  const jpeg = new Uint8Array(await jpegBlob.arrayBuffer())
  const mm = 72 / 25.4
  const pageW = (50 * mm).toFixed(2)
  const pageH = (25 * mm).toFixed(2)
  const enc = new TextEncoder()
  const chunks = []
  const offsets = []
  let length = 0
  const push = (part) => {
    const bytes = typeof part === "string" ? enc.encode(part) : part
    chunks.push(bytes)
    length += bytes.length
  }
  const obj = (n, body) => {
    offsets[n] = length
    push(`${n} 0 obj\n${body}\nendobj\n`)
  }

  push("%PDF-1.4\n")
  obj(1, "<< /Type /Catalog /Pages 2 0 R >>")
  obj(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")
  obj(
    3,
    `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${pageW} ${pageH}] ` +
      `/Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>`,
  )
  offsets[4] = length
  push(
    `4 0 obj\n<< /Type /XObject /Subtype /Image /Width ${pxW} /Height ${pxH} ` +
      `/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${jpeg.length} >>\nstream\n`,
  )
  push(jpeg)
  push("\nendstream\nendobj\n")
  const content = `q ${pageW} 0 0 ${pageH} 0 0 cm /Im0 Do Q`
  obj(5, `<< /Length ${content.length} >>\nstream\n${content}\nendstream`)

  const xref = length
  let table = "xref\n0 6\n0000000000 65535 f \n"
  for (let n = 1; n <= 5; n++) table += `${String(offsets[n]).padStart(10, "0")} 00000 n \n`
  push(table + `trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`)

  return new Blob(chunks, {type: "application/pdf"})
}

function save(blob, filename) {
  const url = URL.createObjectURL(blob)
  const a = document.createElement("a")
  a.href = url
  a.download = filename
  document.body.appendChild(a)
  a.click()
  a.remove()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}

export async function exportSerialLabel(d, bw) {
  if (!d.gs1Text) return
  const format = d.format || "svg"
  const base = `serial-label-${String(d.serial || "label").replace(/[^A-Za-z0-9_-]/g, "_")}`

  try {
    const svg = buildSvg(d, bw)
    if (format === "svg") return save(new Blob([svg], {type: "image/svg+xml;charset=utf-8"}), `${base}.svg`)

    const canvas = await svgToCanvas(svg)
    if (format === "png") return save(await canvasBlob(canvas, "image/png"), `${base}.png`)

    const jpeg = await canvasBlob(canvas, "image/jpeg", 0.95)
    save(await jpegToPdf(jpeg, canvas.width, canvas.height), `${base}.pdf`)
  } catch (error) {
    console.error("Serial label export failed:", error)
  }
}

export const SerialLabelExport = {
  mounted() {
    this.handleClick = () => exportSerialLabel(this.el.dataset, window.bwipjs || bwipjs)
    this.el.addEventListener("click", this.handleClick)
  },

  destroyed() {
    this.el.removeEventListener("click", this.handleClick)
  },
}
