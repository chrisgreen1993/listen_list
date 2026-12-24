defmodule ListenListWeb.NewsletterControllerTest do
  use ListenListWeb.ConnCase, async: true

  import ListenList.AccountsFixtures

  alias ListenList.Accounts
  alias ListenList.Repo

  test "unsubscribes a weekly email recipient without deleting their account", %{conn: conn} do
    user = user_fixture(%{name: "Ada", weekly_email_opt_in: true})
    token = Accounts.WeeklyEmailToken.sign_unsubscribe_token(user.id)

    conn = get(conn, ~p"/newsletter/unsubscribe/#{token}")

    assert redirected_to(conn) == "/"
    assert Phoenix.Flash.get(conn.assigns.flash, :info) == "Unsubscribed from the weekly email."
    refute Repo.get!(Accounts.User, user.id).weekly_email_opt_in
    assert Repo.get!(Accounts.User, user.id).email == user.email
  end

  test "invalid unsubscribe token shows an error and leaves preference unchanged", %{conn: conn} do
    user = user_fixture(%{name: "Ada", weekly_email_opt_in: true})

    conn = get(conn, ~p"/newsletter/unsubscribe/invalid")

    assert redirected_to(conn) == "/"
    assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "Unable to unsubscribe"
    assert Repo.get!(Accounts.User, user.id).weekly_email_opt_in
  end
end
