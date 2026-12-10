defmodule ListenListWeb.ReleaseLive.Index do
  use ListenListWeb, :live_view

  alias ListenList.Releases
  alias ListenList.Subscribers
  alias ListenList.Utils.Time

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
       start_of_releases?: true,
       end_of_releases?: false,
       release: nil,
       subscribe_modal?: false
     )
     |> stream_configure(:releases, dom_id: &"releases-#{&1.period_end}")}
  end

  @impl true
  def handle_params(params, _url, socket) do
    period = Map.get(params, "period", "week") |> String.to_atom()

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
    period_changed? = socket.assigns.selected_period != period

    socket =
      socket
      |> assign(
        selected_period: period,
        max_per_period: max_per_period,
        latest_period: latest_period
      )

    cond do
      # Our own pagination pushed this URL: the window is already on screen.
      not period_changed? and cursor_matches?(socket, cursor) ->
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
      end_date = Timex.shift(List.last(window), [{period_unit(period), -1}])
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
      end_date = Timex.shift(List.first(window), [{period_unit(period), max_periods}])
      {:noreply, socket |> load_periods(end_date, :prepend) |> sync_cursor()}
    end
  end

  def handle_event("show_subscribe_modal", _params, socket) do
    {:noreply, assign(socket, subscribe_modal?: true)}
  end

  def handle_event("hide_subscribe_modal", _params, socket) do
    {:noreply, assign(socket, subscribe_modal?: false)}
  end

  def handle_event("change_period", %{"period" => period}, socket) do
    {:noreply, push_patch(socket, to: ~p"/?period=#{period}")}
  end

  def handle_event("show_release_modal", %{"id" => id}, socket) do
    release = Releases.get_release!(id)
    {:noreply, assign(socket, release: release)}
  end

  def handle_event("hide_release_modal", _params, socket) do
    {:noreply, assign(socket, release: nil)}
  end

  def handle_event("create_subscriber", %{"name" => name, "email" => email}, socket) do
    case Subscribers.create_subscriber_and_send_confirmation_email(%{
           "name" => name,
           "email" => email
         }) do
      {:ok, _subscriber} ->
        {:noreply,
         socket
         |> assign(:subscribe_modal?, false)
         |> put_flash(:info, "We've sent you a confirmation email.")}

      {:error, _reason} ->
        {:noreply,
         put_flash(socket, :error, "Looks like something went wrong, please try again.")}
    end
  end

  # Fetches the period window ending at `end_date` and streams it, keeping the
  # window bookkeeping in sync with what the stream actually holds: a negative
  # limit prunes the top of the container (after an append), a positive one
  # prunes the bottom (after a prepend).
  defp load_periods(socket, end_date, direction) do
    %{
      selected_period: period,
      max_periods: max_periods,
      max_per_period: max_per_period,
      latest_period: latest_period,
      window: window
    } = socket.assigns

    periods =
      Releases.list_top_releases_grouped_by_period(to_datetime(end_date), period,
        max_per_period: max_per_period,
        max_periods:
          if(direction == :replace, do: socket.assigns.restore_count, else: max_periods),
        # A quiet stretch of periods should not end the feed: keep looking a
        # bounded number of windows further back for qualifying periods.
        scan_windows: @scan_windows
      )

    ends = Enum.map(periods, & &1.period_end)

    case {direction, periods} do
      {:replace, []} ->
        socket
        |> assign(
          window: [],
          window_cursor: nil,
          start_of_releases?: false,
          end_of_releases?: true
        )
        |> stream(:releases, [], reset: true)

      {:replace, _} ->
        socket
        |> assign(
          window: ends,
          window_cursor: List.first(ends),
          # The scan started at the latest period, so anything newer than the
          # window simply has no qualifying releases: there is nothing above.
          start_of_releases?:
            newest_loaded?(ends, latest_period) or
              Date.compare(end_date, latest_period) != :lt,
          end_of_releases?: false
        )
        |> stream(:releases, periods, reset: true, at: -1, limit: -@window_periods)

      {:append, []} ->
        assign(socket, end_of_releases?: true)

      {:prepend, []} ->
        assign(socket, start_of_releases?: true)

      {:append, _} ->
        if new_periods(ends, window) == [] do
          assign(socket, end_of_releases?: true)
        else
          append_periods(socket, window, ends, periods, latest_period)
        end

      {:prepend, _} ->
        if new_periods(ends, window) == [] do
          assign(socket, start_of_releases?: true)
        else
          prepend_periods(socket, window, ends, periods, latest_period)
        end
    end
  end

  defp append_periods(socket, window, ends, periods, latest_period) do
    window = Enum.take(window ++ ends, -@window_periods)

    socket
    |> assign(
      window: window,
      window_cursor: List.first(window),
      start_of_releases?: newest_loaded?(window, latest_period),
      end_of_releases?: false
    )
    |> stream(:releases, periods, at: -1, limit: -@window_periods)
  end

  defp prepend_periods(socket, window, ends, periods, latest_period) do
    window = Enum.take(ends ++ window, @window_periods)

    socket
    |> assign(
      window: window,
      window_cursor: List.first(window),
      start_of_releases?: newest_loaded?(window, latest_period),
      end_of_releases?: false
    )
    |> stream(:releases, Enum.reverse(periods), at: 0, limit: @window_periods)
  end

  # Periods the fetch added that the window does not hold yet. Empty means the
  # fetch overlapped what is already on screen (a stretch with no data), so the
  # feed has reached that end instead of loading the same blocks again.
  defp new_periods(ends, window), do: Enum.reject(ends, &(&1 in window))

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

    path =
      if newest_loaded?(window, latest_period) or window == [] do
        ~p"/?period=#{period}"
      else
        ~p"/?period=#{period}&before=#{Time.iso_date(List.first(window))}"
      end

    push_patch(socket, to: path, replace: true)
  end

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

  defp period_unit(period), do: String.to_atom("#{period}s")

  # Window boundaries travel as period end dates (the release queries compare
  # against a :utc_datetime_usec column, so they need a DateTime).
  defp to_datetime(%DateTime{} = date_time), do: date_time
  defp to_datetime(%Date{} = date), do: DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
end
