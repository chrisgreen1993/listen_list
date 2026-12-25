defmodule ListenListWeb.ReleaseLive.Index do
  use ListenListWeb, :live_view

  alias ListenList.Releases
  alias ListenList.SavedReleases
  alias ListenList.Utils.Time
  alias ListenListWeb.Components.SubredditFilter
  alias ListenListWeb.PeriodParam
  alias ListenListWeb.ReleaseLive.SaveEvents

  # Periods fetched per window, and how many periods the stream keeps in the DOM.
  @max_periods 5
  @window_periods 15
  # How many extra windows a fetch may scan through when periods are sparse.
  @scan_windows 2

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       selected_period: :week,
       max_per_period: 5,
       max_periods: @max_periods,
       latest_period: nil,
       # period_end dates the stream currently holds, newest first
       window: [],
       # window top mirrored in the URL (`before`) so a back navigation
       # rebuilds the same window instead of starting from the latest periods
       window_cursor: nil,
       # how many periods a :replace load fetches: one window when starting
       # fresh, three when restoring a cursor so the document height matches
       restore_count: @max_periods,
       selected_subreddits: SubredditFilter.all(),
       subreddit_param: nil,
       start_of_releases?: true,
       end_of_releases?: false,
       release: nil,
       saved_ids: MapSet.new(),
       account_modal: nil
     )
     |> stream_configure(:releases, dom_id: &"releases-#{&1.period_end}")}
  end

  @impl true
  def handle_params(params, _url, socket) do
    period = Map.get(params, "period", "week") |> PeriodParam.parse_or_default()

    max_per_period =
      case period do
        :week -> 5
        :month -> 5
        :year -> 10
      end

    latest_period =
      DateTime.utc_now()
      |> Time.end_of_release_period(period)
      # Window boundaries are period end dates, which is what the release
      # queries are keyed on.
      |> DateTime.to_date()

    cursor = parse_date(params["before"])
    selected_subreddits = SubredditFilter.parse(params["subreddits"])
    period_changed? = socket.assigns.selected_period != period
    filter_changed? = socket.assigns.selected_subreddits != selected_subreddits

    socket =
      socket
      |> assign(
        selected_period: period,
        max_per_period: max_per_period,
        latest_period: latest_period,
        selected_subreddits: selected_subreddits,
        subreddit_param: SubredditFilter.to_param(selected_subreddits)
      )

    cond do
      # Our own pagination pushed this URL: the window is already on screen.
      not period_changed? and not filter_changed? and cursor_matches?(socket, cursor) ->
        {:noreply, socket}

      # A cursor from the URL: rebuild the window it describes (back/forward
      # navigation) with three windows of history, so the document has the
      # height it had when the browser stored the scroll position.
      cursor != nil ->
        {:noreply,
         socket
         |> assign(window_cursor: cursor, restore_count: @window_periods)
         |> load_periods(cursor, :replace)}

      # Fresh mount or period change: start at the newest periods.
      true ->
        {:noreply,
         socket
         |> assign(restore_count: @max_periods)
         |> load_periods(latest_period, :replace)}
    end
  end

  # Older periods, appended below the window.
  @impl true
  def handle_event("next_periods", _params, socket) do
    %{window: window, selected_period: period} = socket.assigns

    if socket.assigns.end_of_releases? or window == [] do
      {:noreply, socket}
    else
      end_date = Timex.shift(List.last(window), [{Time.period_unit(period), -1}])
      {:noreply, socket |> load_periods(end_date, :append) |> sync_cursor()}
    end
  end

  # Newer periods, prepended above the window. Only the blocks that were
  # dropped from the stream window are fetched again.
  def handle_event("prev_periods", _params, socket) do
    %{window: window, selected_period: period, max_periods: max_periods} = socket.assigns

    if socket.assigns.start_of_releases? or window == [] do
      {:noreply, socket}
    else
      end_date = Timex.shift(List.first(window), [{Time.period_unit(period), max_periods}])
      {:noreply, socket |> load_periods(end_date, :prepend) |> sync_cursor()}
    end
  end

  def handle_event("show_account_modal", _params, socket) do
    {:noreply, assign(socket, :account_modal, %{release_id: nil, pending_release: nil})}
  end

  def handle_event("toggle_subreddit", %{"subreddit" => subreddit}, socket) do
    selected = SubredditFilter.toggle(socket.assigns.selected_subreddits, subreddit)
    path = index_path(socket.assigns.selected_period, nil, selected)
    {:noreply, push_patch(socket, to: path)}
  end

  def handle_event("hide_account_modal", _params, socket) do
    {:noreply, assign(socket, :account_modal, nil)}
  end

  def handle_event("show_release_modal", %{"id" => id}, socket) do
    release = Releases.get_release!(id)
    {:noreply, assign(socket, release: release)}
  end

  def handle_event("toggle_save", %{"id" => id}, socket) do
    case SaveEvents.handle_toggle(socket, id) do
      {:noreply, socket, {:updated, release, _saved?}} ->
        {:noreply, refresh_period_block(socket, release)}

      {:noreply, socket, nil} ->
        {:noreply, socket}
    end
  end

  def handle_event("hide_release_modal", _params, socket) do
    {:noreply, assign(socket, release: nil)}
  end

  defp merge_saved_ids(socket, periods) do
    ids = for period <- periods, release <- period.releases, do: release.id
    saved_ids = SavedReleases.saved_release_ids(socket.assigns.current_scope, ids)

    assign(socket, :saved_ids, MapSet.union(socket.assigns.saved_ids, saved_ids))
  end

  # Reinsert only the period block that owns the toggled release, by its
  # existing stream dom_id, so pagination, window cursors and scroll stay put.
  defp refresh_period_block(socket, release) do
    %{selected_period: period, window: window, max_per_period: max_per_period} =
      socket.assigns

    period_end =
      release.post_created_at
      |> Time.end_of_release_period(period)
      |> DateTime.to_date()

    if period_end in window do
      end_date = DateTime.new!(period_end, ~T[00:00:00], "Etc/UTC")

      case Releases.list_top_releases_grouped_by_period(end_date, period,
             max_per_period: max_per_period,
             max_periods: 1,
             subreddits: SubredditFilter.query_subreddits(socket.assigns.selected_subreddits)
           ) do
        [%{period_end: ^period_end} = block] ->
          stream_insert(socket, :releases, block, update_only: true)

        _ ->
          socket
      end
    else
      socket
    end
  end

  # Fetches a period window and streams it, keeping the window bookkeeping in
  # sync with what the stream actually holds: a negative limit prunes the top of
  # the container (after an append), a positive one prunes the bottom (after a
  # prepend).
  defp load_periods(socket, end_date, direction) do
    %{
      selected_period: period,
      max_periods: max_periods,
      max_per_period: max_per_period,
      latest_period: latest_period,
      selected_subreddits: selected_subreddits,
      window: window
    } = socket.assigns

    fetch_opts = [
      max_per_period: max_per_period,
      # Restoring a cursor fetches three windows so the rebuilt document has
      # the height it had when the position was stored.
      max_periods: if(direction == :replace, do: socket.assigns.restore_count, else: max_periods),
      # A quiet stretch of periods should not end the feed: keep looking a
      # bounded number of windows further back for qualifying periods.
      scan_windows: @scan_windows,
      subreddits: SubredditFilter.query_subreddits(selected_subreddits)
    ]

    fetch = Releases.fetch_period_window(end_date, period, window, fetch_opts)
    socket = merge_saved_ids(socket, fetch.periods)

    case {direction, fetch.periods} do
      {:replace, []} ->
        # An empty feed has nothing above or below it. Marking both ends reached
        # also removes the sentinels, so the infinite-scroll hook cannot keep
        # requesting pages against a no-op window.
        socket
        |> assign(
          window: [],
          window_cursor: nil,
          start_of_releases?: true,
          end_of_releases?: true
        )
        |> stream(:releases, [], reset: true)

      {:replace, _} ->
        socket
        |> assign(
          window: fetch.ends,
          window_cursor: List.first(fetch.ends),
          # The scan started at the latest period, so anything newer than the
          # window simply has no qualifying releases: there is nothing above.
          start_of_releases?:
            newest_loaded?(fetch.ends, latest_period) or
              Date.compare(end_date, latest_period) != :lt,
          end_of_releases?: false
        )
        |> stream(:releases, fetch.periods, reset: true, at: -1, limit: -@window_periods)

      {:append, []} ->
        assign(socket, end_of_releases?: true)

      {:prepend, []} ->
        assign(socket, start_of_releases?: true)

      {:append, _} ->
        if fetch.new_ends == [] do
          assign(socket, end_of_releases?: true)
        else
          extend_window(socket, :append, fetch)
        end

      {:prepend, _} ->
        if fetch.new_ends == [] do
          assign(socket, start_of_releases?: true)
        else
          extend_window(socket, :prepend, fetch)
        end
    end
  end

  # Keeps at most @window_periods blocks — the stream limit trims the same
  # blocks from the DOM, so the window and the page stay in sync.
  #
  # Only the periods the fetch reports as new are used: a scan that steps back
  # over a gap reaches into periods that are already on screen, and prepending
  # those again would move their blocks and leave the window holding periods the
  # page no longer has (or the reverse), so the cursor and the stream limit
  # would then trim the wrong blocks.
  defp extend_window(socket, direction, %{periods: periods, new_ends: new_ends}) do
    %{window: window, latest_period: latest_period} = socket.assigns

    new_periods = Enum.filter(periods, &(&1.period_end in new_ends))
    ends = Enum.map(new_periods, & &1.period_end)

    window =
      case direction do
        :append -> Enum.take(window ++ ends, -@window_periods)
        :prepend -> Enum.take(ends ++ window, @window_periods)
      end

    socket
    |> assign(
      window: window,
      window_cursor: List.first(window),
      start_of_releases?: newest_loaded?(window, latest_period),
      end_of_releases?: false
    )
    |> stream_window(direction, new_periods)
  end

  defp stream_window(socket, :append, periods),
    do: stream(socket, :releases, periods, at: -1, limit: -@window_periods)

  defp stream_window(socket, :prepend, periods),
    do: stream(socket, :releases, Enum.reverse(periods), at: 0, limit: @window_periods)

  # The URL describes the window we already hold when it names its top, or when
  # it names nothing and we are already at the newest periods.
  defp cursor_matches?(%{assigns: %{window_cursor: nil}}, _cursor), do: false

  defp cursor_matches?(socket, cursor) do
    assigns = socket.assigns
    assigns.window_cursor == cursor or (cursor == nil and assigns.start_of_releases?)
  end

  # Mirror the window top in the URL so a back navigation rebuilds this window
  # (and the browser can restore the scroll position). Replacing the history
  # entry keeps one entry per page instead of one per scroll.
  defp sync_cursor(socket) do
    %{selected_period: period, window: window, latest_period: latest_period} = socket.assigns

    socket = assign(socket, window_cursor: List.first(window))

    before =
      if newest_loaded?(window, latest_period) or window == [] do
        nil
      else
        List.first(window)
      end

    push_patch(socket,
      to: index_path(period, before, socket.assigns.selected_subreddits),
      replace: true
    )
  end

  defp index_path(period, before, selected_subreddits) do
    params =
      [period: period]
      |> maybe_add_param(:before, before && Time.iso_date(before))
      |> maybe_add_param(:subreddits, SubredditFilter.to_param(selected_subreddits))

    ~p"/?#{params}"
  end

  defp maybe_add_param(params, _key, nil), do: params
  defp maybe_add_param(params, key, value), do: params ++ [{key, value}]

  defp parse_date(nil), do: nil

  defp parse_date(date) when is_binary(date) do
    case Date.from_iso8601(date) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  # The feed is at the newest end when the window holds the latest period.
  defp newest_loaded?([], _latest_period), do: false

  defp newest_loaded?([newest | _], latest_period),
    do: Date.compare(newest, latest_period) != :lt
end
