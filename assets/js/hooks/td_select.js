export const TdSelect = {
  mounted() {
    this.init()
  },
  beforeUpdate() {
    this.wasOpen = !this.dropdown.classList.contains("hidden")
  },
  updated() {
    this.input = this.el.querySelector("[data-cs-input]")
    this.trigger = this.el.querySelector("[data-cs-trigger]")
    this.display = this.el.querySelector("[data-cs-display]")
    this.dropdown = this.el.querySelector("[data-cs-dropdown]")
    this.list = this.el.querySelector("[data-cs-list]")
    this.search = this.el.querySelector("[data-cs-search]")
    this.chevron = this.el.querySelector("[data-cs-chevron]")
    this.renderList("")

    if (this.wasOpen) {
      this.open()
    } else {
      this.syncDisplay()
    }
  },
  destroyed() {
    this.modalAnimation?.cancel()
    document.removeEventListener("click", this.onDocClick)
    document.removeEventListener("keydown", this.onKey)
  },
  init() {
    this.input = this.el.querySelector("[data-cs-input]")
    this.trigger = this.el.querySelector("[data-cs-trigger]")
    this.display = this.el.querySelector("[data-cs-display]")
    this.dropdown = this.el.querySelector("[data-cs-dropdown]")
    this.list = this.el.querySelector("[data-cs-list]")
    this.search = this.el.querySelector("[data-cs-search]")
    this.chevron = this.el.querySelector("[data-cs-chevron]")
    this.renderList("")
    this.syncDisplay()
    this.onTrigger = (e) => {
      if (this.trigger.disabled) return
      e.preventDefault()
      e.stopPropagation()
      this.toggle()
    }
    this.onDocClick = (e) => {
      if (!this.el.contains(e.target)) this.close()
    }
    this.onKey = (e) => {
      if (e.key === "Escape") this.close()
    }
    this.trigger.addEventListener("click", this.onTrigger)
    if (this.search) {
      this.search.addEventListener("input", () => this.renderList(this.search.value))
      this.search.addEventListener("click", (e) => e.stopPropagation())
      this.search.addEventListener("keydown", (e) => {
        if (e.key === "Escape") {
          e.stopPropagation()
          this.close()
        }
        if (e.key === "ArrowDown") {
          e.preventDefault()
          const first = this.list.querySelector("[data-cs-val]")
          this.focusNoScroll(first)
        }
      })
    }
    document.addEventListener("click", this.onDocClick)
    document.addEventListener("keydown", this.onKey)
  },
  opts() {
    return JSON.parse(this.el.dataset.options || "[]")
  },
  prompt() {
    return this.el.dataset.prompt || ""
  },
  renderList(query) {
    this.list.innerHTML = ""
    const q = (query || "").toLowerCase().trim()
    const cur = this.input ? String(this.input.value) : ""
    const allOpts = this.opts()
    const filtered = q === "" ? allOpts : allOpts.filter((opt) => this.matchesQuery(opt, q))
    const p = this.prompt()
    if (p && q === "") this.list.appendChild(this.makeBtn("", p, false, true))
    if (filtered.length === 0) {
      const empty = document.createElement("div")
      empty.textContent = "No matches"
      empty.className = "td-select-empty"
      this.list.appendChild(empty)
      return
    }
    filtered.forEach(([label, val, detail]) => {
      this.list.appendChild(this.makeBtn(String(val), label, String(val) === cur, false, detail))
    })
  },
  matchesQuery(opt, q) {
    const label = String(opt[0] || "").toLowerCase()
    const detail = String(opt[2] || "").toLowerCase()
    return label.includes(q) || detail.includes(q)
  },
  makeBtn(val, label, active, isPrompt, detail) {
    const b = document.createElement("button")
    b.type = "button"
    b.dataset.csVal = val
    const detailText = detail == null ? "" : String(detail).trim()
    b.tabIndex = 0
    b.className = [
      "td-select-opt",
      active && "is-active",
      isPrompt && "is-prompt",
      detailText && "has-detail",
    ]
      .filter(Boolean)
      .join(" ")
    if (detailText) {
      const name = document.createElement("span")
      name.className = "td-select-opt-label"
      name.textContent = label
      const fine = document.createElement("span")
      fine.className = "td-select-opt-detail"
      fine.textContent = detailText
      b.append(name, fine)
    } else {
      b.textContent = label
    }
    b.addEventListener("mousedown", (e) => {
      e.preventDefault()
    })
    b.addEventListener("click", (e) => {
      e.stopPropagation()
      this.select(b.dataset.csVal)
    })
    b.addEventListener("keydown", (e) => {
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault()
        this.select(b.dataset.csVal)
      }
      if (e.key === "ArrowDown") {
        e.preventDefault()
        this.focusNoScroll(b.nextElementSibling)
      }
      if (e.key === "ArrowUp") {
        e.preventDefault()
        const prev = b.previousElementSibling
        if (prev && prev.dataset.csVal !== undefined) this.focusNoScroll(prev)
        else this.focusNoScroll(this.search)
      }
    })
    return b
  },
  select(val) {
    this.input.value = val
    this.input.dispatchEvent(new Event("input", {bubbles: true}))
    this.input.dispatchEvent(new Event("change", {bubbles: true}))
    this.renderList("")
    this.syncDisplay()
    this.close()
  },
  focusNoScroll(el) {
    if (el && typeof el.focus === "function") el.focus({preventScroll: true})
  },
  syncDisplay() {
    if (!this.input || !this.display) return
    const val = String(this.input.value)
    const match = this.opts().find(([, v]) => String(v) === val)
    if (match) {
      this.display.textContent = match[0]
    } else {
      this.display.textContent = this.prompt() || "Select…"
    }
    // Keep the open state stable across LiveView re-renders while the popup is
    // visible, so modal scroll containers do not start clipping it mid-open.
    this.el.dataset.state = this.dropdown.classList.contains("hidden")
      ? match
        ? "default"
        : "placeholder"
      : "focus"
  },
  toggle() {
    this.dropdown.classList.contains("hidden") ? this.open() : this.close()
  },
  open() {
    const before = this.modalBounds()
    if (this.search) this.search.value = ""
    this.renderList("")
    this.dropdown.classList.remove("hidden")
    this.dropdown.classList.remove("is-up")
    const r = this.trigger.getBoundingClientRect()
    const h = this.dropdown.offsetHeight
    if (window.innerHeight - r.bottom < h + 12 && r.top > h + 12) {
      this.dropdown.classList.add("is-up")
    }
    this.trigger.setAttribute("aria-expanded", "true")
    this.el.dataset.state = "focus"
    this.animateModal(before)
    if (this.chevron) this.chevron.style.transform = "rotate(180deg)"
    setTimeout(() => {
      this.focusNoScroll(this.search)
    }, 10)
  },
  close() {
    const before = this.modalBounds()
    this.dropdown.classList.add("hidden")
    this.trigger.setAttribute("aria-expanded", "false")
    if (this.chevron) this.chevron.style.transform = ""
    if (this.search) this.search.value = ""
    this.syncDisplay()
    this.animateModal(before)
  },
  modalBounds() {
    const modal = this.el.closest(".td-modal")
    const bounds = modal?.getBoundingClientRect()
    this.modalAnimation?.cancel()
    return bounds
  },
  animateModal(before) {
    const modal = this.el.closest(".td-modal")
    if (!modal || !before || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return
    const after = modal.getBoundingClientRect()
    if (Math.abs(before.height - after.height) < 1) return
    // Animate from the visible size, including when a selection reverses an opening.
    this.modalAnimation = modal.animate(
      [{height: `${before.height}px`}, {height: `${after.height}px`}],
      {duration: 300, easing: "cubic-bezier(0.2, 0, 0, 1)"},
    )
  },
}
