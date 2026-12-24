defmodule ListenListWeb.ReleaseLive.SaveEvents do
  @moduledoc """
  Shared save/unsave event handling for the browse and saved LiveViews.

  Uses only the authenticated scope's user id and validates release ids from
  events. Signed-out visitors are sent to the email sign-in flow with the
  validated release selection attached.
  """

  use ListenListWeb, :verified_routes

  alias ListenList.Accounts.Scope
  alias ListenList.Releases
  alias ListenList.SavedReleases

  @doc """
  Toggles the saved state for a release.

  Returns `{:noreply, socket, {:updated, release, saved?}}` when the stored
  state changed, or `{:noreply, socket, nil}` when the event redirected,
  flashed an error, or had no effect.
  """
  def handle_toggle(socket, release_id) do
    case socket.assigns.current_scope do
      %Scope{user: %{id: _user_id}} = scope ->
        handle_signed_in(socket, scope, release_id)

      _ ->
        handle_signed_out(socket, release_id)
    end
  end

  defp handle_signed_out(socket, release_id) do
    case SavedReleases.validate_release_id(release_id) do
      {:ok, id} ->
        pending_release = Releases.get_public_release(id)

        socket =
          Phoenix.Component.assign(socket,
            release: nil,
            account_modal: %{
              release_id: id,
              pending_release: pending_release
            }
          )

        {:noreply, socket, nil}

      {:error, _reason} ->
        {:noreply, Phoenix.LiveView.put_flash(socket, :error, unavailable_message()), nil}
    end
  end

  defp handle_signed_in(socket, scope, release_id) do
    with {:ok, id} <- SavedReleases.validate_release_id(release_id),
         %Releases.Release{} = release <- Releases.get_public_release(id) do
      currently_saved? = MapSet.member?(SavedReleases.saved_release_ids(scope, [id]), id)

      result =
        if currently_saved? do
          SavedReleases.remove_release(scope, id)
        else
          SavedReleases.save_release(scope, id)
        end

      case result do
        :ok ->
          updated(socket, release, false)

        {:ok, :saved} ->
          updated(socket, release, true)

        {:error, _reason} ->
          {:noreply, Phoenix.LiveView.put_flash(socket, :error, unavailable_message()), nil}
      end
    else
      _ -> {:noreply, Phoenix.LiveView.put_flash(socket, :error, unavailable_message()), nil}
    end
  end

  defp updated(socket, release, saved?) do
    saved_ids =
      if saved? do
        MapSet.put(socket.assigns.saved_ids, release.id)
      else
        MapSet.delete(socket.assigns.saved_ids, release.id)
      end

    socket =
      socket
      |> Phoenix.Component.assign(:saved_ids, saved_ids)
      |> Phoenix.LiveView.put_flash(
        :info,
        if(saved?, do: "Saved for later.", else: "Removed from saved releases.")
      )

    {:noreply, socket, {:updated, release, saved?}}
  end

  defp unavailable_message, do: "That release isn't available anymore."
end
