const PRINTER_KEY = "td.zebraPrinter"
const DPMM_KEY = "td.zebraDpmm"
const REQUEST_TIMEOUT_MS = 4000
const STATUS_POLL_MS = 1500
const STATUS_POLLS = 4

function baseUrl() {
  return window.location.protocol === "https:" ? "https://127.0.0.1:9101/" : "http://127.0.0.1:9100/"
}

function stored(key) {
  try {
    return window.localStorage.getItem(key)
  } catch (_error) {
    return null
  }
}

function failure(reason, cause, printer = null) {
  const error = new Error(reason, {cause})
  error.reason = reason
  error.printer = printer
  return error
}

async function request(path, body) {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS)
  try {
    const response = await fetch(baseUrl() + path, {
      method: body === undefined ? "GET" : "POST",
      headers: {"Content-Type": "text/plain;charset=UTF-8"},
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: controller.signal,
    })
    if (!response.ok) throw new Error(`Browser Print responded ${response.status}`)
    return await response.text()
  } finally {
    clearTimeout(timer)
  }
}

async function findPrinter() {
  const wanted = stored(PRINTER_KEY)
  if (wanted) {
    const available = JSON.parse((await request("available")) || "{}")
    const match = (available.printer || []).find((device) => device.uid === wanted || device.name === wanted)
    if (match) return match
  }
  const fallback = await request("default?type=printer")
  return fallback ? JSON.parse(fallback) : null
}

const write = (device, data) => request("write", {device, data})
const read = (device) => request("read", {device})

function hostStatusProblem(text) {
  const match = text.match(/ERRORS:\s*(\d)\s+([0-9A-F]{8})\s+([0-9A-F]{8})/i)
  if (!match || match[1] === "0") return null
  const flags = Number.parseInt(match[3], 16)
  if (flags & 0x1) return "paper out"
  if (flags & 0x2) return "ribbon out"
  if (flags & 0x4) return "head open"
  if (flags & 0x8) return "cutter fault"
  return "error"
}

async function printerProblem(device) {
  try {
    await write(device, "~HQES")
    return hostStatusProblem(await read(device))
  } catch (_error) {
    return undefined
  }
}

function loadImage(src) {
  return new Promise((resolve, reject) => {
    const image = new Image()
    image.onload = () => resolve(image)
    image.onerror = reject
    image.src = src
  })
}

export async function imageToZpl(src, {widthMm, heightMm}) {
  const dpmm = Number.parseFloat(stored(DPMM_KEY)) || 8
  const image = await loadImage(src)
  const width = Math.max(8, Math.round((widthMm || 100) * dpmm))
  const height = Math.max(
    1,
    Math.round(heightMm ? heightMm * dpmm : (width * image.naturalHeight) / image.naturalWidth),
  )

  const canvas = document.createElement("canvas")
  canvas.width = width
  canvas.height = height
  const context = canvas.getContext("2d")
  context.fillStyle = "#fff"
  context.fillRect(0, 0, width, height)
  const scale = Math.min(width / image.naturalWidth, height / image.naturalHeight)
  const drawWidth = image.naturalWidth * scale
  const drawHeight = image.naturalHeight * scale
  context.drawImage(image, (width - drawWidth) / 2, (height - drawHeight) / 2, drawWidth, drawHeight)

  const pixels = context.getImageData(0, 0, width, height).data
  const bytesPerRow = Math.ceil(width / 8)
  const rows = []
  for (let y = 0; y < height; y += 1) {
    let row = ""
    for (let byteIndex = 0; byteIndex < bytesPerRow; byteIndex += 1) {
      let byte = 0
      for (let bit = 0; bit < 8; bit += 1) {
        const x = byteIndex * 8 + bit
        if (x >= width) continue
        const offset = (y * width + x) * 4
        const luminance = 0.299 * pixels[offset] + 0.587 * pixels[offset + 1] + 0.114 * pixels[offset + 2]
        if (pixels[offset + 3] > 127 && luminance < 128) byte |= 0x80 >> bit
      }
      row += byte.toString(16).padStart(2, "0").toUpperCase()
    }
    rows.push(row)
  }

  const total = bytesPerRow * height
  return `^XA^PW${width}^LL${height}^LH0,0^FO0,0^GFA,${total},${total},${bytesPerRow},${rows.join("")}^FS^XZ`
}

function watchOutcome(device) {
  return (async () => {
    let clean = 0
    for (let poll = 0; poll < STATUS_POLLS; poll += 1) {
      await new Promise((resolve) => setTimeout(resolve, STATUS_POLL_MS))
      const problem = await printerProblem(device)
      if (problem) return {state: "stuck", status: problem}
      if (problem === null) clean += 1
      if (clean >= 2) return {state: "completed", status: "sent to printer"}
    }
    return {state: "unconfirmed", status: null}
  })()
}

export async function zebraPrintImages(images, {widthMm, heightMm}) {
  let device
  try {
    device = await findPrinter()
  } catch (cause) {
    throw failure("zebra_unavailable", cause)
  }
  if (!device) throw failure("zebra_unavailable", null)

  const printer = device.name || device.uid
  const problem = await printerProblem(device)
  if (problem) {
    const error = failure("printer_offline", null, printer)
    error.status = problem
    throw error
  }

  try {
    for (const image of images) {
      await write(device, await imageToZpl(image, {widthMm, heightMm}))
    }
  } catch (cause) {
    throw failure("print_failed", cause, printer)
  }

  return {printer, outcome: watchOutcome(device)}
}
