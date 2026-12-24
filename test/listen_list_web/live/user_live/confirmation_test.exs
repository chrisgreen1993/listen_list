defmodule ListenListWeb.UserLive.ConfirmationTest do
  use ListenListWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ListenList.AccountsFixtures
  import ListenList.ReleasesFixtures

  alias ListenList.Accounts
  alias ListenList.Releases
  alias ListenList.Repo

  describe "confirmation page" do
    test "GET renders the confirmation page without consuming the token", %{conn: conn} do
      user = unconfirmed_user_fixture()
      {token, hashed_token} = generate_user_magic_link_token(user)

      {:ok, lv, html} = live(conn, ~p"/users/log-in/#{token}")
      assert html =~ "Confirm your email"
      assert html =~ "Confirm and sign in"
      assert html =~ ~s(action="/users/log-in/confirm")
      assert html =~ ~s(name="_csrf_token")
      assert html =~ "Name (optional)"
      assert html =~ "Send me the weekly new music email"
      assert has_element?(lv, ~s|input#confirmation_name[name="user[name]"]|)
      refute has_element?(lv, ~s|input#confirmation_name[required]|)
      assert has_element?(lv, ~s|input#confirmation_weekly_email_opt_in[type="checkbox"]|)
      refute has_element?(lv, ~s|input#confirmation_weekly_email_opt_in[checked]|)
      refute has_element?(lv, ~s|input[name="user[remember_me]"]|)

      refute Repo.get!(Accounts.User, user.id).confirmed_at
      assert Repo.get_by(Accounts.UserToken, token: hashed_token)
    end

    test "confirmed user sees sign in wording", %{conn: conn} do
      user = user_fixture()
      {token, _hashed_token} = generate_user_magic_link_token(user)

      {:ok, view, html} = live(conn, ~p"/users/log-in/#{token}")
      assert html =~ "Sign in"
      refute html =~ "Confirm your email"
      refute html =~ "Name (optional)"
      refute has_element?(view, "#confirmation_name")
      refute has_element?(view, "#confirmation_weekly_email_opt_in")
      refute has_element?(view, ~s|input[name="user[remember_me]"]|)
    end

    test "shows a pending release and does not save or consume on GET", %{conn: conn} do
      user = unconfirmed_user_fixture()
      release = release_fixture()

      {token, user_token} =
        Accounts.UserToken.build_email_token(user, "login", pending_release_id: release.id)

      user_token = Repo.insert!(user_token)

      {:ok, _lv, html} = live(conn, ~p"/users/log-in/#{token}")
      assert html =~ release.album
      assert html =~ "will be added to your saved releases"
      refute Repo.get!(Accounts.User, user.id).confirmed_at
      assert Repo.get_by!(Accounts.UserToken, id: user_token.id)
      assert Repo.aggregate(ListenList.SavedReleases.SavedRelease, :count) == 0
    end

    test "shows an unavailable pending release without consuming on GET", %{conn: conn} do
      user = unconfirmed_user_fixture()
      release = release_fixture()

      {token, user_token} =
        Accounts.UserToken.build_email_token(user, "login", pending_release_id: release.id)

      user_token = Repo.insert!(user_token)
      Repo.update_all(Releases.Release, set: [import_status: :rejected])

      {:ok, _lv, html} = live(conn, ~p"/users/log-in/#{token}")
      assert html =~ "isn&#39;t available to save anymore"
      assert Repo.get_by!(Accounts.UserToken, id: user_token.id)
      assert Repo.aggregate(ListenList.SavedReleases.SavedRelease, :count) == 0
    end

    test "new account confirmation can opt in to the weekly email" do
      user = unconfirmed_user_fixture()
      {token, _hashed_token} = generate_user_magic_link_token(user)

      confirm_conn =
        post(build_conn(), ~p"/users/log-in/confirm", %{
          "user" => %{
            "token" => token,
            "name" => "Confirmation User",
            "weekly_email_opt_in" => "true"
          }
        })

      assert get_session(confirm_conn, :user_token)
      assert Accounts.get_user!(user.id).weekly_email_opt_in
    end

    test "invalid token redirects back to login without a session", %{conn: conn} do
      {:ok, _lv, html} =
        live(conn, ~p"/users/log-in/invalid-token")
        |> follow_redirect(conn, ~p"/")

      assert html =~ "That sign-in link is invalid or has expired."
    end

    test "token confirmation is a POST that logs in once", %{conn: conn} do
      user = unconfirmed_user_fixture()
      {token, _hashed_token} = generate_user_magic_link_token(user)

      # Open the email link in one browser connection, then submit the form.
      {:ok, lv, _html} = live(conn, ~p"/users/log-in/#{token}")

      form =
        form(lv, "#confirmation_form", %{
          "user" => %{"token" => token, "name" => "Confirmation User"}
        })

      action_conn = submit_form(form, build_conn())

      assert get_session(action_conn, :user_token)
      assert action_conn.resp_cookies["_listen_list_web_user_remember_me"]
      assert redirected_to(action_conn) == ~p"/saved"
      assert Accounts.get_user!(user.id).confirmed_at

      replay = post(build_conn(), ~p"/users/log-in/confirm", %{"user" => %{"token" => token}})
      refute get_session(replay, :user_token)
      assert redirected_to(replay) == ~p"/"
      assert Phoenix.Flash.get(replay.assigns.flash, :error) =~ "invalid or has expired"
    end
  end
end
