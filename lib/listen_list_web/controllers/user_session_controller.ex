defmodule ListenListWeb.UserSessionController do
  use ListenListWeb, :controller

  alias ListenList.Accounts
  alias ListenList.Accounts.Scope
  alias ListenList.SavedReleases
  alias ListenListWeb.UserAuth

  @generic_request_message "We've sent an email, check your inbox and click the sign-in button"

  @doc """
  Request a passwordless sign-in / account confirmation link.

  If a valid public `release_id` is present, that release is attached to the
  individual magic-link token record so it can be saved after verification,
  even if the link is opened in another browser.

  The response is identical for new and existing addresses, invalid pending
  releases, and when the request is rate-limited.
  """
  def request_login(conn, %{"user" => user_params} = params) when is_map(user_params) do
    ip = client_ip(conn)
    pending_release_id = pending_release_id(params["release_id"])
    email = user_params["email"]

    case Accounts.request_login_instructions(
           email,
           ip,
           &url(~p"/users/log-in/#{&1}"),
           pending_release_id: pending_release_id
         ) do
      :ok ->
        conn
        |> put_flash(:info, @generic_request_message)
        |> redirect(to: redirect_after_request(conn, params))
    end
  end

  def request_login(conn, _params) do
    conn
    |> put_flash(:info, @generic_request_message)
    |> redirect(to: ~p"/")
  end

  @doc """
  Confirms a magic link POST: consumes the short-lived token once, applies the
  pending profile and weekly-email opt-in, signs the listener in, applies any
  pending save for the verified account, and lands them on Saved.
  """
  def create(conn, %{"user" => %{"token" => token} = user_params}) when is_binary(token) do
    weekly_email_opt_in = user_params["weekly_email_opt_in"] == "true"

    case Accounts.login_user_by_magic_link(token,
           name: user_params["name"] || "",
           weekly_email_opt_in: weekly_email_opt_in
         ) do
      {:ok, {user, tokens_to_disconnect, pending_release_id}} ->
        UserAuth.disconnect_sessions(tokens_to_disconnect)

        conn
        |> put_flash(:info, success_message(pending_release_id, Scope.for_user(user)))
        |> UserAuth.log_in_user(user, %{"remember_me" => "true"})

      {:error, :invalid_profile} ->
        conn
        |> put_flash(:error, "Please check your name and try again.")
        |> redirect(to: ~p"/users/log-in/#{token}")

      _ ->
        conn
        |> put_flash(:error, "That sign-in link is invalid or has expired.")
        |> redirect(to: ~p"/")
    end
  end

  def create(conn, _params) do
    conn
    |> put_flash(:error, "That sign-in link is invalid or has expired.")
    |> redirect(to: ~p"/")
  end

  def delete_account(conn, _params) do
    user = conn.assigns.current_scope.user

    {:ok, _user} = Accounts.delete_user_account(user)

    conn
    |> put_flash(:info, "Account deleted successfully.")
    |> UserAuth.log_out_user()
  end

  def delete(conn, _params) do
    conn
    |> put_flash(:info, "Signed out successfully.")
    |> UserAuth.log_out_user()
  end

  defp pending_release_id(nil), do: nil

  defp pending_release_id(release_id) do
    case SavedReleases.validate_release_id(release_id) do
      {:ok, id} -> id
      {:error, _reason} -> nil
    end
  end

  # Rechecks eligibility for the verified account before writing the save.
  defp success_message(nil, _scope), do: "Signed in successfully."

  defp success_message(pending_release_id, scope) do
    case SavedReleases.save_release(scope, pending_release_id) do
      {:ok, :saved} ->
        "Signed in and saved the release."

      {:error, _reason} ->
        "Signed in, but that release isn't available to save anymore."
    end
  end

  # Modal forms post from the page that opened them; send the browser back
  # there so the flash appears over the feed instead of a second login page.
  defp redirect_after_request(conn, _params) do
    same_origin_referer_path(conn) || ~p"/"
  end

  defp same_origin_referer_path(conn) do
    case get_req_header(conn, "referer") do
      [referer | _] ->
        uri = URI.parse(referer)

        if (is_nil(uri.host) or uri.host == conn.host) and
             is_binary(uri.path) and String.starts_with?(uri.path, "/") and
             not String.starts_with?(uri.path, "//") do
          if uri.query, do: uri.path <> "?" <> uri.query, else: uri.path
        end

      _ ->
        nil
    end
  end

  defp client_ip(conn) do
    conn.remote_ip |> :inet.ntoa() |> to_string()
  end
end
