defmodule ListenListWeb.Components.ReleaseModal do
  use Phoenix.Component

  alias Phoenix.LiveView.JS
  alias ListenListWeb.Components.ReleaseEmbed
  import ListenListWeb.Components.ReleaseEmbed, only: [release_embed: 1]
  import ListenListWeb.CoreComponents
  import ListenListWeb.Components.SaveButton

  attr :release, :map
  attr :on_cancel, :string
  attr :on_toggle, :string, default: "toggle_save"
  attr :saved?, :boolean, default: false

  def release_modal(assigns) do
    assigns = assign(assigns, :embed?, ReleaseEmbed.embed?(assigns.release))

    ~H"""
    <.modal id="release-modal" show on_cancel={JS.push(@on_cancel)}>
      <h2
        id="release-modal-title"
        class="mb-2 mt-0 break-words pr-12 font-display text-[clamp(28px,4vw,40px)] font-normal uppercase leading-none tracking-[0.015em]"
      >
        {@release.album}
      </h2>
      <p
        id="release-modal-description"
        class="m-0 font-mono text-[11px] font-bold uppercase tracking-[0.08em] text-muted"
      >
        {@release.artist}
      </p>
      <p
        :if={@release.subreddit}
        id="release-modal-subreddit"
        class="mb-0 mt-2 font-mono text-[11px] font-bold uppercase tracking-[0.08em] text-muted"
      >
        from
        <a
          href={"https://reddit.com/r/#{@release.subreddit}"}
          target="_blank"
          rel="noreferrer"
          class="border-b-2 border-ink text-accent transition-colors duration-150 hover:border-accent"
        >
          r/{@release.subreddit}
        </a>
      </p>
      <div class="mt-3">
        <.save_button
          id={"save-modal-#{@release.id}"}
          release={@release}
          saved?={@saved?}
          on_toggle={@on_toggle}
        />
      </div>
      <!-- Keep the Bandcamp player at its playable width, but allow scrolling on narrow screens. -->
      <div :if={@embed?} class="mt-4 overflow-x-auto">
        <div class="flex justify-start sm:justify-center">
          <.release_embed release={@release} />
        </div>
      </div>
      <img
        :if={!@embed? && @release.thumbnail_url}
        class="mt-4 block w-full border-2 border-ink shadow-sticker-lg"
        src={@release.thumbnail_url}
        alt={@release.album}
      />
      <p class="mb-0 mt-4 font-mono text-[11px] font-bold uppercase tracking-[0.06em] text-muted">
        Links:
        <a
          href={@release.post_url}
          target="_blank"
          rel="noreferrer"
          class="border-b-2 border-ink text-accent transition-colors duration-150 hover:border-accent"
        >
          Reddit
        </a>
        |
        <a
          href={@release.url}
          target="_blank"
          rel="noreferrer"
          class="border-b-2 border-ink text-accent transition-colors duration-150 hover:border-accent"
        >
          {URI.parse(@release.url).host}
        </a>
      </p>
    </.modal>
    """
  end
end
