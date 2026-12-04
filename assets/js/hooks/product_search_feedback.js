export const ProductSearchFeedback = {
  mounted() {
    this.input = this.el.querySelector("input[type=search]")
    this.page = this.el.closest(".td-list-page")
    this.onInput = () => this.sync()
    this.input.addEventListener("input", this.onInput)
    this.sync()
  },
  updated() { this.sync() },
  destroyed() {
    this.input.removeEventListener("input", this.onInput)
    if (this.page) delete this.page.dataset.searchPending
  },
  sync() {
    if (!this.page) return
    const pending = this.el.dataset.status === "loading" || this.input.value !== this.el.dataset.query
    this.page.dataset.searchPending = String(pending)
    this.page.querySelector("#manufacturer-products")?.setAttribute("aria-busy", String(pending))
  },
}
