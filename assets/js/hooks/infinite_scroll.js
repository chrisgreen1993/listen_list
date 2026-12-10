// Infinite scroll for the releases feed, replacing Phoenix's built-in
// phx-viewport-top / phx-viewport-bottom hooks.
//
// The feed wrapper carries data-phx-hook="InfiniteScroll" plus the names of
// the events to push:
//
//   data-next — pushed when the bottom sentinel nears the viewport
//   data-prev — pushed when the top sentinel reaches the viewport
//
// Sentinels (data-role="top-sentinel" / "bottom-sentinel") sit inside the
// wrapper but outside the phx-update="stream" list, so stream operations
// never move or trim them. There are no trigger paddings and no
// scrollIntoView calls: loads are triggered by an IntersectionObserver, and
// the viewport is kept stable by re-pinning the card that sits at its top
// edge whenever the stream is patched — appends, prepends and the stream
// limit's trims all change the content above the viewport, and the pin
// compensates so nothing under the user's eyes moves.

// How far ahead of the viewport the bottom sentinel triggers a load.
const BUFFER_PX = 1200

export const InfiniteScroll = {
  mounted() {
    this.streamEl = this.el.querySelector('[phx-update="stream"]')
    this.topSentinel = this.el.querySelector('[data-role="top-sentinel"]')
    this.bottomSentinel = this.el.querySelector('[data-role="bottom-sentinel"]')
    this.pendingDown = false
    this.pendingUp = false
    this.anchor = null

    // The feed keeps the viewport still itself (see refreshAnchor/onStreamPatched),
    // so the browser's scroll anchoring must be off: it would apply the same
    // correction a second time and throw the reader backwards. It has to be
    // disabled on the scroll container (the document), because anchoring picks
    // its anchor node from anywhere in the page — excluding only the feed would
    // let a header above it be the anchor and reintroduce the double correction.
    this.previousOverflowAnchor = document.documentElement.style.overflowAnchor
    document.documentElement.style.overflowAnchor = "none"

    this.refreshAnchor()

    this.onScroll = () => this.refreshAnchor()
    window.addEventListener("scroll", this.onScroll, {passive: true})

    this.observer = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue
          if (entry.target === this.bottomSentinel) this.load("down")
          else if (entry.target === this.topSentinel) this.load("up")
        }
      },
      // The top sentinel gets the same margin as the bottom one: it only
      // becomes intersecting when the loaded content is exhausted, and the
      // margin just lets the load start a little before the user hits the
      // edge. The server omits data-prev when there is nothing above to
      // load, so the margin can never fire a needless request.
      {rootMargin: `${BUFFER_PX}px 0px ${BUFFER_PX}px 0px`}
    )
    if (this.bottomSentinel) this.observer.observe(this.bottomSentinel)
    if (this.topSentinel) this.observer.observe(this.topSentinel)

    // Stream patches do not necessarily re-render the wrapper element, so
    // the hook's updated() callback is not reliable. Watch the stream
    // element directly instead: re-pin the viewport after every patch, then
    // keep loading while a sentinel is still inside the buffer (short first
    // page, tall viewport).
    this.mutationObserver = new MutationObserver(() => this.onStreamPatched())
    this.mutationObserver.observe(this.streamEl, {childList: true})
  },

  destroyed() {
    document.documentElement.style.overflowAnchor = this.previousOverflowAnchor || ""
    window.removeEventListener("scroll", this.onScroll)
    this.observer?.disconnect()
    this.mutationObserver?.disconnect()
  },

  // Remember the first stream item crossing the viewport's top edge. When a
  // patch moves it in document space (trim or prepend above the viewport)
  // we scroll by the same delta, so the user's view does not jump.
  refreshAnchor() {
    for (const child of this.streamEl.children) {
      const rect = child.getBoundingClientRect()
      if (rect.bottom > 0) {
        this.anchor = {el: child, docTop: rect.top + window.scrollY}
        return
      }
    }
    this.anchor = null
  },

  load(direction) {
    const attr = direction === "down" ? "data-next" : "data-prev"
    const event = this.el.getAttribute(attr)
    if (!event) return
    if (direction === "down" ? this.pendingDown : this.pendingUp) return

    this.refreshAnchor()
    if (direction === "down") this.pendingDown = true
    else this.pendingUp = true
    this.pushEvent(event)
  },

  onStreamPatched() {
    // Re-pin the viewport before the browser paints. The anchor is
    // refreshed on every scroll event, so it always reflects where the user
    // is now — this never fights their scrolling.
    if (this.anchor && this.anchor.el.isConnected) {
      const delta =
        this.anchor.el.getBoundingClientRect().top + window.scrollY - this.anchor.docTop
      if (delta !== 0) {
        window.scrollBy(0, delta)
        this.anchor.docTop += delta
      }
    }
    this.pendingDown = false
    this.pendingUp = false
    this.refreshAnchor()

    // Keep filling while a sentinel is still inside the buffer: the
    // IntersectionObserver does not re-fire when an element stays
    // intersecting across a patch.
    if (this.bottomSentinel) {
      const rect = this.bottomSentinel.getBoundingClientRect()
      if (rect.top < window.innerHeight + BUFFER_PX) this.load("down")
    }
    if (this.topSentinel) {
      const rect = this.topSentinel.getBoundingClientRect()
      if (rect.bottom > -BUFFER_PX) this.load("up")
    }
  },
}
