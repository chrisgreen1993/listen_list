defmodule ListenListWeb.UserLive.AccountTest do
  use ListenListWeb.ConnCase, async: true

  import ListenList.AccountsFixtures

  alias ListenList.Accounts
  alias ListenList.Repo

  describe "account page" do
    test "requires authentication" do
      conn = get(build_conn(), ~p"/account")

      assert redirected_to(conn) == ~p"/"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "You must log in to access this page."
    end

    test "renders the profile and delete sections with current values", %{conn: conn} do
      user = user_fixture(%{name: "Ada Listener", weekly_email_opt_in: true})
      conn = log_in_user(conn, user)

      {:ok, view, html} = live(conn, ~p"/account")

      assert html =~ "Account"
      assert has_element?(view, "#account-heading", "Account")
      assert has_element?(view, ~s|input#account_name[value="Ada Listener"]|)

      assert has_element?(
               view,
               ~s|input#account_weekly_email_opt_in[name="account[weekly_email_opt_in]"][checked]|
             )

      assert has_element?(view, "#show_delete_account", "Delete account")
      assert has_element?(view, ~s|a#nav-saved[href="/saved"]|)
    end

    test "updates the name and weekly email preference", %{conn: conn} do
      user = user_fixture(%{name: "Old Name", weekly_email_opt_in: false})
      conn = log_in_user(conn, user)

      {:ok, view, _html} = live(conn, ~p"/account")

      view
      |> form("#account_profile_form",
        account: %{"name" => "New Name", "weekly_email_opt_in" => "true"}
      )
      |> render_submit()

      updated = Repo.get!(Accounts.User, user.id)
      assert updated.name == "New Name"
      assert updated.weekly_email_opt_in
      assert render(view) =~ "Account updated."
      assert has_element?(view, ~s|input#account_name[value="New Name"]|)
      assert has_element?(view, ~s|input#account_weekly_email_opt_in[checked]|)

      view
      |> form("#account_profile_form",
        account: %{"name" => "New Name", "weekly_email_opt_in" => "false"}
      )
      |> render_submit()

      refute Repo.get!(Accounts.User, user.id).weekly_email_opt_in
      refute has_element?(view, ~s|input#account_weekly_email_opt_in[checked]|)
    end

    test "allows clearing the optional name", %{conn: conn} do
      user = user_fixture(%{name: "Named", weekly_email_opt_in: false})
      conn = log_in_user(conn, user)

      {:ok, view, _html} = live(conn, ~p"/account")

      view
      |> form("#account_profile_form", account: %{"name" => "", "weekly_email_opt_in" => "false"})
      |> render_submit()

      assert Repo.get!(Accounts.User, user.id).name == nil
    end

    test "shows validation errors for a name that is too long", %{conn: conn} do
      user = user_fixture()
      conn = log_in_user(conn, user)

      {:ok, view, _html} = live(conn, ~p"/account")

      view
      |> form("#account_profile_form", account: %{"name" => String.duplicate("a", 81)})
      |> render_submit()

      assert render(view) =~ "Please check the highlighted fields and try again."
      assert Repo.get!(Accounts.User, user.id).name == nil
    end

    test "delete confirmation modal opens, cancels, and exposes the delete form", %{conn: conn} do
      user = user_fixture()
      conn = log_in_user(conn, user)
      {:ok, view, _html} = live(conn, ~p"/account")

      refute has_element?(view, "#delete-account-modal")
      view |> element("#show_delete_account") |> render_click()
      assert has_element?(view, "#delete-account-title", "Delete your account?")

      assert has_element?(view, ~s|#delete_account_form[action="/users/account"]|)
      assert has_element?(view, ~s|#delete_account_form input[name="_method"][value="delete"]|)
      assert has_element?(view, ~s|#delete_account_form button[type="submit"]|, "Delete account")

      view |> element("#delete-account-modal button", "Cancel") |> render_click()
      refute has_element?(view, "#delete-account-modal")
    end
  end
end
