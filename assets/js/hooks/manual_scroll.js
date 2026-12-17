export const ManualScroll = {
  mounted() {
    this.scrollport = this.el.closest(".td-ct")
    const sections = [...this.el.querySelectorAll(".td-manual-section")]
    const links = [...this.el.querySelectorAll("#manual-contents a")]
    let current = -2

    const update = () => {
      this.frame = null
      const {scrollTop, scrollHeight, clientHeight} = this.scrollport
      const top = this.scrollport.getBoundingClientRect().top
      let active = sections.findLastIndex(section => {
        const margin = parseFloat(getComputedStyle(section).scrollMarginTop)
        return section.getBoundingClientRect().top <= top + margin + 2
      })

      if (scrollTop > 0 && scrollTop + clientHeight >= scrollHeight - 2) {
        active = sections.length - 1
      }

      if (active === current) return
      current = active

      for (const link of links) {
        const index = sections.findIndex(section => "#" + section.id === link.hash)
        if (index === active) {
          link.setAttribute("aria-current", "location")
        } else {
          link.removeAttribute("aria-current")
        }
      }
    }

    this.scheduleUpdate = () => {
      if (this.frame == null) this.frame = requestAnimationFrame(update)
    }

    this.scrollport.addEventListener("scroll", this.scheduleUpdate, {passive: true})
    this.resizeObserver = new ResizeObserver(this.scheduleUpdate)
    this.resizeObserver.observe(this.el)
    this.resizeObserver.observe(this.scrollport)
    this.scheduleUpdate()
  },

  destroyed() {
    this.scrollport.removeEventListener("scroll", this.scheduleUpdate)
    this.resizeObserver.disconnect()
    cancelAnimationFrame(this.frame)
  }
}
