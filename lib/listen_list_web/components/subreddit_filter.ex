defmodule ListenListWeb.Components.SubredditFilter do
  @moduledoc """
  Subreddit filter toggles shown above the release feeds.

  The selected subreddits are mirrored in the `subreddits` URL param, where no
  param means all subreddits are selected. At least one subreddit is always
  selected; unknown or empty values fall back to all subreddits.
  """
  use Phoenix.Component

  alias ListenList.Reddit.API

  @doc "The subreddits available to filter by, in display order."
  def all, do: API.subreddit_names()

  @doc "Parses the `subreddits` URL param into the selected subreddits."
  def parse(nil), do: all()
  def parse(""), do: all()

  def parse(param) when is_binary(param) do
    requested = param |> String.split(",", trim: true) |> MapSet.new()

    case Enum.filter(all(), &MapSet.member?(requested, &1)) do
      [] -> all()
      selected -> selected
    end
  end

  def parse(_), do: all()

  @doc "Encodes the selected subreddits as a URL param, or nil for the default all-selected state."
  def to_param(selected) do
    if selected in [[], all()], do: nil, else: Enum.join(selected, ",")
  end

  @doc "Adds or removes a subreddit from the selection, keeping display order."
  def toggle(selected, subreddit) do
    cond do
      subreddit in selected and length(selected) == 1 -> selected
      subreddit in selected -> List.delete(selected, subreddit)
      true -> Enum.filter(all(), &(&1 == subreddit or &1 in selected))
    end
  end

  @doc "The subreddits option for release queries; all selected means no subreddit filter."
  def query_subreddits(selected), do: if(selected in [[], all()], do: nil, else: selected)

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
        disabled={@selected == [subreddit]}
        title={if @selected == [subreddit], do: "At least one subreddit must stay selected"}
        aria-pressed={to_string(subreddit in @selected)}
        class={chip_class(subreddit in @selected, @selected == [subreddit])}
      >
        r/{subreddit}
      </button>
    </nav>
    """
  end

  defp chip_class(selected?, disabled?) do
    [
      "cursor-pointer rounded-none border-2 border-ink px-3 py-1.5 font-mono text-[11px] font-bold uppercase tracking-[0.05em] transition-[transform,box-shadow,background-color] duration-150 hover:-translate-x-px hover:-translate-y-px focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent disabled:cursor-not-allowed disabled:hover:translate-x-0 disabled:hover:translate-y-0",
      if(selected?,
        do: "bg-sun text-ink shadow-sticker",
        else: "border-dashed bg-paper text-muted hover:bg-cream"
      ),
      if(disabled?, do: "opacity-80")
    ]
  end
end
