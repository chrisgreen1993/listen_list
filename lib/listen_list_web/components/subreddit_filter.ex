defmodule ListenListWeb.Components.SubredditFilter do
  @moduledoc """
  Subreddit filter toggles shown above the release feeds.

  The selected subreddits are mirrored in the `subreddits` URL param, where no
  param means all subreddits are selected and `none` means none are.
  """
  use Phoenix.Component

  alias ListenList.Reddit.API

  @doc "The subreddits available to filter by, in display order."
  def all, do: API.subreddit_names()

  @doc "Parses the `subreddits` URL param into the selected subreddits."
  def parse(nil), do: all()
  def parse("none"), do: []
  def parse(""), do: []

  def parse(param) when is_binary(param) do
    selected = param |> String.split(",", trim: true) |> MapSet.new()
    Enum.filter(all(), &MapSet.member?(selected, &1))
  end

  def parse(_), do: all()

  @doc "Encodes the selected subreddits as a URL param, or nil for the default all-selected state."
  def to_param(selected) do
    cond do
      selected == all() -> nil
      selected == [] -> "none"
      true -> Enum.join(selected, ",")
    end
  end

  @doc "Adds or removes a subreddit from the selection, keeping display order."
  def toggle(selected, subreddit) do
    if subreddit in selected do
      List.delete(selected, subreddit)
    else
      Enum.filter(all(), &(&1 == subreddit or &1 in selected))
    end
  end

  @doc "The subreddits option for release queries; all selected means no subreddit filter."
  def query_subreddits(selected), do: if(selected == all(), do: nil, else: selected)

  attr :selected, :list, required: true

  def subreddit_filter(assigns) do
    assigns = assign(assigns, subreddits: all())

    ~H"""
    <nav class="flex flex-wrap items-center gap-2.5 pt-3" aria-label="Filter by subreddit">
      <button
        :for={subreddit <- @subreddits}
        type="button"
        phx-click="toggle_subreddit"
        phx-value-subreddit={subreddit}
        aria-pressed={to_string(subreddit in @selected)}
        class={chip_class(subreddit in @selected)}
      >
        r/{subreddit}
      </button>
      <span
        :if={@selected == []}
        class="font-mono text-[10.5px] font-bold uppercase tracking-[0.08em] text-accent"
      >
        Select a subreddit to see releases
      </span>
    </nav>
    """
  end

  defp chip_class(selected?) do
    [
      "cursor-pointer rounded-none border-2 border-ink px-3 py-1.5 font-mono text-[11px] font-bold uppercase tracking-[0.05em] transition-[transform,box-shadow,background-color] duration-150 hover:-translate-x-px hover:-translate-y-px focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent",
      if(selected?,
        do: "bg-sun text-ink shadow-sticker",
        else: "border-dashed bg-paper text-muted hover:bg-cream"
      )
    ]
  end
end
