defmodule ListenListWeb.Components.SiteNav do
  @moduledoc """
  Period switcher, Saved and account links, and the newsletter CTA shown under
  the masthead.
  """
  use Phoenix.Component
  use ListenListWeb, :verified_routes
  import ListenListWeb.Components.AccountModal

  attr :period, :atom, default: :week

  attr :patch?, :boolean,
    default: false,
    doc: "use LiveView patch links on the index instead of navigating back to it"

  attr :current_value, :string,
    default: "page",
    values: ["page", "true"],
    doc: "aria-current value for the selected tab; detail pages mark the period as a category"

  attr :saved?, :boolean, default: false, doc: "mark the Saved page as the current page"

  attr :current_scope, :any, default: nil
  attr :account_modal, :any, default: nil

  attr :subreddit_param, :string,
    default: nil,
    doc: "subreddits URL param to keep when switching period"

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
              patch={period_path(period, @subreddit_param)}
              class={tab_class(@period == period)}
              aria-current={@period == period && @current_value}
            >
              {label}
            </.link>
          <% else %>
            <.link
              navigate={period_path(period, @subreddit_param)}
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

      <div
        :if={is_nil(@current_scope) || is_nil(@current_scope.user)}
        class="flex flex-wrap items-center gap-2.5"
      >
        <button
          id="nav-newsletter"
          type="button"
          class="rotate-1 cursor-pointer rounded-none border-2 border-ink bg-accent px-[18px] py-[9px] font-body text-[13px] font-extrabold uppercase leading-[1.45] tracking-[0.06em] text-paper shadow-sticker-lg transition-[transform,box-shadow] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker-xl focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent"
          phx-click="show_account_modal"
        >
          Send me new music
        </button>
      </div>
    </nav>
    <.account_modal
      :if={@account_modal}
      current_scope={@current_scope}
      release_id={@account_modal.release_id}
      pending_release={@account_modal.pending_release}
      on_cancel="hide_account_modal"
    />
    """
  end

  defp period_path(period, nil), do: ~p"/?period=#{period}"

  defp period_path(period, subreddit_param),
    do: ~p"/?#{[period: period, subreddits: subreddit_param]}"

  defp tab_class(active?) do
    [
      "inline-block cursor-pointer rounded-none border-2 border-ink px-[18px] py-2 font-body text-[13px] font-extrabold uppercase leading-[1.45] tracking-[0.08em] shadow-sticker transition-[transform,box-shadow,background-color] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker-lg focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent",
      if(active?, do: "bg-forest text-cream", else: "bg-paper text-ink")
    ]
  end
end
