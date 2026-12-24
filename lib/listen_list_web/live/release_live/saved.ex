defmodule ListenListWeb.ReleaseLive.Saved do
  use ListenListWeb, :live_view

  alias ListenList.Releases
  alias ListenList.SavedReleases
  alias ListenListWeb.ReleaseLive.SaveEvents

  @per_page 20

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    candidates = SavedReleases.list_saved_release_entries(scope, limit: @per_page + 1)
    {entries, has_more?} = split_page(candidates)
    releases = Enum.map(entries, & &1.release)
    listed_ids = MapSet.new(releases, & &1.id)

    {:ok,
     socket
     |> assign(
       next_cursor: entries |> List.last() |> cursor_from_entry(),
       end_of_releases?: not has_more?,
       listed_ids: listed_ids,
       saved_ids: listed_ids,
       account_modal: nil,
       release: nil
     )
     |> stream_configure(:releases, dom_id: &"saved-#{&1.id}")
     |> stream(:releases, releases, reset: true)}
  end

  @impl true
  def handle_event("next_page", _params, socket) do
    if socket.assigns.end_of_releases? or is_nil(socket.assigns.next_cursor) do
      {:noreply, socket}
    else
      scope = socket.assigns.current_scope

      entries =
        SavedReleases.list_saved_release_entries(scope,
          limit: @per_page,
          before: socket.assigns.next_cursor
        )

      case entries do
        [] ->
          {:noreply, assign(socket, end_of_releases?: true)}

        entries ->
          releases = Enum.map(entries, & &1.release)
          ids = Enum.map(releases, & &1.id)

          {:noreply,
           socket
           |> assign(
             next_cursor: entries |> List.last() |> cursor_from_entry(),
             end_of_releases?: length(releases) < @per_page,
             listed_ids: MapSet.union(socket.assigns.listed_ids, MapSet.new(ids)),
             saved_ids: MapSet.union(socket.assigns.saved_ids, MapSet.new(ids))
           )
           |> stream(:releases, releases, at: -1)}
      end
    end
  end

  def handle_event("toggle_save", %{"id" => id}, socket) do
    case SaveEvents.handle_toggle(socket, id) do
      {:noreply, socket, {:updated, release, true}} ->
        socket = insert_saved_release(socket, release)
        {:noreply, socket}

      {:noreply, socket, {:updated, release, false}} ->
        socket =
          socket
          |> stream_delete(:releases, release)
          |> assign(listed_ids: MapSet.delete(socket.assigns.listed_ids, release.id))

        {:noreply, socket}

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
        {:noreply, assign(socket, release: Releases.get_public_release(id))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "That release isn't available anymore.")}
    end
  end

  def handle_event("hide_release_modal", _params, socket) do
    {:noreply, assign(socket, release: nil)}
  end

  defp split_page(candidates) do
    if length(candidates) > @per_page do
      {page, rest} = Enum.split(candidates, @per_page)
      {page, rest != []}
    else
      {candidates, false}
    end
  end

  defp cursor_from_entry(nil), do: nil
  defp cursor_from_entry(%{cursor: cursor}), do: cursor

  defp insert_saved_release(socket, release) do
    if MapSet.member?(socket.assigns.listed_ids, release.id) do
      stream_insert(socket, :releases, release, update_only: true)
    else
      socket
      |> assign(listed_ids: MapSet.put(socket.assigns.listed_ids, release.id))
      |> stream_insert(:releases, release, at: 0)
    end
  end
end
