defmodule ListenListWeb.ReleaseLive.SavedTest do
  use ListenListWeb.ConnCase

  import Ecto.Query
  import ListenList.AccountsFixtures
  import ListenList.ReleasesFixtures

  alias ListenList.Accounts.Scope
  alias ListenList.Repo
  alias ListenList.SavedReleases
  alias ListenList.SavedReleases.SavedRelease

  setup %{conn: conn} do
    user = user_fixture()
    %{conn: log_in_user(conn, user), user: user, scope: Scope.for_user(user)}
  end

  defp save_release(scope, release, saved_at) do
    {:ok, :saved} = SavedReleases.save_release(scope, release.id)

    Repo.update_all(
      from(saved in SavedRelease,
        where: saved.user_id == ^scope.user.id and saved.release_id == ^release.id
      ),
      set: [inserted_at: saved_at]
    )

    release
  end

  defp make_saved_releases(scope, count) do
    base = ~U[2026-01-01 00:00:00.000000Z]

    for i <- 1..count do
      release =
        release_fixture(%{
          reddit_id: "saved-live-#{i}",
          album: "Saved Album #{i}",
          artist: "Saved Artist #{i}"
        })

      save_release(scope, release, DateTime.add(base, i, :second))
    end
  end

  test "requires authentication" do
    conn = get(build_conn(), ~p"/saved")
    assert redirected_to(conn) == ~p"/"
    assert get_session(conn, :user_return_to) == "/saved"
    assert conn.assigns.current_scope == nil
    assert Phoenix.Flash.get(conn.assigns.flash, :error) == "You must log in to access this page."
  end

  test "shows an empty state with a link back to browsing and nav entry points", %{
    conn: conn,
    user: user
  } do
    {:ok, view, html} = live(conn, ~p"/saved")

    assert html =~ "Saved releases"
    assert has_element?(view, "#saved-empty")
    assert html =~ "Nothing saved yet"
    assert has_element?(view, ~s|#saved-empty a[href="/"]|)
    assert has_element?(view, ~s|a[href="/saved"][aria-current="page"]|)
    assert html =~ user.email
    assert has_element?(view, ~s|#logout_form #top-signout|, "Sign out")
    refute has_element?(view, ~s|a[href="/users/log-in"]|)

    refute has_element?(view, "#nav-newsletter")
  end

  test "lists saved releases newest save first", %{conn: conn, scope: scope} do
    first = release_fixture(%{album: "Oldest Saved"})
    second = release_fixture(%{album: "Middle Saved"})
    third = release_fixture(%{album: "Newest Saved"})

    save_release(scope, first, ~U[2026-01-01 00:00:00.000000Z])
    save_release(scope, second, ~U[2026-01-02 00:00:00.000000Z])
    save_release(scope, third, ~U[2026-01-03 00:00:00.000000Z])

    {:ok, view, html} = live(conn, ~p"/saved")

    assert has_element?(view, "#saved-#{first.id}")
    assert has_element?(view, "#saved-#{second.id}")
    assert has_element?(view, "#saved-#{third.id}")
    assert has_element?(view, "#save-card-#{third.id}[aria-pressed=true]")

    assert :binary.match(html, "Newest Saved") < :binary.match(html, "Middle Saved")
    assert :binary.match(html, "Middle Saved") < :binary.match(html, "Oldest Saved")
  end

  test "paginates with load more", %{conn: conn, scope: scope} do
    releases = make_saved_releases(scope, 25)
    newest = Enum.at(releases, 24)
    oldest = hd(releases)
    twentieth = Enum.at(releases, 5)
    beyond_first_page = Enum.at(releases, 4)

    {:ok, view, _html} = live(conn, ~p"/saved")

    assert has_element?(view, "#saved-#{newest.id}")
    assert has_element?(view, "#saved-#{twentieth.id}")
    refute has_element?(view, "#saved-#{beyond_first_page.id}")
    assert has_element?(view, ~s|button[phx-click="next_page"]|, "Load more saved releases")

    render_click(view, "next_page")

    assert has_element?(view, "#saved-#{beyond_first_page.id}")
    assert has_element?(view, "#saved-#{oldest.id}")
    refute has_element?(view, ~s|button[phx-click="next_page"]|)

    render_click(view, "next_page")
    assert has_element?(view, "#saved-#{oldest.id}")
  end

  test "load more stays aligned after removing a loaded save", %{conn: conn, scope: scope} do
    releases = make_saved_releases(scope, 25)
    newest = Enum.at(releases, 24)
    oldest = hd(releases)
    just_beyond_first_page = Enum.at(releases, 4)

    {:ok, view, _html} = live(conn, ~p"/saved")
    assert has_element?(view, "#saved-#{newest.id}")

    view |> element("#save-card-#{newest.id}") |> render_click()
    refute has_element?(view, "#saved-#{newest.id}")

    render_click(view, "next_page")

    assert has_element?(view, "#saved-#{just_beyond_first_page.id}")
    assert has_element?(view, "#saved-#{oldest.id}")
    refute has_element?(view, ~s|button[phx-click="next_page"]|)
  end

  test "load more stays aligned when saves change in another tab", %{
    conn: conn,
    scope: scope
  } do
    releases = make_saved_releases(scope, 25)
    newest = Enum.at(releases, 24)
    just_beyond_first_page = Enum.at(releases, 4)
    oldest = hd(releases)

    {:ok, view, _html} = live(conn, ~p"/saved")
    assert has_element?(view, "#saved-#{newest.id}")

    # Simulate another tab deleting a save from the already-loaded first page.
    Repo.delete_all(from(saved in SavedRelease, where: saved.release_id == ^newest.id))

    render_click(view, "next_page")

    assert has_element?(view, "#saved-#{just_beyond_first_page.id}")
    assert has_element?(view, "#saved-#{oldest.id}")
    refute has_element?(view, ~s|button[phx-click="next_page"]|)
  end

  test "removes a saved release immediately through to the empty state", %{
    conn: conn,
    user: user
  } do
    [release] = make_saved_releases(scope_for(user), 1)
    {:ok, view, _html} = live(conn, ~p"/saved")

    assert has_element?(view, "#saved-#{release.id}")
    refute has_element?(view, "#saved-empty")

    view |> element("#save-card-#{release.id}") |> render_click()

    refute Repo.get_by(SavedRelease, user_id: user.id, release_id: release.id)
    refute has_element?(view, "#saved-#{release.id}")
    assert has_element?(view, "#saved-empty")
    assert has_element?(view, ~s|#saved-empty a[href="/"]|)
    assert render(view) =~ "Removed from saved releases."
  end

  test "removes through the release modal, keeps it open, and can save it again", %{
    conn: conn,
    user: user
  } do
    [release] = make_saved_releases(scope_for(user), 1)
    {:ok, view, _html} = live(conn, ~p"/saved")
    modal_save = "#save-modal-#{release.id}"

    view |> element(~s|a[phx-value-id="#{release.id}"]|) |> render_click()
    assert has_element?(view, "#release-modal-title", release.album)
    assert has_element?(view, ~s|#{modal_save}[aria-pressed="true"]|)

    view |> element(modal_save) |> render_click()

    refute Repo.get_by(SavedRelease, user_id: user.id, release_id: release.id)
    refute has_element?(view, "#saved-#{release.id}")
    assert has_element?(view, ~s|#{modal_save}[aria-pressed="false"]|)
    assert has_element?(view, "#saved-empty")

    # Saving again from the open modal restores it at the top of the list.
    view |> element(modal_save) |> render_click()

    assert Repo.get_by(SavedRelease, user_id: user.id, release_id: release.id)
    assert has_element?(view, "#saved-#{release.id}")
    assert has_element?(view, ~s|#{modal_save}[aria-pressed="true"]|)
    refute has_element?(view, "#saved-empty")
  end

  test "rejects malformed modal ids without crashing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/saved")

    render_click(view, "show_release_modal", %{"id" => "not-an-id"})
    assert render(view) =~ "That release isn&#39;t available anymore."
    refute has_element?(view, "#release-modal-title")
  end

  test "browse nav shows Saved and modal account controls", %{conn: conn, user: user} do
    {:ok, view, signed_out_html} = live(build_conn(), ~p"/")
    assert signed_out_html =~ "Saved"
    assert signed_out_html =~ "Discover new music"
    refute signed_out_html =~ "top-signout"
    refute signed_out_html =~ ~s(href="/users/log-in")

    for trigger <- ["#nav-saved", "#top-signin", "#nav-newsletter"] do
      render_click(view, "hide_account_modal", %{})
      view |> element(trigger) |> render_click()

      assert has_element?(view, "#account-modal-title", "Sign in or sign up")
      assert has_element?(view, "#account_modal_email")
      refute has_element?(view, "#account_modal_name")
      refute has_element?(view, "#account-modal-switch")
    end

    {:ok, view, signed_in_html} = live(conn, ~p"/")
    assert signed_in_html =~ user.email
    assert has_element?(view, ~s|a#nav-account[href="/account"]|, user.email)
    assert has_element?(view, ~s|a#nav-saved[href="/saved"]|)
    assert has_element?(view, ~s|#logout_form #top-signout|, "Sign out")
    refute has_element?(view, "#top-signin")
    refute has_element?(view, "#nav-newsletter")

    assert {:error, {:live_redirect, %{to: "/saved"}}} =
             view |> element("#nav-saved") |> render_click()
  end

  defp scope_for(user), do: Scope.for_user(user)
end
