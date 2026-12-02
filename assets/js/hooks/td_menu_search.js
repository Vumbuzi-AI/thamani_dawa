export const TdMenuSearch = {
  mounted() {
    this.input = this.el.querySelector("[data-menu-search]")
    this.empty = this.el.querySelector("[data-menu-empty]")
    const chip = document.getElementById(this.el.id.replace("-menu-", "-chip-"))

    this.input.addEventListener("input", () => this.apply())
    this.input.addEventListener("keydown", (event) => {
      if (event.key === "Escape") {
        this.input.value = ""
        this.apply()
        chip && chip.click()
      }
      if (event.key === "Enter") {
        event.preventDefault()
        const first = this.items().find((item) => !item.hidden)
        first && first.click()
      }
    })

    chip && chip.addEventListener("click", () => {
      setTimeout(() => {
        if (!this.el.classList.contains("hidden")) {
          this.input.value = ""
          this.apply()
          this.input.focus()
        }
      }, 0)
    })
  },
  updated() {
    this.apply()
  },
  items() {
    return Array.from(this.el.querySelectorAll("button.td-menu-item"))
  },
  apply() {
    const query = this.input.value.trim().toLowerCase()
    let shown = 0
    this.items().forEach((item) => {
      const match = query === "" || item.textContent.toLowerCase().includes(query)
      item.hidden = !match
      if (match) shown += 1
    })
    if (this.empty) this.empty.hidden = shown > 0
  },
}
