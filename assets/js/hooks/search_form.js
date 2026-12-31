export const SearchForm = {
  mounted() {
    this.el.addEventListener("submit", event => {
      const input = this.el.querySelector("input[name='q']")
      if (!input) return

      if (!input.checkValidity()) {
        event.preventDefault()
        input.focus()
        return
      }

      input.value = input.value.trim()
    })
  }
}
