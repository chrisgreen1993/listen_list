defmodule ListenListWeb.UserSessionControllerTest do
  use ListenListWeb.ConnCase, async: true

  import Ecto.Query
  import ListenList.AccountsFixtures
  import ListenList.ReleasesFixtures

  alias ListenList.Accounts
  alias ListenList.Accounts.UserToken
  alias ListenList.Repo
  alias ListenList.Releases
  alias ListenList.SavedReleases
  alias ListenList.SavedReleases.SavedRelease
  alias ListenList.Accounts.Scope

  describe "POST /users/log-in" do
    test "requests a link with the same response for new and existing addresses", %{conn: conn} do
      user = user_fixture()

      existing =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => user.email, "name" => "Existing Listener"}
        })

      new_conn = build_conn()

      new_address =
        post(new_conn, ~p"/users/log-in", %{
          "user" => %{"email" => "brand-new@example.com", "name" => "New Listener"}
        })

      assert redirected_to(existing) == ~p"/"
      assert redirected_to(new_address) == ~p"/"

      assert Phoenix.Flash.get(existing.assigns.flash, :info) ==
               Phoenix.Flash.get(new_address.assigns.flash, :info)

      assert Phoenix.Flash.get(existing.assigns.flash, :info) =~ "We've sent an email"

      assert Repo.aggregate(
               from(t in UserToken,
                 where: t.context == "login" and t.sent_to == ^user.email
               ),
               :count
             ) == 1
    end

    test "does not create a session before the link is verified", %{conn: conn} do
      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => "waiting@example.com", "name" => "Waiting Listener"}
        })

      refute get_session(conn, :user_token)
      assert Repo.get_by!(Accounts.User, email: "waiting@example.com").confirmed_at == nil
    end

    test "limits requests per email while keeping the generic response", %{conn: conn} do
      email = "rate-limited@example.com"

      for _ <- 1..4 do
        conn =
          post(conn, ~p"/users/log-in", %{"user" => %{"email" => email, "name" => "Rate Limited"}})

        assert redirected_to(conn) == ~p"/"
        assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "We've sent an email"
      end

      user = Repo.get_by!(Accounts.User, email: email)

      assert Repo.aggregate(
               from(t in UserToken,
                 where: t.context == "login" and t.user_id == ^user.id
               ),
               :count
             ) == 3
    end
  end

  describe "client IP resolution for rate limiting" do
    test "uses Fly-Client-IP when the immediate peer is a trusted proxy", %{conn: conn} do
      conn =
        conn
        |> put_req_header("fly-client-ip", "203.0.113.44")
        |> post(~p"/users/log-in", %{"user" => %{"email" => "proxied@example.com"}})

      assert redirected_to(conn) == ~p"/"

      token = Repo.get_by!(UserToken, sent_to: "proxied@example.com")
      assert token.requested_ip == "203.0.113.44"
    end
  end

  describe "email-only account modal and new-account weekly prompt" do
    test "existing account confirmation does not change their weekly preference", %{conn: conn} do
      user = user_fixture(%{name: "Keep Me", weekly_email_opt_in: true})

      post(conn, ~p"/users/log-in", %{"user" => %{"email" => user.email}})
      token = token_from_last_email()

      post(build_conn(), ~p"/users/log-in/confirm", %{
        "user" => %{"token" => token, "name" => "Weekly No", "weekly_email_opt_in" => "false"}
      })

      updated = Repo.get!(Accounts.User, user.id)
      assert updated.name == "Keep Me"
      assert updated.weekly_email_opt_in
    end

    test "existing account cannot be opted in by confirmation params", %{conn: conn} do
      user = user_fixture(%{name: "No Email", weekly_email_opt_in: false})

      post(conn, ~p"/users/log-in", %{"user" => %{"email" => user.email}})
      token = token_from_last_email()

      post(build_conn(), ~p"/users/log-in/confirm", %{
        "user" => %{"token" => token, "weekly_email_opt_in" => "true"}
      })

      refute Repo.get!(Accounts.User, user.id).weekly_email_opt_in
    end

    test "new account can opt in to weekly emails on confirmation", %{conn: conn} do
      post(conn, ~p"/users/log-in", %{"user" => %{"email" => "weekly-yes@example.com"}})
      token = token_from_last_email()

      confirm_conn =
        post(build_conn(), ~p"/users/log-in/confirm", %{
          "user" => %{"token" => token, "name" => "Weekly Yes", "weekly_email_opt_in" => "true"}
        })

      assert get_session(confirm_conn, :user_token)
      user = Repo.get_by!(Accounts.User, email: "weekly-yes@example.com")
      assert user.confirmed_at
      assert user.weekly_email_opt_in
    end

    test "new account that declines the prompt does not get weekly emails", %{conn: conn} do
      post(conn, ~p"/users/log-in", %{"user" => %{"email" => "weekly-no@example.com"}})
      token = token_from_last_email()

      post(build_conn(), ~p"/users/log-in/confirm", %{
        "user" => %{"token" => token, "name" => "Weekly No", "weekly_email_opt_in" => "false"}
      })

      user = Repo.get_by!(Accounts.User, email: "weekly-no@example.com")
      assert user.confirmed_at
      refute user.weekly_email_opt_in
    end

    test "new account confirmation works without a name and stores nil", %{conn: conn} do
      post(conn, ~p"/users/log-in", %{"user" => %{"email" => "plain-signin@example.com"}})
      token = token_from_last_email()

      confirm_conn =
        post(build_conn(), ~p"/users/log-in/confirm", %{
          "user" => %{"token" => token, "name" => "   "}
        })

      assert redirected_to(confirm_conn) == ~p"/saved"
      user = Repo.get_by!(Accounts.User, email: "plain-signin@example.com")
      assert user.confirmed_at
      assert user.name == nil
      refute user.weekly_email_opt_in
    end
  end

  describe "modal return redirect" do
    test "returns to the page that submitted the modal instead of a second login page", %{
      conn: conn
    } do
      conn =
        conn
        |> put_req_header("referer", "http://www.example.com/?period=month")
        |> post(~p"/users/log-in", %{
          "mode" => "signin",
          "user" => %{"email" => "modal-return@example.com"}
        })

      assert redirected_to(conn) == "/?period=month"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "We've sent an email"

      conn =
        build_conn()
        |> put_req_header("referer", "http://www.example.com/saved")
        |> post(~p"/users/log-in", %{
          "mode" => "signup",
          "user" => %{
            "email" => "modal-signup-return@example.com",
            "name" => "Modal Return",
            "weekly_email_opt_in" => "true"
          }
        })

      assert redirected_to(conn) == "/saved"
    end

    test "ignores cross-origin referers and unsafe paths", %{conn: conn} do
      conn =
        conn
        |> put_req_header("referer", "https://evil.example/something")
        |> post(~p"/users/log-in", %{"user" => %{"email" => "safe-fallback@example.com"}})

      assert redirected_to(conn) == ~p"/"
    end
  end

  describe "pending release through sign-in" do
    test "saves the selected release after confirming from a fresh browser", %{conn: conn} do
      release = release_fixture()
      other_user = user_fixture()

      conn =
        post(conn, ~p"/users/log-in", %{
          "user" => %{"email" => "new-saver@example.com", "name" => "New Saver"},
          "release_id" => "#{release.id}"
        })

      assert redirected_to(conn) == ~p"/"
      token = token_from_last_email()

      # Open the confirmation page in a separate, unauthenticated browser.
      _page = get(build_conn(), ~p"/users/log-in/#{token}")
      assert Repo.aggregate(SavedRelease, :count) == 0

      confirm_conn =
        post(build_conn(), ~p"/users/log-in/confirm", %{
          "user" => %{"token" => token, "name" => "New Saver"}
        })

      assert get_session(confirm_conn, :user_token)
      assert redirected_to(confirm_conn) == ~p"/saved"

      assert Phoenix.Flash.get(confirm_conn.assigns.flash, :info) ==
               "Signed in and saved the release."

      saver = Repo.get_by!(Accounts.User, email: "new-saver@example.com")
      assert saver.confirmed_at
      assert [%SavedRelease{user_id: user_id, release_id: release_id}] = Repo.all(SavedRelease)
      assert user_id == saver.id
      assert user_id != other_user.id
      assert release_id == release.id

      # Replaying the link creates neither a session nor another save.
      replay = post(build_conn(), ~p"/users/log-in/confirm", %{"user" => %{"token" => token}})
      refute get_session(replay, :user_token)
      assert redirected_to(replay) == ~p"/"
      assert Repo.aggregate(SavedRelease, :count) == 1
    end

    test "signs in but explains when the release was deleted before confirmation", %{conn: conn} do
      release = release_fixture()

      post(conn, ~p"/users/log-in", %{
        "user" => %{"email" => "deleted-release@example.com", "name" => "Deleted Release"},
        "release_id" => "#{release.id}"
      })

      token = token_from_last_email()
      {:ok, _} = Releases.delete_release(release)

      _page = get(build_conn(), ~p"/users/log-in/#{token}")

      confirm_conn =
        post(build_conn(), ~p"/users/log-in/confirm", %{
          "user" => %{"token" => token, "name" => "Deleted Release"}
        })

      assert get_session(confirm_conn, :user_token)
      assert redirected_to(confirm_conn) == ~p"/saved"

      assert Phoenix.Flash.get(confirm_conn.assigns.flash, :info) ==
               "Signed in, but that release isn't available to save anymore."

      assert Repo.aggregate(SavedRelease, :count) == 0
    end

    test "rechecks eligibility when the release becomes non-public after the email is sent", %{
      conn: conn
    } do
      release = release_fixture()

      post(conn, ~p"/users/log-in", %{
        "user" => %{"email" => "changed-release@example.com", "name" => "Changed Release"},
        "release_id" => "#{release.id}"
      })

      token = token_from_last_email()

      Repo.update_all(from(r in Releases.Release, where: r.id == ^release.id),
        set: [import_status: :rejected]
      )

      confirm_conn =
        post(build_conn(), ~p"/users/log-in/confirm", %{
          "user" => %{"token" => token, "name" => "Changed Release"}
        })

      assert get_session(confirm_conn, :user_token)
      assert redirected_to(confirm_conn) == ~p"/saved"

      assert Phoenix.Flash.get(confirm_conn.assigns.flash, :info) ==
               "Signed in, but that release isn't available to save anymore."

      assert Repo.aggregate(SavedRelease, :count) == 0
    end

    test "does not attach malformed or non-public selections", %{conn: conn} do
      hidden = release_fixture(%{import_status: :rejected})

      for bad <- ["bad-id", "#{hidden.id}", "999999999"] do
        post(conn, ~p"/users/log-in", %{
          "user" => %{
            "email" => "new-#{System.unique_integer([:positive])}@example.com",
            "name" => "Bad Release"
          },
          "release_id" => bad
        })

        token = token_from_last_email()

        assert Repo.get_by(Accounts.UserToken,
                 token: :crypto.hash(:sha256, Base.url_decode64!(token, padding: false))
               ).pending_release_id == nil
      end
    end

    test "invalid and expired links with a pending release write nothing", %{conn: conn} do
      release = release_fixture()
      user = user_fixture()

      {expired_token, user_token} =
        Accounts.UserToken.build_email_token(user, "login", pending_release_id: release.id)

      user_token = Repo.insert!(user_token)

      Repo.update_all(from(t in UserToken, where: t.id == ^user_token.id),
        set: [inserted_at: ~N[2020-01-01 00:00:00]]
      )

      for token <- ["invalid", expired_token] do
        replay = post(conn, ~p"/users/log-in/confirm", %{"user" => %{"token" => token}})
        refute get_session(replay, :user_token)
        assert redirected_to(replay) == ~p"/"
      end

      assert Repo.aggregate(SavedRelease, :count) == 0
    end

    test "ignores arbitrary redirect parameters on confirmation", %{conn: conn} do
      release = release_fixture()

      post(conn, ~p"/users/log-in", %{
        "user" => %{"email" => "safe-redirect@example.com", "name" => "Safe Redirect"},
        "release_id" => "#{release.id}"
      })

      token = token_from_last_email()

      confirm_conn =
        post(build_conn(), ~p"/users/log-in/confirm?return_to=//evil.example", %{
          "user" => %{
            "token" => token,
            "name" => "Safe Redirect",
            "return_to" => "https://evil.example"
          }
        })

      assert redirected_to(confirm_conn) == ~p"/saved"
    end
  end

  defp token_from_last_email do
    receive do
      {:email, email} ->
        case Regex.run(~r{/users/log-in/([A-Za-z0-9_-]+)}, email.text_body) do
          [_, token] -> token
          nil -> token_from_last_email()
        end
    after
      500 -> flunk("expected a sign-in email")
    end
  end

  describe "POST /users/log-in/confirm" do
    test "consumes a magic link from a fresh browser and lands on Saved", %{conn: conn} do
      user = user_fixture()
      {token, _hashed_token} = generate_user_magic_link_token(user)

      conn = post(conn, ~p"/users/log-in/confirm", %{"user" => %{"token" => token}})

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/saved"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Signed in successfully"
    end

    test "invalid token does not create a session", %{conn: conn} do
      conn = post(conn, ~p"/users/log-in/confirm", %{"user" => %{"token" => "invalid"}})
      refute get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "invalid or has expired"
    end

    test "missing token does not crash", %{conn: conn} do
      conn = post(conn, ~p"/users/log-in/confirm", %{})
      refute get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/"
    end
  end

  describe "DELETE /users/account" do
    test "deletes the account, saved releases, and signs out", %{conn: conn} do
      user = user_fixture(%{name: "Delete Me", weekly_email_opt_in: true})
      release = release_fixture()
      {:ok, :saved} = SavedReleases.save_release(Scope.for_user(user), release.id)

      conn = conn |> log_in_user(user) |> delete(~p"/users/account")

      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :user_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "Account deleted successfully."
      refute Repo.get(Accounts.User, user.id)
      refute Repo.get_by(SavedRelease, user_id: user.id)
    end

    test "requires authentication", %{conn: conn} do
      conn = delete(conn, ~p"/users/account")

      assert redirected_to(conn) == ~p"/"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "You must log in to access this page."
    end
  end

  describe "DELETE /users/log-out" do
    test "logs out and clears the session", %{conn: conn} do
      user = user_fixture()
      conn = conn |> log_in_user(user) |> delete(~p"/users/log-out")
      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :user_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Signed out successfully"
    end

    test "works if already signed out", %{conn: conn} do
      conn = delete(conn, ~p"/users/log-out")
      assert redirected_to(conn) == ~p"/"
      refute get_session(conn, :user_token)
    end
  end
end
