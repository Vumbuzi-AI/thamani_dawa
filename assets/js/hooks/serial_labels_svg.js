import bwipjs from "../../vendor/bwip-js"

// Batch serial labels, drawn from data (never from the cards on screen), so
// every serial in the batch is covered however many there are:
//   SerialLabelsSvg   - one SVG sheet with every label
//   SerialLabelsZip   - ZIP download with one SVG file per label
//   SerialLabelsPrint - one print job, one 50 x 25 mm label per page
// Each reads its labels from data-url (the batch's labels endpoint, which
// returns every serial) or, for a batch with no local rows, data-labels.
// data-expected is the batch's serial count; fewer labels than that is an
// error rather than a partial file.

const MM = 4
const W = 50 * MM
const H = 25 * MM
const GAP = 4
const COLS = 4
// A plain ZIP holds at most 65,535 files; bigger batches are split.
const ZIP_PART_SIZE = 50_000

const esc = (v) =>
  String(v ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")

// One label's contents, W x H, with its top-left corner at 0,0.
function labelCell(bw, l) {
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
  return `<rect width="${W}" height="${H}" fill="#fff"/>${inner}${lines}`
}

// A single label as its own SVG document, sized 50 x 25 mm.
function labelSvg(bw, l) {
  return `<svg xmlns="http://www.w3.org/2000/svg" width="50mm" height="25mm" viewBox="0 0 ${W} ${H}">${labelCell(bw, l)}</svg>`
}

async function fetchLabels(el) {
  const url = el.dataset.url
  if (!url) return JSON.parse(el.dataset.labels || "[]")

  // This authenticated endpoint uses Phoenix's browser pipeline. Let fetch
  // send its default */* Accept header so the request passes that pipeline;
  // the endpoint itself still responds with application/json.
  const response = await fetch(url)
  if (!response.ok) throw new Error(`Labels request failed (${response.status})`)
  const body = await response.json()
  const production = body.production || ""
  const expiry = body.expiry || ""

  return (body.serials || []).map((serial) => ({
    serial,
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
}

function saveBlob(blob, filename) {
  const url = URL.createObjectURL(blob)
  const a = document.createElement("a")
  a.href = url
  a.download = filename
  document.body.appendChild(a)
  a.click()
  a.remove()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}

function userError(message) {
  const error = new Error(message)
  error.userMessage = message
  return error
}

// Shows progress on the item while a long job runs, then restores it.
async function withBusy(el, busyText, job) {
  if (el.dataset.busy === "true") return
  el.dataset.busy = "true"
  // Menu items keep their text in .flex-1; td_button in its last <span>.
  const label = el.querySelector(".flex-1") || el.querySelector(":scope > span:last-of-type") || el
  const original = label.textContent
  const setStatus = (text) => (label.textContent = text)
  setStatus(busyText)
  el.setAttribute("aria-busy", "true")

  try {
    await job(setStatus)
  } catch (error) {
    console.error(error)
    window.alert(error.userMessage || "Could not prepare the labels. Please try again.")
  } finally {
    label.textContent = original
    el.removeAttribute("aria-busy")
    delete el.dataset.busy
  }
}

// Every serial the batch should have came back from the server.
function checkCount(el, labels) {
  const expected = parseInt(el.dataset.expected || "0", 10)
  if (labels.length === 0) throw userError("This batch has no serials to label yet.")
  if (expected > labels.length)
    throw userError(
      `Only ${labels.length.toLocaleString()} of ${expected.toLocaleString()} serials could be loaded, so nothing was saved. Please try again.`,
    )
}

const yieldToBrowser = () => new Promise((resolve) => setTimeout(resolve, 0))

// ── ZIP (stored, no compression) ────────────────────────────────────────────
// The browser has no ZIP writer and the SVGs are small, so this writes the
// format directly: a local header per file, then the central directory.

const CRC_TABLE = (() => {
  const table = new Uint32Array(256)
  for (let n = 0; n < 256; n++) {
    let c = n
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    table[n] = c >>> 0
  }
  return table
})()

function crc32(bytes) {
  let crc = 0xffffffff
  for (let i = 0; i < bytes.length; i++) crc = CRC_TABLE[(crc ^ bytes[i]) & 0xff] ^ (crc >>> 8)
  return (crc ^ 0xffffffff) >>> 0
}

class ZipWriter {
  constructor() {
    this.parts = []
    this.central = []
    this.offset = 0
    this.count = 0
    this.encoder = new TextEncoder()
  }

  add(name, text) {
    const nameBytes = this.encoder.encode(name)
    const data = this.encoder.encode(text)
    const crc = crc32(data)

    const local = new DataView(new ArrayBuffer(30))
    local.setUint32(0, 0x04034b50, true)
    local.setUint16(4, 20, true)
    local.setUint16(6, 0x0800, true) // UTF-8 names
    local.setUint16(8, 0, true) // stored
    local.setUint32(14, crc, true)
    local.setUint32(18, data.length, true)
    local.setUint32(22, data.length, true)
    local.setUint16(26, nameBytes.length, true)

    const entry = new DataView(new ArrayBuffer(46))
    entry.setUint32(0, 0x02014b50, true)
    entry.setUint16(4, 20, true)
    entry.setUint16(6, 20, true)
    entry.setUint16(8, 0x0800, true)
    entry.setUint16(10, 0, true)
    entry.setUint32(16, crc, true)
    entry.setUint32(20, data.length, true)
    entry.setUint32(24, data.length, true)
    entry.setUint16(28, nameBytes.length, true)
    entry.setUint32(42, this.offset, true)

    this.parts.push(local, nameBytes, data)
    this.central.push(entry, nameBytes)
    this.offset += 30 + nameBytes.length + data.length
    this.count++
  }

  blob() {
    const size = this.central.reduce((sum, part) => sum + part.byteLength, 0)
    const end = new DataView(new ArrayBuffer(22))
    end.setUint32(0, 0x06054b50, true)
    end.setUint16(8, this.count, true)
    end.setUint16(10, this.count, true)
    end.setUint32(12, size, true)
    end.setUint32(16, this.offset, true)
    return new Blob([...this.parts, ...this.central, end], {type: "application/zip"})
  }
}

// Unique within the download, so no label overwrites another.
function fileName(names, serial) {
  const base = String(serial || "label").replace(/[^A-Za-z0-9_-]/g, "_").slice(0, 120)
  let name = `${base}.svg`
  for (let n = 2; names.has(name); n++) name = `${base}-${n}.svg`
  names.add(name)
  return name
}

// ── Print ───────────────────────────────────────────────────────────────────

// One 50 x 25 mm label per page, as inline SVG: nothing to load or decode,
// so a batch of tens of thousands still makes one complete print job.
function printSvgs(svgs, title) {
  const iframe = document.createElement("iframe")
  Object.assign(iframe.style, {
    position: "fixed",
    right: "0",
    bottom: "0",
    width: "1px",
    height: "1px",
    border: "0",
  })
  iframe.setAttribute("aria-hidden", "true")

  const html =
    `<!DOCTYPE html><html><head><title>${esc(title)}</title><style>` +
    "@page { size: 50mm 25mm; margin: 0; } body { margin: 0; } " +
    ".page { width: 50mm; height: 25mm; overflow: hidden; break-after: page; page-break-after: always; } " +
    ".page:last-child { break-after: auto; page-break-after: auto; } " +
    ".page svg { display: block; width: 50mm; height: 25mm; }" +
    "</style></head><body>" +
    svgs.map((svg) => `<div class="page">${svg}</div>`).join("") +
    "</body></html>"

  return new Promise((resolve, reject) => {
    const cleanup = () => iframe.remove()
    iframe.onload = () => {
      try {
        const win = iframe.contentWindow
        win.addEventListener("afterprint", cleanup, {once: true})
        win.focus()
        win.print()
        // Fallback for browsers that send no afterprint; long enough for a big preview.
        setTimeout(cleanup, 10 * 60_000)
        resolve()
      } catch (error) {
        cleanup()
        reject(error)
      }
    }
    iframe.srcdoc = html
    document.body.appendChild(iframe)
  })
}

// ── Hooks ───────────────────────────────────────────────────────────────────

export const SerialLabelsSvg = {
  mounted() {
    this.el.addEventListener("click", (event) => {
      event.preventDefault()
      withBusy(this.el, "Preparing…", () => this.download())
    })
  },

  async download() {
    const bw = window.bwipjs || bwipjs
    const labels = await fetchLabels(this.el)
    checkCount(this.el, labels)
    const filename = this.el.dataset.filename || "serial-labels.svg"
    const rows = Math.ceil(labels.length / COLS)
    const totalW = COLS * W + (COLS + 1) * GAP
    const totalH = rows * H + (rows + 1) * GAP

    const cells = labels.map((l, i) => {
      const x = GAP + (i % COLS) * (W + GAP)
      const y = GAP + Math.floor(i / COLS) * (H + GAP)
      return `<g transform="translate(${x} ${y})">${labelCell(bw, l)}<rect width="${W}" height="${H}" fill="none" stroke="#999" stroke-width="0.5"/></g>`
    })

    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${totalW}" height="${totalH}" viewBox="0 0 ${totalW} ${totalH}"><rect width="100%" height="100%" fill="#eee"/>${cells.join("")}</svg>`
    saveBlob(new Blob([svg], {type: "image/svg+xml"}), filename)
  },
}

export const SerialLabelsZip = {
  mounted() {
    this.el.addEventListener("click", (event) => {
      event.preventDefault()
      withBusy(this.el, "Loading serials…", (setStatus) => this.download(setStatus))
    })
  },

  async download(setStatus) {
    const bw = window.bwipjs || bwipjs
    const labels = await fetchLabels(this.el)
    checkCount(this.el, labels)

    const base = (this.el.dataset.filename || "serial-labels.zip").replace(/\.zip$/, "")
    const parts = Math.ceil(labels.length / ZIP_PART_SIZE)
    const names = new Set()
    const zips = []
    let added = 0

    for (let part = 0; part < parts; part++) {
      const zip = new ZipWriter()
      const slice = labels.slice(part * ZIP_PART_SIZE, (part + 1) * ZIP_PART_SIZE)

      for (const l of slice) {
        zip.add(fileName(names, l.serial || l.lines?.[5]?.replace(/^SN /, "")), labelSvg(bw, l))
        added++
        if (added % 500 === 0) {
          setStatus(`${added.toLocaleString()} of ${labels.length.toLocaleString()}…`)
          await yieldToBrowser()
        }
      }
      zips.push(zip)
    }

    // Never hand over a partial download as if it were complete.
    if (added !== labels.length)
      throw userError(
        `Only ${added.toLocaleString()} of ${labels.length.toLocaleString()} labels were added, so nothing was saved. Please try again.`,
      )

    zips.forEach((zip, i) => {
      const name = parts === 1 ? `${base}.zip` : `${base}-part-${i + 1}-of-${parts}.zip`
      // Browsers can drop downloads started in the same instant.
      setTimeout(() => saveBlob(zip.blob(), name), i * 800)
    })
  },
}

export const SerialLabelsPrint = {
  mounted() {
    this.el.addEventListener("click", (event) => {
      event.preventDefault()
      withBusy(this.el, "Preparing labels…", (setStatus) => this.print(setStatus))
    })
  },

  async print(setStatus) {
    const bw = window.bwipjs || bwipjs
    const labels = await fetchLabels(this.el)
    checkCount(this.el, labels)

    const svgs = []
    for (const [i, l] of labels.entries()) {
      svgs.push(labelSvg(bw, l))
      if (i % 500 === 499) {
        setStatus(`${(i + 1).toLocaleString()} of ${labels.length.toLocaleString()}…`)
        await yieldToBrowser()
      }
    }

    setStatus("Opening print…")
    await printSvgs(svgs, this.el.dataset.printTitle || "serial-labels")
  },
}
