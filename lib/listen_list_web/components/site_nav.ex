defmodule ListenListWeb.Components.SiteNav do
  @moduledoc """
  Period switcher, Search and Saved links, and the newsletter CTA shown under
  the masthead.
  """
  use Phoenix.Component
  use ListenListWeb, :verified_routes
  import ListenListWeb.Components.AccountModal
  import ListenListWeb.CoreComponents, only: [icon: 1]

  attr :period, :atom, default: :week

  attr :patch?, :boolean,
    default: false,
    doc: "use LiveView patch links on the index instead of navigating back to it"

  attr :current_value, :string,
    default: "page",
    values: ["page", "true"],
    doc: "aria-current value for the selected tab; detail pages mark the period as a category"

  attr :saved?, :boolean, default: false, doc: "mark the Saved page as the current page"
  attr :search?, :boolean, default: false, doc: "mark the Search page as the current page"
  attr :query, :string, default: "", doc: "current search term shown in the search field"

  attr :current_scope, :any, default: nil
  attr :account_modal, :any, default: nil

  @periods [{"Week", :week}, {"Month", :month}, {"Year", :year}]

  def site_nav(assigns) do
    assigns = assign(assigns, periods: @periods)

    ~H"""
    <nav
      class="flex flex-wrap items-center justify-between gap-4 pb-1.5"
      aria-label="Release navigation"
    >
      <div class="flex flex-wrap items-center gap-2.5">
        <%= for {label, period} <- @periods do %>
          <%= if @patch? do %>
            <.link
              patch={~p"/?period=#{period}"}
              class={tab_class(@period == period)}
              aria-current={@period == period && @current_value}
            >
              {label}
            </.link>
          <% else %>
            <.link
              navigate={~p"/?period=#{period}"}
              class={tab_class(@period == period)}
              aria-current={@period == period && @current_value}
            >
              {label}
            </.link>
          <% end %>
        <% end %>
        <%= if @current_scope && @current_scope.user do %>
          <.link
            id="nav-saved"
            navigate={~p"/saved"}
            class={tab_class(@saved?)}
            aria-current={@saved? && "page"}
          >
            Saved
          </.link>
        <% else %>
          <button
            id="nav-saved"
            type="button"
            phx-click="show_account_modal"
            class={tab_class(@saved?)}
          >
            Saved
          </button>
        <% end %>
      </div>

      <div class="flex flex-wrap items-center gap-2.5">
        <form
          id="release-search-form"
          phx-hook="SearchForm"
          action={~p"/search"}
          method="get"
          novalidate
          role="search"
          class="flex items-center gap-2"
        >
          <label for="release-search-query" class="sr-only">Album or artist</label>
          <input
            id="release-search-query"
            type="search"
            name="q"
            value={@query}
            placeholder="Album or artist…"
            required
            pattern=".*\S.*"
            maxlength="200"
            autocomplete="off"
            class="w-44 rounded-none border-2 border-ink bg-paper px-3 py-2.5 font-mono text-xs text-ink shadow-sticker outline-none transition-[box-shadow,border-color] duration-150 placeholder:text-[#8b8172] focus:[outline:3px_solid_#f2c14e] focus:outline-offset-2 sm:w-56"
          />
          <button
            id="nav-search"
            type="submit"
            class={tab_class(false, "bg-sun text-ink")}
            aria-current={@search? && "page"}
          >
            <span class="inline-flex items-center gap-1.5">
              <.icon name="hero-magnifying-glass-mini" class="h-3.5 w-3.5" />
              <span>Search</span>
            </span>
          </button>
        </form>
      </div>
    </nav>
    <div
      :if={is_nil(@current_scope) || is_nil(@current_scope.user)}
      class="mt-4 flex justify-center"
    >
      <button
        id="nav-newsletter"
        type="button"
        class="rotate-1 cursor-pointer rounded-none border-2 border-ink bg-accent px-7 py-3 font-body text-base font-extrabold uppercase leading-[1.45] tracking-[0.06em] text-paper shadow-sticker-lg transition-[transform,box-shadow] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker-xl focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent"
        phx-click="show_account_modal"
      >
        Discover new music
      </button>
    </div>
    <.account_modal
      :if={@account_modal}
      current_scope={@current_scope}
      release_id={@account_modal.release_id}
      pending_release={@account_modal.pending_release}
      on_cancel="hide_account_modal"
    />
    """
  end

  defp tab_class(active?, inactive_class \\ "bg-paper text-ink") do
    [
      "inline-block cursor-pointer rounded-none border-2 border-ink px-[18px] py-2 font-body text-[13px] font-extrabold uppercase leading-[1.45] tracking-[0.08em] shadow-sticker transition-[transform,box-shadow,background-color] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker-lg focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent",
      if(active?, do: "bg-forest text-cream", else: inactive_class)
    ]
  end
end
