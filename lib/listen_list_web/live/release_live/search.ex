defmodule ListenListWeb.ReleaseLive.Search do
  use ListenListWeb, :live_view

  alias ListenList.Releases
  alias ListenList.SavedReleases
  alias ListenListWeb.ReleaseLive.SaveEvents

  @limit 20
  @max_term_length 200

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, "Search Results")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = assign(socket, release: nil, account_modal: nil)

    socket =
      case normalize_query(Map.get(params, "q", "")) do
        {:ok, ""} -> assign_results(socket, "", :initial, [])
        {:ok, query} -> load_results(socket, query)
        :error -> assign_results(socket, "", :invalid, [])
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("show_release_modal", %{"id" => id}, socket) do
    with %{id: release_id} <- Enum.find(socket.assigns.releases, &(to_string(&1.id) == id)),
         %Releases.Release{} = release <- Releases.get_public_release(release_id) do
      {:noreply, assign(socket, :release, release)}
    else
      _ ->
        {:noreply, put_flash(socket, :error, "That release isn't available anymore.")}
    end
  end

  def handle_event("hide_release_modal", _params, socket) do
    {:noreply, assign(socket, :release, nil)}
  end

  def handle_event("toggle_save", %{"id" => id}, socket) do
    {:noreply, socket, _result} = SaveEvents.handle_toggle(socket, id)
    {:noreply, socket}
  end

  def handle_event("show_account_modal", _params, socket) do
    {:noreply, assign(socket, :account_modal, %{release_id: nil, pending_release: nil})}
  end

  def handle_event("hide_account_modal", _params, socket) do
    {:noreply, assign(socket, :account_modal, nil)}
  end

  defp load_results(socket, query) do
    case Releases.search_releases(query, @limit, 0) do
      [] -> assign_results(socket, query, :no_matches, [])
      releases -> assign_results(socket, query, :results, releases)
    end
  end

  defp assign_results(socket, query, status, releases) do
    saved_ids =
      case releases do
        [] ->
          MapSet.new()

        _ ->
          SavedReleases.saved_release_ids(
            socket.assigns.current_scope,
            Enum.map(releases, & &1.id)
          )
      end

    assign(socket,
      query: query,
      search_status: status,
      releases: releases,
      saved_ids: saved_ids
    )
  end

  defp normalize_query(query) when is_binary(query) do
    if String.valid?(query) and not String.contains?(query, <<0>>) do
      query = String.trim(query)
      if String.length(query) <= @max_term_length, do: {:ok, query}, else: :error
    else
      :error
    end
  end

  defp normalize_query(_query), do: :error
end
