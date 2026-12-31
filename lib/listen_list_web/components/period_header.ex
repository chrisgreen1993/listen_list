defmodule ListenListWeb.Components.PeriodHeader do
  use Phoenix.Component
  use ListenListWeb, :verified_routes

  attr :period, :string
  attr :period_start_date, :string
  attr :period_end_date, :string
  attr :view_all_link?, :boolean, default: false
  attr :subreddit_param, :string, default: nil

  def period_header(assigns) do
    ~H"""
    <div class="mb-[26px] mt-12 flex items-center justify-between gap-[18px] border-b-[3px] border-ink pb-3">
      <h2
        id={@period_end_date}
        class="m-0 font-display text-[clamp(24px,3.4vw,38px)] font-normal uppercase leading-none tracking-[0.02em]"
      >
        {humanize_releases_period_date(@period_start_date, @period_end_date, @period)}
      </h2>
      <%= if @view_all_link? do %>
        <% period_path =
          ~p"/releases?#{[period: @period, start: @period_start_date, end: @period_end_date] ++ if(@subreddit_param, do: [subreddits: @subreddit_param], else: [])}" %>
        <.link
          class="flex-none whitespace-nowrap border-2 border-ink bg-sun px-3 py-[5px] text-xs font-extrabold uppercase tracking-[0.06em] shadow-sticker transition-[transform,box-shadow] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker-lg focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent"
          navigate={period_path}
        >
          View all →
        </.link>
      <% end %>
    </div>
    """
  end

  defp humanize_releases_period_date(start_date, end_date, period) do
    latest_period? = Date.compare(Date.utc_today(), end_date) == :lt

    formatted_date =
      case [period, latest_period?] do
        [_period, true] ->
          "this " <> Atom.to_string(period)

        [:week, false] ->
          # The period starts on Thursday to catch releases due to timezones etc, but we want to display as Friday.
          friday = Timex.shift(start_date, days: 1)
          "for " <> Calendar.strftime(friday, "%A %d %b, %Y")

        [:month, false] ->
          "for " <> Calendar.strftime(start_date, "%B %Y")

        [:year, false] ->
          "for " <> Calendar.strftime(start_date, "%Y")
      end

    "Top releases #{formatted_date}"
  end
end
