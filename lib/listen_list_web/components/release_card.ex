defmodule ListenListWeb.Components.ReleaseCard do
  use Phoenix.Component
  import ListenListWeb.Components.SaveButton

  attr :release, :map
  attr :on_click, :string
  attr :on_toggle, :string, default: "toggle_save"
  attr :saved?, :boolean, default: false
  attr :lazy_load?, :boolean, default: false
  attr :rest, :global

  def release_card(assigns) do
    ~H"""
    <article
      class="group relative rotate-0 border-2 border-ink bg-paper p-2 shadow-sticker-lg transition-[transform,box-shadow] duration-200 hover:!rotate-0 hover:-translate-x-0.5 hover:-translate-y-0.5 hover:shadow-card-hover sm:p-2.5 sm:shadow-card [&:nth-child(5n+1)]:-rotate-[0.5deg] [&:nth-child(5n+2)]:rotate-[0.45deg] [&:nth-child(5n+3)]:-rotate-[0.3deg] [&:nth-child(5n+4)]:rotate-[0.55deg] [&:nth-child(5n+5)]:-rotate-[0.45deg]"
      {@rest}
    >
      <.link class="flex h-full flex-col" phx-click={@on_click} phx-value-id={@release.id}>
        <div class="relative">
          <div class="aspect-square overflow-hidden border-2 border-ink bg-cream">
            <%= if @release.thumbnail_url do %>
              <img
                loading={if @lazy_load?, do: "lazy", else: "eager"}
                class="block h-full w-full object-cover transition-transform duration-500 ease-[cubic-bezier(0.2,0.7,0.2,1)] group-hover:scale-[1.035]"
                src={@release.thumbnail_url}
                alt=""
              />
            <% else %>
              <div
                class="h-full w-full bg-cream bg-[repeating-linear-gradient(135deg,rgba(23,19,15,0.1)_0_2px,transparent_2px_12px)]"
                aria-hidden="true"
              >
              </div>
            <% end %>
          </div>
        </div>
        <div class="px-1 pb-1 pt-3">
          <p class="m-0 text-[11px] font-extrabold uppercase leading-[1.45] tracking-[0.1em] text-muted">
            {@release.artist}
          </p>
          <h2
            class="mb-2.5 mt-1 line-clamp-4 text-xl font-extrabold leading-[1.08] tracking-[-0.02em] transition-colors duration-150 group-hover:text-accent"
            title={@release.album}
          >
            {@release.album}
          </h2>
          <p class="m-0 flex flex-wrap gap-1.5">
            <span class="border-[1.5px] border-ink bg-cream px-[7px] py-[3px] font-mono text-[9.5px] font-bold uppercase tracking-[0.04em]">
              {Calendar.strftime(@release.post_created_at, "%a, %d %b %Y")}
            </span>
            <span
              :if={@release.subreddit}
              class="border-[1.5px] border-ink bg-sun px-[7px] py-[3px] font-mono text-[9.5px] font-bold uppercase tracking-[0.04em]"
            >
              r/{@release.subreddit}
            </span>
          </p>
        </div>
      </.link>
      <div class="absolute left-[13px] top-[13px] z-[3]">
        <.save_button
          id={"save-card-#{@release.id}"}
          release={@release}
          saved?={@saved?}
          on_toggle={@on_toggle}
        />
      </div>
    </article>
    """
  end
end
