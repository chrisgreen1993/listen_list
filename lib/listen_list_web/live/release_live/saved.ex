defmodule ListenListWeb.ReleaseLive.Saved do
  use ListenListWeb, :live_view

  alias ListenList.Releases
  alias ListenList.SavedReleases
  alias ListenListWeb.ReleaseLive.SaveEvents

  @per_page 20
  @window_pages 3
  @window_size @per_page * @window_pages

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       window: [],
       window_cursor: nil,
       url_cursor: nil,
       has_newer?: false,
       has_older?: false,
       saved_ids: MapSet.new(),
       account_modal: nil,
       release: nil
     )
     |> stream_configure(:releases, dom_id: &"saved-#{&1.id}")}
  end

  @impl true
  def handle_params(params, _url, socket) do
    cursor = parse_cursor(params["before"])

    cond do
      same_window?(socket, cursor) ->
        {:noreply, socket}

      cursor != nil ->
        {:noreply, socket |> assign(:url_cursor, cursor) |> restore_window(cursor)}

      true ->
        {:noreply, socket |> assign(:url_cursor, nil) |> load_newest()}
    end
  end

  @impl true
  def handle_event("next_page", _params, socket) do
    %{window: window, has_older?: has_older?} = socket.assigns

    if not has_older? or window == [] do
      {:noreply, socket}
    else
      last = List.last(window)
      fetched = list_entries(socket, limit: @per_page + 1, before: last.cursor)
      {batch, extra} = Enum.split(fetched, @per_page)

      socket =
        case batch do
          [] ->
            assign(socket, has_older?: false)

          _ ->
            combined = window ++ batch
            {dropped, window} = drop_leading(combined, @window_size)

            socket
            |> assign(
              window: window,
              has_older?: extra != [],
              has_newer?: socket.assigns.has_newer? or dropped != []
            )
            |> merge_saved_ids(batch)
            |> stream(:releases, releases(batch), at: -1, limit: -@window_size)
        end

      {:noreply, sync_cursor(socket)}
    end
  end

  def handle_event("prev_page", _params, socket) do
    %{window: window, has_newer?: has_newer?} = socket.assigns

    if not has_newer? or window == [] do
      {:noreply, socket}
    else
      first = hd(window)
      fetched = list_entries(socket, limit: @per_page + 1, newer_than: first.cursor)

      {batch, has_more_newer?} =
        case length(fetched) do
          21 ->
            {Enum.drop(fetched, 1), true}

          _ ->
            {fetched, false}
        end

      socket =
        case batch do
          [] ->
            assign(socket, has_newer?: false)

          _ ->
            combined = batch ++ window
            {window, dropped} = Enum.split(combined, @window_size)

            socket
            |> assign(
              window: window,
              has_newer?: has_more_newer?,
              has_older?: socket.assigns.has_older? or dropped != []
            )
            |> merge_saved_ids(batch)
            |> stream(:releases, batch |> Enum.reverse() |> releases(),
              at: 0,
              limit: @window_size
            )
        end

      {:noreply, sync_cursor(socket)}
    end
  end

  def handle_event("toggle_save", %{"id" => id}, socket) do
    case SaveEvents.handle_toggle(socket, id) do
      {:noreply, socket, {:updated, release, true}} ->
        {:noreply, socket |> insert_saved_release(release) |> sync_cursor()}

      {:noreply, socket, {:updated, release, false}} ->
        {:noreply, socket |> remove_saved_release(release) |> sync_cursor()}

      {:noreply, socket, nil} ->
        {:noreply, socket}
    end
  end

  def handle_event("show_account_modal", _params, socket) do
    {:noreply, assign(socket, :account_modal, %{release_id: nil, pending_release: nil})}
  end

  def handle_event("hide_account_modal", _params, socket) do
    {:noreply, assign(socket, :account_modal, nil)}
  end

  def handle_event("show_release_modal", %{"id" => id}, socket) do
    case SavedReleases.validate_release_id(id) do
      {:ok, id} ->
        {:noreply, assign(socket, :release, Releases.get_public_release(id))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "That release isn't available anymore.")}
    end
  end

  def handle_event("hide_release_modal", _params, socket) do
    {:noreply, assign(socket, :release, nil)}
  end

  defp same_window?(socket, cursor) do
    assigns = socket.assigns
    assigns.window != [] and same_cursor?(assigns.url_cursor, cursor)
  end

  defp restore_window(socket, cursor) do
    fetched = list_entries(socket, limit: @window_size + 1, starting_at: cursor)
    {window, extra} = Enum.split(fetched, @window_size)

    case window do
      [] ->
        load_newest(socket)

      _ ->
        has_newer? = list_entries(socket, limit: 1, newer_than: hd(window).cursor) != []

        socket
        |> assign(
          window: window,
          window_cursor: hd(window).cursor,
          has_newer?: has_newer?,
          has_older?: extra != []
        )
        |> replace_saved_ids(window)
        |> stream(:releases, releases(window), reset: true, limit: @window_size)
    end
  end

  defp load_newest(socket) do
    fetched = list_entries(socket, limit: @window_size + 1)
    {window, extra} = Enum.split(fetched, @window_size)

    socket
    |> assign(
      window: window,
      window_cursor: cursor_of(window),
      has_newer?: false,
      has_older?: extra != []
    )
    |> replace_saved_ids(window)
    |> stream(:releases, releases(window), reset: true, limit: @window_size)
  end

  defp remove_saved_release(socket, release) do
    window = Enum.reject(socket.assigns.window, &(&1.release.id == release.id))
    socket = socket |> assign(:window, window) |> stream_delete(:releases, release)

    case window do
      [] -> refill_window(socket)
      _ -> assign(socket, :window_cursor, hd(window).cursor)
    end
  end

  defp refill_window(socket) do
    socket = load_newest(socket)

    if socket.assigns.window == [] do
      assign(socket, has_newer?: false, has_older?: false)
    else
      socket
    end
  end

  defp insert_saved_release(socket, release) do
    entry = SavedReleases.saved_release_entry(socket.assigns.current_scope, release.id)

    cond do
      is_nil(entry) ->
        socket

      Enum.any?(socket.assigns.window, &(&1.release.id == release.id)) ->
        stream_insert(socket, :releases, release, update_only: true)

      # Away from the newest end, leave the viewport alone: the new save is
      # newer than the top cursor and will be fetched when scrolling upwards.
      socket.assigns.has_newer? ->
        socket

      true ->
        combined = [entry | socket.assigns.window]
        {window, dropped} = Enum.split(combined, @window_size)

        socket
        |> assign(
          window: window,
          window_cursor: hd(window).cursor,
          has_newer?: false,
          has_older?: socket.assigns.has_older? or dropped != []
        )
        |> stream_insert(:releases, release, at: 0, limit: @window_size)
    end
  end

  defp merge_saved_ids(socket, entries) do
    ids = Enum.map(entries, & &1.release.id)
    saved_ids = SavedReleases.saved_release_ids(socket.assigns.current_scope, ids)
    assign(socket, :saved_ids, MapSet.union(socket.assigns.saved_ids, saved_ids))
  end

  defp replace_saved_ids(socket, entries) do
    ids = Enum.map(entries, & &1.release.id)

    assign(
      socket,
      :saved_ids,
      SavedReleases.saved_release_ids(socket.assigns.current_scope, ids)
    )
  end

  # Keep the cursor that rebuilds this window at the top of the list. When the
  # newest window is shown there is nothing above it, so the URL has no cursor.
  defp sync_cursor(socket) do
    desired =
      case socket.assigns.window do
        [first | _] -> if socket.assigns.has_newer?, do: first.cursor, else: nil
        [] -> nil
      end

    socket = assign(socket, :window_cursor, cursor_of(socket.assigns.window))

    if same_cursor?(desired, socket.assigns.url_cursor) do
      socket
    else
      path =
        if desired do
          ~p"/saved?#{[before: encode_cursor(desired)]}"
        else
          ~p"/saved"
        end

      socket
      |> assign(:url_cursor, desired)
      |> push_patch(to: path, replace: true)
    end
  end

  defp drop_leading(list, count) do
    if length(list) > count do
      Enum.split(list, length(list) - count)
    else
      {[], list}
    end
  end

  defp releases(entries), do: Enum.map(entries, & &1.release)
  defp cursor_of([]), do: nil
  defp cursor_of([%{cursor: cursor} | _]), do: cursor

  defp list_entries(socket, opts) do
    SavedReleases.list_saved_release_entries(socket.assigns.current_scope, opts)
  end

  defp parse_cursor(value) when is_binary(value) and byte_size(value) == 16 do
    with {:ok, <<microseconds::signed-64, saved_id::unsigned-32>>} <-
           Base.url_decode64(value, padding: false),
         true <- saved_id >= 1,
         {:ok, inserted_at} <- DateTime.from_unix(microseconds, :microsecond),
         true <- inserted_at.year in 1..9999 do
      {inserted_at, saved_id}
    else
      _ -> nil
    end
  end

  defp parse_cursor(_value), do: nil

  defp encode_cursor({inserted_at, saved_id}) do
    microseconds = DateTime.to_unix(inserted_at, :microsecond)

    Base.url_encode64(
      <<microseconds::signed-64, saved_id::unsigned-32>>,
      padding: false
    )
  end

  defp same_cursor?(nil, nil), do: true
  defp same_cursor?(nil, _cursor), do: false
  defp same_cursor?(_cursor, nil), do: false

  defp same_cursor?({left_time, left_id}, {right_time, right_id}) do
    left_id == right_id and DateTime.compare(left_time, right_time) == :eq
  end
end
