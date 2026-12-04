import bwipjs from "../../vendor/bwip-js"

const MM = 4
const W = 50 * MM
const H = 25 * MM
const GAP = 4
const COLS = 4

const esc = (v) =>
  String(v ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")

export const SerialLabelsSvg = {
  mounted() {
    this.el.addEventListener("click", (event) => {
      event.preventDefault()
      this.download()
    })
  },

  async download() {
    const bw = window.bwipjs || bwipjs
    const labels = await this.labels()
    if (!labels.length) return
    const filename = this.el.dataset.filename || "serial-labels.svg"
    const rows = Math.ceil(labels.length / COLS)
    const totalW = COLS * W + (COLS + 1) * GAP
    const totalH = rows * H + (rows + 1) * GAP

    const cells = labels.map((l, i) => {
      const x = GAP + (i % COLS) * (W + GAP)
      const y = GAP + Math.floor(i / COLS) * (H + GAP)
      const inner = bw
        .toSVG({bcid: "gs1datamatrix", text: l.gs1, parse: true, scale: 3})
        .replace(/<\?xml[^>]*>/, "")
        .replace(/<svg([^>]*)>/, (_m, a) => {
          const vb = /viewBox="([^"]+)"/.exec(a)
          return `<svg x="${MM * 2}" y="${MM * 2}" width="${H - MM * 4}" height="${H - MM * 4}" ${vb ? `viewBox="${vb[1]}"` : ""}>`
        })
      const tx = MM * 2 + (H - MM * 4) + MM
      const lines = l.lines
        .map(
          (t, n) =>
            `<text x="${tx}" y="${MM * 4 + n * 9}" font-family="Arial, sans-serif" font-size="${n === 0 ? 8 : 6.5}"${n === 0 ? ' font-weight="bold"' : ""}>${esc(t)}</text>`
        )
        .join("")
      return `<g transform="translate(${x} ${y})"><rect width="${W}" height="${H}" fill="#fff" stroke="#999" stroke-width="0.5"/>${inner}${lines}</g>`
    })

    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${totalW}" height="${totalH}" viewBox="0 0 ${totalW} ${totalH}"><rect width="100%" height="100%" fill="#eee"/>${cells.join("")}</svg>`
    const url = URL.createObjectURL(new Blob([svg], {type: "image/svg+xml"}))
    const a = document.createElement("a")
    a.href = url
    a.download = filename
    document.body.appendChild(a)
    a.click()
    a.remove()
    setTimeout(() => URL.revokeObjectURL(url), 1000)
  },

  async labels() {
    const url = this.el.dataset.url
    if (!url) return JSON.parse(this.el.dataset.labels || "[]")

    try {
      // This authenticated endpoint uses Phoenix's browser pipeline. Let fetch
      // send its default */* Accept header so the request passes that pipeline;
      // the endpoint itself still responds with application/json.
      const response = await fetch(url)
      if (!response.ok) return []
      const body = await response.json()
      const production = body.production || ""
      const expiry = body.expiry || ""

      return (body.serials || []).map((serial) => ({
        gs1: `(01)${body.gtin14}(10)${body.batch}(11)${production}(17)${expiry}(21)${serial}`,
        lines: [
          body.name,
          `GTIN ${body.gtin}`,
          `BATCH ${body.batch}`,
          `MFD ${body.production_label || ""}`,
          `EXP ${body.expiry_label || ""}`,
          `SN ${serial}`,
        ],
      }))
    } catch (_error) {
      return []
    }
  },
}
