defmodule ListenListWeb.NewsletterController do
  use ListenListWeb, :controller

  alias ListenList.Accounts

  def unsubscribe(conn, %{"token" => token}) do
    case Accounts.unsubscribe_weekly_email_by_token(token) do
      {:ok, _user} ->
        conn
        |> put_flash(:info, "Unsubscribed from the weekly email.")
        |> redirect(to: "/")

      {:error, :not_found} ->
        conn
        |> put_flash(:info, "Unsubscribed from the weekly email.")
        |> redirect(to: "/")

      {:error, _reason} ->
        conn
        |> put_flash(:error, "Unable to unsubscribe, please try again.")
        |> redirect(to: "/")
    end
  end
end
