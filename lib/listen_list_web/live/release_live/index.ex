defmodule ListenListWeb.ReleaseLive.Index do
  use ListenListWeb, :live_view

  alias ListenList.Releases
  alias ListenList.Subscribers
  alias ListenList.Utils.Time

  # Periods fetched per window, and how many periods the stream keeps in the DOM.
  @max_periods 5
  @window_periods 15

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

    {:noreply,
     socket
     |> assign(
       selected_period: period,
       max_per_period: max_per_period,
       latest_period: latest_period
     )
     # The stream is replaced when the period changes, as all the data is new
     |> load_periods(latest_period, :replace)}
  end

  # Older periods, appended below the window.
  @impl true
  def handle_event("next_periods", _params, socket) do
    %{window: window, selected_period: period} = socket.assigns

    if socket.assigns.end_of_releases? or window == [] do
      {:noreply, socket}
    else
      end_date = Timex.shift(List.last(window), [{period_unit(period), -1}])
      {:noreply, load_periods(socket, end_date, :append)}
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
      {:noreply, load_periods(socket, end_date, :prepend)}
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
        max_periods: max_periods
      )

    ends = Enum.map(periods, & &1.period_end)

    case {direction, periods} do
      {:replace, []} ->
        socket
        |> assign(window: [], start_of_releases?: false, end_of_releases?: true)
        |> stream(:releases, [], reset: true)

      {:replace, _} ->
        socket
        |> assign(
          window: ends,
          start_of_releases?: newest_loaded?(ends, latest_period),
          end_of_releases?: false
        )
        |> stream(:releases, periods, at: -1, limit: -@window_periods)

      {:append, []} ->
        assign(socket, end_of_releases?: true)

      {:prepend, []} ->
        assign(socket, start_of_releases?: true)

      {:append, _} ->
        window = Enum.take(window ++ ends, -@window_periods)

        socket
        |> assign(
          window: window,
          start_of_releases?: newest_loaded?(window, latest_period),
          end_of_releases?: false
        )
        |> stream(:releases, periods, at: -1, limit: -@window_periods)

      {:prepend, _} ->
        window = Enum.take(ends ++ window, @window_periods)

        socket
        |> assign(
          window: window,
          start_of_releases?: newest_loaded?(window, latest_period),
          end_of_releases?: false
        )
        |> stream(:releases, Enum.reverse(periods), at: 0, limit: @window_periods)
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
