// Developer docs (docs host). Loaded by the docs root layout instead of app.js,
// so the docs pages carry none of the app's hooks, charts or maps.
import "phoenix_html"
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"

const isMac = /Mac|iPhone|iPad/.test(navigator.platform || navigator.userAgent)

// Show "Ctrl K" instead of "⌘ K" off Apple platforms.
const syncShortcutHints = () => {
  if (isMac) return
  document.querySelectorAll("[data-kbd-mod]").forEach(el => {
    el.textContent = el.dataset.kbdOther
  })
}

const DocsCopy = {
  mounted() {
    this.el.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(this.text())
      } catch (_e) {
        return
      }
      // Phosphor Check and an inline "Copied" tooltip (aria-live) for 1.5s; the
      // fade is CSS (150ms). The try-in-sandbox button has no tooltip and keeps
      // announcing through its aria-label.
      const label = this.el.getAttribute("aria-label")
      const hasTip = !!this.el.querySelector(".tip")
      const tip = this.el.querySelector(".tip")
      if (tip) {
        // A live region only announces a change, so re-set the text.
        const text = tip.textContent
        tip.textContent = ""
        requestAnimationFrame(() => (tip.textContent = text))
      }
      this.el.classList.add("copied")
      if (!hasTip) this.el.setAttribute("aria-label", this.el.dataset.copiedLabel)
      clearTimeout(this.timer)
      this.timer = setTimeout(() => {
        this.el.classList.remove("copied")
        if (!hasTip) this.el.setAttribute("aria-label", label)
      }, 1500)
      const toast = this.el.dataset.toast && document.getElementById(this.el.dataset.toast)
      if (toast) {
        toast.hidden = false
        clearTimeout(this.toastTimer)
        this.toastTimer = setTimeout(() => (toast.hidden = true), 2400)
      }
    })
  },
  // `data-copy` is the text itself; `data-copy-from` names a code panel whose
  // visible sample is copied (the language switch hides the others).
  text() {
    if (this.el.dataset.copy !== undefined) return this.el.dataset.copy
    const panel = document.querySelector(this.el.dataset.copyFrom)
    const visible = Array.from(panel?.querySelectorAll("pre.code") || []).find(pre => pre.style.display !== "none")
    return visible ? visible.textContent : ""
  },
}

// The Cmd-K dialog. Open/close run the JS commands rendered on the element, so
// the server never has to round-trip to show it.
const DocsSearch = {
  mounted() {
    this.active = 0
    this.open = () => liveSocket.execJS(this.el, this.el.dataset.open)
    this.close = () => liveSocket.execJS(this.el, this.el.dataset.close)
    this.isOpen = () => this.el.style.display !== "none"

    this.onWindowKey = e => {
      const typing = e.target.closest?.("input, textarea, select, [contenteditable]")
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
        e.preventDefault()
        this.isOpen() ? this.close() : this.open()
      } else if (e.key === "/" && !typing && !this.isOpen()) {
        e.preventDefault()
        this.open()
      }
    }
    window.addEventListener("keydown", this.onWindowKey)

    this.el.addEventListener("keydown", e => {
      const results = this.results()
      if (e.key === "Escape") {
        e.preventDefault()
        this.close()
      } else if (e.key === "ArrowDown" || e.key === "ArrowUp") {
        e.preventDefault()
        if (results.length === 0) return
        const step = e.key === "ArrowDown" ? 1 : -1
        this.setActive((this.active + step + results.length) % results.length)
      } else if (e.key === "Enter") {
        const target = results[this.active]
        if (target) {
          e.preventDefault()
          this.close()
          target.click()
        }
      } else if (e.key === "Tab") {
        e.preventDefault()
        this.pushEventTo(this.el.dataset.target, "next_filter", {})
      }
    })

    // Clicking the scrim (outside the panel) closes the dialog.
    this.el.addEventListener("mousedown", e => {
      if (e.target === this.el) this.close()
    })
    this.el.addEventListener("click", e => {
      if (e.target.closest("[data-result]")) this.close()
    })
    this.el.addEventListener("mousemove", e => {
      const row = e.target.closest("[data-result]")
      if (row) this.setActive(this.results().indexOf(row))
    })
    this.setActive(0)
  },
  updated() {
    this.setActive(0)
  },
  destroyed() {
    window.removeEventListener("keydown", this.onWindowKey)
  },
  results() {
    return Array.from(this.el.querySelectorAll("[data-result]"))
  },
  setActive(index) {
    const results = this.results()
    results.forEach((el, i) => {
      el.classList.toggle("is-active", i === index)
      el.setAttribute("aria-selected", String(i === index))
    })
    this.active = Math.max(0, index)
    const input = this.el.querySelector("input[name=q]")
    const row = results[this.active]
    if (input) {
      row ? input.setAttribute("aria-activedescendant", row.id) : input.removeAttribute("aria-activedescendant")
    }
    row?.scrollIntoView({block: "nearest"})
  },
}

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {DocsCopy, DocsSearch},
})

syncShortcutHints()
window.addEventListener("phx:page-loading-stop", syncShortcutHints)

liveSocket.connect()
window.liveSocket = liveSocket
