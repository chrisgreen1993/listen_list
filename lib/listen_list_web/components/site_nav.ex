defmodule ListenListWeb.Components.SiteNav do
  @moduledoc """
  The crate-tab period switcher and newsletter CTA shown under the masthead.
  """
  use Phoenix.Component
  use ListenListWeb, :verified_routes

  attr :period, :atom, default: :week

  attr :interactive, :boolean,
    default: false,
    doc: "when true the tabs push change_period events instead of linking to the index"

  @periods [{"Week", :week}, {"Month", :month}, {"Year", :year}]

  def site_nav(assigns) do
    assigns = assign(assigns, periods: @periods)

    ~H"""
    <nav class="flex flex-wrap items-center justify-between gap-4 pb-1.5" aria-label="Release period">
      <div class="flex flex-wrap gap-2.5">
        <%= for {label, period} <- @periods do %>
          <%= if @interactive do %>
            <button
              type="button"
              class={tab_class(@period == period)}
              phx-click="change_period"
              phx-value-period={period}
              aria-current={@period == period && "page"}
            >
              {label}
            </button>
          <% else %>
            <.link
              navigate={~p"/?period=#{period}"}
              class={tab_class(@period == period)}
              aria-current={@period == period && "page"}
            >
              {label}
            </.link>
          <% end %>
        <% end %>
      </div>
      <button
        type="button"
        class="rotate-1 cursor-pointer rounded-none border-2 border-ink bg-accent px-[18px] py-[9px] font-body text-[13px] font-extrabold uppercase leading-[1.45] tracking-[0.06em] text-paper shadow-sticker-lg transition-[transform,box-shadow] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker-xl focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent"
        phx-click="show_subscribe_modal"
      >
        Send me new music
      </button>
    </nav>
    """
  end

  defp tab_class(active?) do
    [
      "inline-block cursor-pointer rounded-none border-2 border-ink px-[18px] py-2 font-body text-[13px] font-extrabold uppercase leading-[1.45] tracking-[0.08em] shadow-sticker transition-[transform,box-shadow,background-color] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker-lg focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent",
      if(active?, do: "bg-forest text-cream", else: "bg-paper text-ink")
    ]
  end
end
