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
