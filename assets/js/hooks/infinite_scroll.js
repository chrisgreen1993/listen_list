// Infinite scroll for the releases feed, replacing Phoenix's built-in
// phx-viewport-top / phx-viewport-bottom hooks.
//
// The feed wrapper carries data-phx-hook="InfiniteScroll" plus the name of the
// event to push for each direction:
//
//   data-next — pushed when the bottom sentinel nears the viewport
//   data-prev — pushed when the top sentinel reaches the viewport
//
// Sentinels (data-role="top-sentinel" / "bottom-sentinel") sit inside the
// wrapper but outside the phx-update="stream" list, so stream operations never
// move or trim them. There are no trigger paddings and no scrollIntoView calls:
// the boundaries are checked from scroll events (and again after every patch,
// so a short first page keeps filling), and the viewport is kept stable by
// re-pinning the card at its top edge whenever a patch changes the content
// above it — appends below never move it, prepends and the stream limit's
// trims do.

// How far outside the viewport a sentinel triggers a load.
const BUFFER_PX = 1200
// Safety net: forget a pending load that never came back (server error, closed
// socket) instead of refusing to load again for the rest of the session.
const PENDING_TIMEOUT_MS = 8000

export const InfiniteScroll = {
  mounted() {
    // Set by observeStream() below; assigning it here would make observeStream
    // skip attaching the mutation observer.
    this.streamEl = null
    this.anchor = null
    // One timer per direction while a load is in flight (`down` / `up`).
    this.pending = {}
    this.boundsFrame = null
    this.syncFrame = null

    // The feed keeps the viewport still itself (see onStreamPatched), so the
    // browser's scroll anchoring must be off: it would apply the same
    // correction a second time and throw the reader backwards. It has to be
    // disabled on the scroll container (the document), because anchoring picks
    // its anchor node from anywhere in the page — excluding only the feed would
    // let a header above it be the anchor and reintroduce the double correction.
    this.previousOverflowAnchor = document.documentElement.style.overflowAnchor
    document.documentElement.style.overflowAnchor = "none"

    this.refreshAnchor()

    this.onScroll = () => {
      this.refreshAnchor()
      this.scheduleBoundsCheck()
    }
    window.addEventListener("scroll", this.onScroll, {passive: true})

    this.mutationObserver = new MutationObserver(() => this.onStreamPatched())
    this.observeStream()

    this.scheduleSync()
  },

  updated() {
    // Called while a patch may still be in flight, so resolve on the next frame.
    this.scheduleSync()
  },

  destroyed() {
    document.documentElement.style.overflowAnchor = this.previousOverflowAnchor || ""
    window.removeEventListener("scroll", this.onScroll)
    if (this.boundsFrame) cancelAnimationFrame(this.boundsFrame)
    if (this.syncFrame) cancelAnimationFrame(this.syncFrame)
    this.clearPending()
    this.setLoading(false)
    this.mutationObserver?.disconnect()
  },

  observeStream() {
    const stream = this.el.querySelector('[phx-update="stream"]')
    if (!stream || stream === this.streamEl) return

    this.mutationObserver?.disconnect()
    this.streamEl = stream
    this.mutationObserver?.observe(stream, {childList: true})
    this.refreshAnchor()
  },

  // Patches can replace the stream container, so re-resolve it instead of
  // caching it for the hook's lifetime.
  scheduleSync() {
    if (this.syncFrame) return

    this.syncFrame = requestAnimationFrame(() => {
      this.syncFrame = null
      this.observeStream()
      this.checkBounds()
    })
  },

  scheduleBoundsCheck() {
    if (this.boundsFrame) return

    this.boundsFrame = requestAnimationFrame(() => {
      this.boundsFrame = null
      this.checkBounds()
    })
  },

  // Remember the first stream item crossing the viewport's top edge. When a
  // patch moves it in document space (prepend, or a trim above the viewport)
  // we scroll by the same delta, so the user's view does not jump.
  refreshAnchor() {
    if (!this.streamEl) return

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
    const event = this.el.getAttribute(direction === "down" ? "data-next" : "data-prev")
    if (!event) return
    // Tracked per direction: one direction's patch must not make the other look
    // idle, or a feed with both sentinels in range (short first page, tall
    // viewport) pushes the second request again while it is still in flight.
    if (this.pending[direction]) return

    this.refreshAnchor()
    this.setLoading(true)
    this.pending[direction] = setTimeout(() => this.settle(direction), PENDING_TIMEOUT_MS)

    // Settle from the reply rather than from the patch: a load can legitimately
    // change nothing (the server only found periods already on screen), and the
    // reply is always sent, so one direction can neither wedge nor clear the
    // other.
    this.pushEvent(event, {}, () => this.settle(direction))
  },

  // Ends one direction's load, hides the pill once nothing is in flight, and
  // looks again: the patch may have left a sentinel within range.
  settle(direction) {
    const timer = this.pending[direction]
    if (timer === undefined) return

    clearTimeout(timer)
    delete this.pending[direction]
    if (!this.pending.down && !this.pending.up) this.setLoading(false)

    this.scheduleSync()
  },

  clearPending() {
    for (const timer of Object.values(this.pending)) clearTimeout(timer)
    this.pending = {}
  },

  // The pill lives in the wrapper; the feed only toggles it, so no layout is
  // added or removed while paginating.
  setLoading(loading) {
    const pill = this.el.querySelector('[data-role="loading"]')
    if (pill) pill.classList.toggle("hidden", !loading)
  },

  checkBounds() {
    // Query the DOM fresh: the sentinels are conditional and a patch can
    // replace them, and a detached node reports a zero rect (which would look
    // like "always in range").
    const bottom = this.el.querySelector('[data-role="bottom-sentinel"]')

    if (bottom && bottom.isConnected) {
      const rect = bottom.getBoundingClientRect()
      if (rect.top < window.innerHeight + BUFFER_PX) this.load("down")
    }

    const top = this.el.querySelector('[data-role="top-sentinel"]')

    if (top && top.isConnected) {
      const rect = top.getBoundingClientRect()
      if (rect.bottom > -BUFFER_PX) this.load("up")
    }
  },

  onStreamPatched() {
    // Pin the viewport before the browser paints. The anchor is refreshed on
    // every scroll event, so it always reflects where the user is now and this
    // never fights their scrolling.
    if (this.anchor && this.anchor.el.isConnected) {
      const delta =
        this.anchor.el.getBoundingClientRect().top + window.scrollY - this.anchor.docTop

      if (delta !== 0) {
        window.scrollBy(0, delta)
        this.anchor.docTop += delta
      }
    }

    // The flags are left alone here: a patch only proves that one direction's
    // request changed something, and the other may still be in flight. Each
    // request settles itself from its reply.
    this.refreshAnchor()

    // Keep filling while a sentinel is still in range (short first page, tall
    // viewport) on the next frame, once the rest of the wrapper is patched too.
    this.scheduleSync()
  },
}
