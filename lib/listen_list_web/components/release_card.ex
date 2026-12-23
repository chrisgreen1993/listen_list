defmodule ListenListWeb.Components.ReleaseCard do
  use Phoenix.Component

  attr :release, :map
  attr :on_click, :string
  attr :lazy_load?, :boolean, default: false
  attr :rest, :global

  def release_card(assigns) do
    assigns = assign(assigns, :new?, new_release?(assigns.release))

    ~H"""
    <article
      class="group rotate-0 border-2 border-ink bg-paper p-2 shadow-sticker-lg transition-[transform,box-shadow] duration-200 hover:!rotate-0 hover:-translate-x-0.5 hover:-translate-y-0.5 hover:shadow-card-hover sm:p-2.5 sm:shadow-card [&:nth-child(5n+1)]:-rotate-[0.5deg] [&:nth-child(5n+2)]:rotate-[0.45deg] [&:nth-child(5n+3)]:-rotate-[0.3deg] [&:nth-child(5n+4)]:rotate-[0.55deg] [&:nth-child(5n+5)]:-rotate-[0.45deg]"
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
                alt={"#{@release.album} by #{@release.artist}"}
              />
            <% else %>
              <div
                class="h-full w-full bg-cream bg-[repeating-linear-gradient(135deg,rgba(23,19,15,0.1)_0_2px,transparent_2px_12px)]"
                aria-hidden="true"
              >
              </div>
            <% end %>
          </div>
          <span
            :if={@new?}
            class="absolute -right-[11px] -top-[11px] z-[2] grid h-[42px] w-[42px] rotate-[9deg] place-items-center rounded-full border-2 border-ink bg-sun font-display text-[13px] uppercase leading-none tracking-[0.02em] text-ink shadow-sticker-sm sm:h-[50px] sm:w-[50px] sm:text-[15px]"
          >
            New!
          </span>
        </div>
        <div class="px-1 pb-1 pt-3">
          <p class="m-0 text-[11px] font-extrabold uppercase leading-[1.45] tracking-[0.1em] text-muted">
            {@release.artist}
          </p>
          <h2 class="mb-2.5 mt-1 text-xl font-extrabold leading-[1.08] tracking-[-0.02em] transition-colors duration-150 group-hover:text-accent">
            {@release.album}
          </h2>
          <p class="m-0 flex">
            <span class="border-[1.5px] border-ink bg-cream px-[7px] py-[3px] font-mono text-[9.5px] font-bold uppercase tracking-[0.04em]">
              {Calendar.strftime(@release.post_created_at, "%a, %d %b %Y")}
            </span>
          </p>
        </div>
      </.link>
    </article>
    """
  end

  defp new_release?(release) do
    case Map.get(release, :post_created_at) do
      %DateTime{} = post_created_at ->
        DateTime.diff(DateTime.utc_now(), post_created_at, :day) <= 7

      _ ->
        false
    end
  end
end
