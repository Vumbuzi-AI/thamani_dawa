import qz from "../../vendor/qz-tray"
import {imageToZpl} from "./zebra_print"

const PRINTER_KEY = "td.qzPrinter"
const RAW_KEY = "td.qzRaw"
let configuredFor = null
let connecting = null

function configure(hook) {
  if (configuredFor === hook) return
  configuredFor = hook

  qz.security.setCertificatePromise((resolve, reject) => {
    hook.pushEvent("qz_certificate", {}, (reply) =>
      reply.certificate ? resolve(reply.certificate) : reject(reply.error),
    )
  })

  qz.security.setSignatureAlgorithm("SHA512")
  qz.security.setSignaturePromise((request) => (resolve, reject) => {
    hook.pushEvent("qz_sign", {request}, (reply) =>
      reply.signature ? resolve(reply.signature) : reject(reply.error),
    )
  })
}

async function connect(hook) {
  configure(hook)
  if (qz.websocket.isActive()) return
  connecting ||= qz.websocket.connect({retries: 0}).finally(() => {
    connecting = null
  })
  await connecting
}

function savedPrinter() {
  try {
    return window.localStorage.getItem(PRINTER_KEY)
  } catch (_error) {
    return null
  }
}

function rawZpl(printer) {
  let setting = null
  try {
    setting = window.localStorage.getItem(RAW_KEY)
  } catch (_error) {
    setting = null
  }
  if (setting === "1") return true
  if (setting === "0") return false
  return /zebra|zdesigner|\bz[tdq]\d{3}/i.test(printer || "")
}

async function printData(printer, images, {widthMm, heightMm, jobName}) {
  if (rawZpl(printer)) {
    const config = qz.configs.create(printer, {jobName})
    const data = await Promise.all(
      images.map(async (image) => ({
        type: "raw",
        format: "command",
        flavor: "plain",
        data: await imageToZpl(image, {widthMm, heightMm}),
      })),
    )
    return {config, data}
  }

  const config = qz.configs.create(printer, {
    units: "mm",
    size: heightMm ? {width: widthMm, height: heightMm} : {width: widthMm},
    orientation: "portrait",
    scaleContent: true,
    margins: 0,
    jobName,
  })
  const data = images.map((image) => ({
    type: "pixel",
    format: "image",
    flavor: "base64",
    data: image.replace(/^data:image\/png;base64,/, ""),
  }))

  return {config, data}
}

function failure(reason, cause, printer = null) {
  const error = new Error(reason, {cause})
  error.reason = reason
  error.printer = printer
  return error
}

const PROBLEM_STATUS = /offline|not.?available|error|paper|jam|door|stopped|paused|user.?intervention|media|blocked/i
const DONE_STATUS = /complete|printed/i
const STATUS_WAIT_MS = 800
const JOB_WAIT_MS = 20_000

function isProblem(event) {
  return ["ERROR", "FATAL"].includes(event.severity) || PROBLEM_STATUS.test(event.statusText || "")
}

function watchPrinter(printer, jobName) {
  const printerEvents = []
  let settle = null
  let jobEvents = []

  qz.printers.setPrinterCallbacks((event) => {
    if (event?.printerName !== printer) return
    if (event.eventType === "JOB") {
      if (event.jobName && !event.jobName.includes(jobName)) return
      jobEvents.push(event)
      if (settle) settle()
    } else {
      printerEvents.push(event)
    }
  })

  const stop = () => {
    qz.printers.stopListening().catch(() => {})
    qz.printers.setPrinterCallbacks([])
  }

  const ready = qz.printers
    .startListening(printer)
    .then(() => qz.printers.getStatus())
    .then(() => new Promise((resolve) => setTimeout(resolve, STATUS_WAIT_MS)))
    .then(() => true)
    .catch(() => false)

  const outcome = () =>
    new Promise((resolve) => {
      const timer = setTimeout(() => {
        stop()
        resolve({state: "unconfirmed", status: jobEvents.at(-1)?.statusText || null})
      }, JOB_WAIT_MS)

      settle = () => {
        const problem = jobEvents.find(isProblem)
        const done = jobEvents.find((event) => DONE_STATUS.test(event.statusText || ""))
        if (!problem && !done) return
        clearTimeout(timer)
        stop()
        resolve(
          problem
            ? {state: "stuck", status: problem.statusText || "error"}
            : {state: "completed", status: done.statusText},
        )
      }
      settle()
    })

  return {ready, printerProblem: () => printerEvents.find(isProblem), outcome, stop}
}

export async function qzPrintImages(hook, images, {widthMm, heightMm, jobName = "Shipper label"}) {
  try {
    await connect(hook)
  } catch (cause) {
    throw failure("qz_unavailable", cause)
  }

  const printer = savedPrinter() || (await qz.printers.getDefault())
  const watch = watchPrinter(printer, jobName)
  await watch.ready

  const problem = watch.printerProblem()
  if (problem) {
    watch.stop()
    const error = failure("printer_offline", null, printer)
    error.status = problem.statusText || problem.statusCode || "offline"
    throw error
  }

  let config
  let data
  try {
    ;({config, data} = await printData(printer, images, {widthMm, heightMm, jobName}))
  } catch (cause) {
    watch.stop()
    throw failure("print_failed", cause, printer)
  }

  try {
    await qz.print(config, data)
  } catch (cause) {
    watch.stop()
    throw failure("print_failed", cause, printer)
  }

  return {printer, outcome: watch.outcome()}
}
