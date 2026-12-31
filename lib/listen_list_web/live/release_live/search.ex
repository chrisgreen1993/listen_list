defmodule ListenListWeb.ReleaseLive.Search do
  use ListenListWeb, :live_view

  alias ListenList.Releases
  alias ListenList.SavedReleases
  alias ListenListWeb.ReleaseLive.SaveEvents

  @per_page 20
  @max_term_length 200
  # Cap pagination at 1,000 pages (20,000 results); larger page values fall back to page 1.
  @max_page 1_000

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, "Search Results")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    page = parse_page(params["page"])

    socket = assign(socket, page: page, release: nil, account_modal: nil)

    socket =
      case normalize_query(Map.get(params, "q", "")) do
        {:ok, ""} -> assign_results(socket, "", :initial, [], [])
        {:ok, query} -> load_results(socket, query, page)
        :error -> assign_results(socket, "", :invalid, [], [])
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

  defp load_results(socket, query, page) do
    {releases, extra} =
      query
      |> Releases.search_releases(@per_page + 1, (page - 1) * @per_page)
      |> Enum.split(@per_page)

    status =
      case releases do
        [] when page == 1 -> :no_matches
        [] -> :out_of_range
        _ -> :results
      end

    assign_results(socket, query, status, releases, extra)
  end

  defp assign_results(socket, query, status, releases, extra) do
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
      has_next?: extra != [],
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

  defp parse_page(value) when is_binary(value) and byte_size(value) <= 19 do
    case Integer.parse(value) do
      {page, ""} when page >= 1 and page <= @max_page -> page
      _ -> 1
    end
  end

  defp parse_page(_value), do: 1

  defp search_path("", _page), do: ~p"/search"
  defp search_path(query, 1), do: ~p"/search?#{[q: query]}"
  defp search_path(query, page), do: ~p"/search?#{[q: query, page: page]}"
end
