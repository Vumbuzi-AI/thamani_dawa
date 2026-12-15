const SEPARATOR_KEYS = new Set(["F8", "GroupSeparator", "\x1D"])

function isSeparator(event) {
  return (
    SEPARATOR_KEYS.has(event.key) ||
    event.keyCode === 29 ||
    (event.ctrlKey && (event.key === "]" || event.code === "BracketRight"))
  )
}

function isEditable(el) {
  if (!el) return false
  if (el.isContentEditable) return true
  return ["INPUT", "TEXTAREA", "SELECT"].includes(el.tagName)
}

function awaitingBracketedLines(value) {
  return value.startsWith("(") && !/\((00|21)\)/.test(value)
}

export const ScanCapture = {
  endDelayMs: 250,
  bracketedLineDelayMs: 2000,

  mounted() {
    this.onKeydown = (event) => {
      if (event.key === "Enter") {
        event.preventDefault()
        this.scheduleFlush()
      } else if (isSeparator(event) && this.el.value) {
        event.preventDefault()
        this.cancelScheduledFlush()
        this.insertBoundary()
      } else if (event.key === "Tab" && this.el.value && !event.shiftKey) {
        event.preventDefault()
        this.cancelScheduledFlush()
        this.insertBoundary()
      } else if (this.flushTimer && event.key.length === 1) {
        this.cancelScheduledFlush()
        this.insertBoundary()
      }
    }

    this.onDocumentKeydown = (event) => {
      if (event.target === this.el || isEditable(document.activeElement)) return
      if ((event.key === "Enter" || event.key === " ") && this.el.dataset.scanGuard && event.target.closest?.(this.el.dataset.scanGuard)) {
        event.preventDefault()
        return
      }
      if (event.metaKey || event.altKey || (event.ctrlKey && !isSeparator(event))) return
      if (event.key.length !== 1) return

      event.preventDefault()
      this.el.focus()
      const at = this.el.value.length
      this.el.setRangeText(event.key, at, at, "end")
    }

    this.el.addEventListener("keydown", this.onKeydown)

    if (this.el.dataset.scanGlobal !== undefined) {
      document.addEventListener("keydown", this.onDocumentKeydown)
    }

    this.handleEvent("scan_capture_reset", () => {
      this.cancelScheduledFlush()
      this.el.value = ""
      this.el.focus()
    })

    this.handleEvent("scan_feedback", ({ok}) => this.beep(ok))
  },

  scheduleFlush() {
    this.cancelScheduledFlush()
    this.flushTimer = setTimeout(() => {
      this.flushTimer = undefined
      this.flush()
    }, awaitingBracketedLines(this.el.value.trim()) ? this.bracketedLineDelayMs : this.endDelayMs)
  },

  cancelScheduledFlush() {
    if (!this.flushTimer) return

    clearTimeout(this.flushTimer)
    this.flushTimer = undefined
  },

  insertBoundary() {
    if (this.el.value.startsWith("(")) return

    const start = this.el.selectionStart ?? this.el.value.length
    const end = this.el.selectionEnd ?? start
    this.el.setRangeText("\x1D", start, end, "end")
  },

  flush() {
    const raw_gs1 = this.el.value.trim()
    this.el.value = ""

    if (raw_gs1) {
      this.pushEvent(this.el.dataset.scanEvent || "scan", {raw_gs1})
    }
  },

  beep(ok) {
    try {
      this.audio ||= new (window.AudioContext || window.webkitAudioContext)()
      const osc = this.audio.createOscillator()
      const gain = this.audio.createGain()
      osc.type = "square"
      osc.frequency.value = ok ? 1760 : 220
      gain.gain.value = 0.05
      osc.connect(gain).connect(this.audio.destination)
      osc.start()
      osc.stop(this.audio.currentTime + (ok ? 0.08 : 0.35))
    } catch (_error) {}
  },

  destroyed() {
    this.cancelScheduledFlush()
    this.el.removeEventListener("keydown", this.onKeydown)
    document.removeEventListener("keydown", this.onDocumentKeydown)
  },
}
