defmodule ListenListWeb.ReleaseLive.Period do
  use ListenListWeb, :live_view
  alias ListenList.Releases
  alias ListenList.Subscribers

  # Releases fetched per page, and how many pages the stream keeps in the DOM.
  @per_page 20
  @window_pages 3

  @impl true
  def mount(%{"start" => start, "end" => end_, "period" => period}, _session, socket) do
    start_date = Timex.parse!(start, "{ISOdate}")
    end_date = Timex.parse!(end_, "{ISOdate}")

    {:ok,
     socket
     |> assign(
       period: String.to_atom(period),
       start_date: start_date,
       end_date: end_date,
       first_page: 1,
       last_page: 1,
       start_of_releases?: true,
       end_of_releases?: false,
       release: nil,
       subscribe_modal?: false
     )
     |> load_page(1, :replace)}
  end

  # Redirect home if we don't have the correct params
  def mount(_params, _session, socket) do
    {:ok, redirect(socket, to: "/")}
  end

  # Older releases, appended below the window.
  @impl true
  def handle_event("next_page", _params, socket) do
    if socket.assigns.end_of_releases? do
      {:noreply, socket}
    else
      {:noreply, load_page(socket, socket.assigns.last_page + 1, :append)}
    end
  end

  # Newer releases, prepended above the window. Only the pages that were
  # dropped from the stream window are fetched again — never a page that is
  # already on screen.
  def handle_event("prev_page", _params, socket) do
    if socket.assigns.first_page > 1 do
      {:noreply, load_page(socket, socket.assigns.first_page - 1, :prepend)}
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
    {:noreply, assign(socket, subscribe_modal?: true)}
  end

  def handle_event("hide_subscribe_modal", _params, socket) do
    {:noreply, assign(socket, subscribe_modal?: false)}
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

  # Fetches one page and streams it, keeping the page window in sync with what
  # the stream actually holds. `first_page`/`last_page` describe the pages in
  # the DOM (at most @window_pages of them), which is what decides whether a
  # previous page can be loaded at all.
  defp load_page(socket, page, :replace) do
    case fetch_page(socket, page) do
      [] ->
        socket
        |> assign(first_page: page, last_page: page, end_of_releases?: true)
        |> stream(:releases, [], reset: true)

      releases ->
        socket
        |> assign(
          first_page: page,
          last_page: page,
          start_of_releases?: page == 1,
          end_of_releases?: length(releases) < @per_page
        )
        |> stream(:releases, releases, at: -1, limit: -stream_limit())
    end
  end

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

  # The stream keeps at most @window_pages pages: a negative limit prunes from
  # the top of the container after an append, a positive one prunes from the
  # bottom after a prepend. Mirror that here so the page window stays true.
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

  defp stream_limit, do: @per_page * @window_pages
end
