defmodule ListenListWeb.ReleaseLive.Period do
  use ListenListWeb, :live_view
  alias ListenList.Releases
  alias ListenList.Subscribers
  alias ListenList.Subscribers.Subscriber
  alias ListenList.Utils.Time

  # Releases fetched per page, and how many pages the stream keeps in the DOM.
  @per_page 20
  @window_pages 3

  @impl true
  def mount(%{"start" => _start, "end" => _end, "period" => _period}, _session, socket) do
    {:ok,
     socket
     |> assign(
       period: nil,
       start_date: nil,
       end_date: nil,
       # Pages the stream holds: the window is first_page..first_page+2.
       first_page: 1,
       last_page: 1,
       # The window the DOM currently holds, mirrored in the URL (`page`) so a
       # back navigation rebuilds the same window instead of starting over.
       window_cursor: nil,
       start_of_releases?: true,
       end_of_releases?: false,
       release: nil,
       subscribe_modal?: false,
       subscribe_form: new_subscribe_form()
     )}
  end

  # Redirect home if we don't have the correct params
  def mount(_params, _session, socket) do
    {:ok, redirect(socket, to: "/")}
  end

  @impl true
  def handle_params(%{"start" => start, "end" => end_, "period" => period} = params, _url, socket) do
    cursor = parse_page(params["page"])

    bounds = %{
      period: String.to_atom(period),
      start_date: Timex.parse!(start, "{ISOdate}"),
      end_date: Timex.parse!(end_, "{ISOdate}")
    }

    # The cursor only mirrors the window we already hold: this is the patch our
    # own pagination pushed, so there is nothing to load. Anything else — a
    # window that was never built, or one for different bounds — is rebuilt, or
    # the new heading would be rendered on top of the previous period's cards.
    if same_window?(socket, bounds, cursor) do
      {:noreply, socket}
    else
      {:noreply, socket |> assign(bounds) |> build_window(cursor)}
    end
  end

  defp same_window?(socket, bounds, cursor) do
    assigns = socket.assigns

    assigns.window_cursor != nil and
      assigns.window_cursor == cursor and
      assigns.period == bounds.period and
      assigns.start_date == bounds.start_date and
      assigns.end_date == bounds.end_date
  end

  # Older releases, appended below the window.
  @impl true
  def handle_event("next_page", _params, socket) do
    if socket.assigns.end_of_releases? do
      {:noreply, socket}
    else
      {:noreply, socket |> load_page(socket.assigns.last_page + 1, :append) |> sync_cursor()}
    end
  end

  # Newer releases, prepended above the window. Only pages that were dropped
  # from the window are fetched again — never one that is already on screen.
  def handle_event("prev_page", _params, socket) do
    if socket.assigns.first_page > 1 do
      {:noreply, socket |> load_page(socket.assigns.first_page - 1, :prepend) |> sync_cursor()}
    else
      {:noreply, socket}
    end
  end

  def handle_event("show_release_modal", %{"id" => id}, socket) do
    release = Releases.get_release!(id)
    {:noreply, assign(socket, release: release)}
  end

  def handle_event("hide_release_modal", _params, socket) do
    {:noreply, assign(socket, release: nil)}
  end

  def handle_event("show_subscribe_modal", _params, socket) do
    {:noreply, assign(socket, subscribe_modal?: true, subscribe_form: new_subscribe_form())}
  end

  def handle_event("hide_subscribe_modal", _params, socket) do
    {:noreply, assign(socket, subscribe_modal?: false)}
  end

  def handle_event("create_subscriber", %{"subscriber" => subscriber_params}, socket) do
    case Subscribers.create_subscriber_and_send_confirmation_email(subscriber_params) do
      {:ok, _subscriber} ->
        {:noreply,
         socket
         |> assign(subscribe_modal?: false, subscribe_form: new_subscribe_form())
         |> put_flash(:info, "We've sent you a confirmation email.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(subscribe_form: to_form(changeset, as: :subscriber))
         |> put_flash(:error, "Please check the highlighted fields and try again.")}

      {:error, _reason} ->
        {:noreply,
         put_flash(socket, :error, "Looks like something went wrong, please try again.")}
    end
  end

  defp new_subscribe_form(attrs \\ %{}) do
    %Subscriber{}
    |> Subscribers.change_subscriber(attrs)
    |> to_form(as: :subscriber)
  end

  # Builds the whole stream from a cursor: the page window starting at
  # `first_page`. Used on mount and whenever the URL asks for a different
  # window than the one on screen (back/forward navigation, period links).
  defp build_window(socket, first_page) do
    first_page = max(first_page || 1, 1)
    last_page = first_page + @window_pages - 1

    pages = Enum.map(first_page..last_page, &{&1, fetch_page(socket, &1)})
    {_page, last_items} = List.last(pages)
    releases = Enum.flat_map(pages, fn {_page, releases} -> releases end)

    socket
    |> assign(
      first_page: first_page,
      last_page: last_page,
      window_cursor: first_page,
      start_of_releases?: first_page == 1,
      end_of_releases?: length(last_items) < @per_page
    )
    |> stream(:releases, releases, reset: true, at: -1, limit: -stream_limit())
  end

  # Fetches one page and streams it, keeping the page window in sync with what
  # the stream actually holds: a negative limit prunes the top of the container
  # (append), a positive one prunes the bottom (prepend).
  defp load_page(socket, page, :append) do
    case fetch_page(socket, page) do
      [] ->
        assign(socket, end_of_releases?: true)

      releases ->
        socket
        |> assign(last_page: page, end_of_releases?: length(releases) < @per_page)
        |> trim_window(:append)
        |> stream(:releases, releases, at: -1, limit: -stream_limit())
    end
  end

  defp load_page(socket, page, :prepend) do
    case fetch_page(socket, page) do
      [] ->
        assign(socket, start_of_releases?: true)

      releases ->
        socket
        |> assign(first_page: page, start_of_releases?: page == 1)
        |> trim_window(:prepend)
        |> stream(:releases, Enum.reverse(releases), at: 0, limit: stream_limit())
    end
  end

  defp fetch_page(socket, page) do
    %{start_date: start_date, end_date: end_date} = socket.assigns

    Releases.list_releases_for_period(
      start_date,
      end_date,
      @per_page,
      (page - 1) * @per_page
    )
  end

  defp trim_window(socket, direction) do
    %{first_page: first_page, last_page: last_page} = socket.assigns

    if last_page - first_page + 1 > @window_pages do
      case direction do
        :append -> assign(socket, first_page: first_page + 1)
        :prepend -> assign(socket, last_page: last_page - 1)
      end
    else
      socket
    end
  end

  # Mirror the window in the URL so a back navigation rebuilds exactly this
  # window (and the browser can restore the scroll position). Replacing the
  # history entry keeps one entry per page instead of one per scroll.
  defp sync_cursor(socket) do
    first_page = socket.assigns.first_page
    socket = assign(socket, window_cursor: first_page)

    %{period: period, start_date: start_date, end_date: end_date} = socket.assigns

    push_patch(socket,
      to:
        ~p"/releases?period=#{period}&start=#{Time.iso_date(start_date)}&end=#{Time.iso_date(end_date)}&page=#{first_page}",
      replace: true
    )
  end

  defp parse_page(nil), do: nil

  defp parse_page(page) when is_binary(page) do
    case Integer.parse(page) do
      {page, ""} when page > 0 -> page
      _ -> nil
    end
  end

  defp stream_limit, do: @per_page * @window_pages
end
