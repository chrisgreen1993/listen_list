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
          reddit_id: "saved-live-#{System.unique_integer([:positive])}-#{i}",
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

  test "paginates with infinite scroll, keeps 60 cards, and supports both directions", %{
    conn: conn,
    scope: scope
  } do
    releases = make_saved_releases(scope, 70)
    newest = List.last(releases)
    oldest = hd(releases)

    {:ok, view, _html} = live(conn, ~p"/saved")

    assert card_ids(view) == releases |> Enum.reverse() |> Enum.take(60) |> Enum.map(& &1.id)
    assert has_element?(view, "#feed[data-next=next_page]")
    refute has_element?(view, "#feed[data-prev]")
    assert has_element?(view, "[data-role=bottom-sentinel]")
    assert has_element?(view, "[data-role=loading]", "Loading…")

    # Already at the newest end: scrolling up does nothing.
    render_click(view, "prev_page")
    refute_patched(view)
    assert card_ids(view) == releases |> Enum.reverse() |> Enum.take(60) |> Enum.map(& &1.id)

    render_click(view, "next_page")

    # The older 10 cards load, and the 10 newest drop out of the window.
    assert card_ids(view) == releases |> Enum.take(60) |> Enum.reverse() |> Enum.map(& &1.id)
    assert has_element?(view, "#saved-#{oldest.id}")
    refute has_element?(view, "#saved-#{newest.id}")
    assert has_element?(view, "#feed[data-prev=prev_page]")
    refute has_element?(view, "#feed[data-next]")

    assert_patch(
      view,
      ~p"/saved?#{[before: saved_cursor(scope, Enum.at(releases, 59))]}"
    )

    # Nothing older is left.
    render_click(view, "next_page")
    refute_patched(view)

    render_click(view, "prev_page")

    assert card_ids(view) == releases |> Enum.drop(10) |> Enum.reverse() |> Enum.map(& &1.id)
    assert has_element?(view, "#saved-#{newest.id}")
    refute has_element?(view, "#saved-#{Enum.at(releases, 9).id}")
    assert_patch(view, ~p"/saved")
    refute has_element?(view, "#feed[data-prev]")
  end

  test "keeps a full, unique 60-card window across multiple pages", %{conn: conn, scope: scope} do
    releases = make_saved_releases(scope, 100)

    {:ok, view, _html} = live(conn, ~p"/saved")

    assert card_ids(view) == releases |> Enum.reverse() |> Enum.take(60) |> Enum.map(& &1.id)

    render_click(view, "next_page")
    assert card_ids(view) == releases |> Enum.slice(20, 60) |> Enum.reverse() |> Enum.map(& &1.id)
    assert has_element?(view, "#feed[data-next=next_page]")

    assert_patch(
      view,
      ~p"/saved?#{[before: saved_cursor(scope, Enum.at(releases, 79))]}"
    )

    render_click(view, "next_page")

    ids = card_ids(view)
    assert ids == releases |> Enum.take(60) |> Enum.reverse() |> Enum.map(& &1.id)
    assert length(ids) == 60
    assert length(Enum.uniq(ids)) == 60
    refute has_element?(view, "#feed[data-next]")
    assert has_element?(view, "#feed[data-prev=prev_page]")

    render_click(view, "prev_page")
    assert length(card_ids(view)) == 60
    assert has_element?(view, "#saved-#{Enum.at(releases, 79).id}")
    refute has_element?(view, "#saved-#{hd(releases).id}")
  end

  test "handles exact and partial page boundaries without extra loads", %{
    conn: conn,
    scope: scope
  } do
    make_saved_releases(scope, 60)
    {:ok, view, _html} = live(conn, ~p"/saved")
    assert length(card_ids(view)) == 60
    refute has_element?(view, "#feed[data-next]")

    user = user_fixture()
    boundary_scope = scope_for(user)
    boundary_releases = make_saved_releases(boundary_scope, 61)

    conn = log_in_user(build_conn(), user)
    {:ok, view, _html} = live(conn, ~p"/saved")
    assert has_element?(view, "#saved-#{Enum.at(boundary_releases, 60).id}")
    refute has_element?(view, "#saved-#{hd(boundary_releases).id}")
    assert has_element?(view, "#feed[data-next=next_page]")

    render_click(view, "next_page")
    assert has_element?(view, "#saved-#{hd(boundary_releases).id}")
    assert length(card_ids(view)) == 60
    refute has_element?(view, "#feed[data-next]")
    refute has_element?(view, "#saved-#{List.last(boundary_releases).id}")
  end

  test "restores the window from the before cursor and pages newer", %{
    conn: conn,
    scope: scope
  } do
    releases = make_saved_releases(scope, 70)
    cursor = saved_cursor(scope, Enum.at(releases, 50))
    assert byte_size(cursor) == 16
    assert cursor =~ ~r/^[A-Za-z0-9_-]{16}$/
    refute cursor =~ "|"
    refute cursor =~ "2026"

    {:ok, view, _html} = live(conn, ~p"/saved?#{[before: cursor]}")

    assert card_ids(view) == releases |> Enum.take(51) |> Enum.reverse() |> Enum.map(& &1.id)
    assert has_element?(view, "#saved-#{Enum.at(releases, 50).id}")
    refute has_element?(view, "#saved-#{Enum.at(releases, 51).id}")
    assert has_element?(view, "#feed[data-prev=prev_page]")
    refute has_element?(view, "#feed[data-next]")
    assert has_element?(view, "[data-role=top-sentinel]")

    render_click(view, "prev_page")

    assert card_ids(view) == releases |> Enum.drop(10) |> Enum.reverse() |> Enum.map(& &1.id)
    assert has_element?(view, "#saved-#{List.last(releases).id}")
    refute has_element?(view, "#saved-#{Enum.at(releases, 9).id}")
    assert_patch(view, ~p"/saved")
    assert has_element?(view, "#feed[data-next=next_page]")
    refute has_element?(view, "#feed[data-prev]")
  end

  test "resumes at a deleted cursor and ignores malformed cursors", %{
    conn: conn,
    scope: scope
  } do
    releases = make_saved_releases(scope, 20)
    deleted = Enum.at(releases, 10)
    deleted_cursor = saved_cursor(scope, deleted)

    Repo.delete_all(from(saved in SavedRelease, where: saved.release_id == ^deleted.id))

    {:ok, view, _html} = live(conn, ~p"/saved?#{[before: deleted_cursor]}")

    assert has_element?(view, "#saved-#{Enum.at(releases, 9).id}")
    assert has_element?(view, "#saved-#{hd(releases).id}")
    refute has_element?(view, "#saved-#{deleted.id}")
    refute has_element?(view, "#saved-#{List.last(releases).id}")

    for invalid <- [
          "nope",
          "2026-01-01T00:00:00Z|0",
          encode_cursor(~U[2026-01-01 00:00:00Z], 0),
          Base.url_encode64(<<-62_135_596_800_000_000::signed-64, 1::unsigned-32>>,
            padding: false
          ),
          Base.url_encode64(<<1, 2, 3>>, padding: false),
          saved_cursor(scope, hd(releases)) <> "=",
          String.duplicate("x", 100)
        ] do
      {:ok, view, _html} = live(conn, ~p"/saved?#{[before: invalid]}")
      assert has_element?(view, "#saved-#{List.last(releases).id}")
      assert has_element?(view, "#saved-#{hd(releases).id}")
      assert length(card_ids(view)) == 19
    end
  end

  test "accepts cursor IDs above PostgreSQL's signed integer range as a boundary", %{
    conn: conn,
    scope: scope
  } do
    releases = make_saved_releases(scope, 20)
    wanted = Enum.at(releases, 5)
    saved = Repo.get_by!(SavedRelease, user_id: scope.user.id, release_id: wanted.id)
    cursor = encode_cursor(saved.inserted_at, 3_000_000_000)

    {:ok, view, _html} = live(conn, ~p"/saved?#{[before: cursor]}")

    assert length(card_ids(view)) == 6
    assert has_element?(view, "#saved-#{wanted.id}")
    assert has_element?(view, "#saved-#{hd(releases).id}")
    refute has_element?(view, "#saved-#{Enum.at(releases, 6).id}")
  end

  test "breaks equal save timestamps by saved-row id across pages", %{
    conn: conn,
    scope: scope
  } do
    time = ~U[2026-01-01 00:00:00.000000Z]

    releases =
      for i <- 1..65 do
        release_fixture(%{album: "Same Time #{i}"})
        |> then(&save_release(scope, &1, time))
      end

    {:ok, view, _html} = live(conn, ~p"/saved")
    assert card_ids(view) == releases |> Enum.reverse() |> Enum.take(60) |> Enum.map(& &1.id)

    render_click(view, "next_page")

    ids = card_ids(view)
    assert ids == releases |> Enum.take(60) |> Enum.reverse() |> Enum.map(& &1.id)
    assert length(Enum.uniq(ids)) == 60
    assert has_element?(view, "#saved-#{hd(releases).id}")
  end

  test "never mixes saves from another account into the window", %{
    conn: conn,
    scope: scope
  } do
    other_user = user_fixture()
    make_saved_releases(scope_for(other_user), 70)
    releases = make_saved_releases(scope, 5)

    {:ok, view, _html} = live(conn, ~p"/saved")

    assert card_ids(view) == releases |> Enum.reverse() |> Enum.map(& &1.id)
    refute has_element?(view, "#feed[data-next]")
    refute has_element?(view, "#feed[data-prev]")
  end

  test "stays aligned after removing the newest save", %{conn: conn, scope: scope} do
    releases = make_saved_releases(scope, 70)
    newest = List.last(releases)

    {:ok, view, _html} = live(conn, ~p"/saved")
    assert has_element?(view, "#saved-#{newest.id}")

    view |> element("#save-card-#{newest.id}") |> render_click()
    refute has_element?(view, "#saved-#{newest.id}")

    render_click(view, "next_page")

    assert has_element?(view, "#saved-#{hd(releases).id}")
    assert length(card_ids(view)) == 60
    refute has_element?(view, "#feed[data-next]")
  end

  test "stays aligned when another tab deletes the page anchor", %{
    conn: conn,
    scope: scope
  } do
    releases = make_saved_releases(scope, 70)
    anchor = Enum.at(releases, 10)

    {:ok, view, _html} = live(conn, ~p"/saved")
    assert has_element?(view, "#saved-#{anchor.id}")

    Repo.delete_all(from(saved in SavedRelease, where: saved.release_id == ^anchor.id))

    render_click(view, "next_page")

    ids = card_ids(view)
    assert length(ids) == 60
    assert length(Enum.uniq(ids)) == 60
    assert has_element?(view, "#saved-#{hd(releases).id}")
    refute has_element?(view, "#feed[data-next]")
  end

  test "refills from the newest saves when unsaving empties a restored window", %{
    conn: conn,
    scope: scope
  } do
    releases = make_saved_releases(scope, 3)
    oldest = hd(releases)
    cursor = saved_cursor(scope, oldest)

    {:ok, view, _html} = live(conn, ~p"/saved?#{[before: cursor]}")
    assert card_ids(view) == [oldest.id]

    view |> element("#save-card-#{oldest.id}") |> render_click()

    assert card_ids(view) == releases |> Enum.drop(1) |> Enum.reverse() |> Enum.map(& &1.id)
    refute has_element?(view, "#saved-empty")
    assert_patch(view, ~p"/saved")
  end

  test "re-saving after scrolling makes the new save reachable above without jumping", %{
    conn: conn,
    scope: scope
  } do
    releases = make_saved_releases(scope, 80)
    target = Enum.at(releases, 30)

    {:ok, view, _html} = live(conn, ~p"/saved")
    render_click(view, "next_page")
    assert has_element?(view, "#saved-#{target.id}")

    view |> element("#saved-#{target.id} a[phx-click=show_release_modal]") |> render_click()
    modal_save = "#save-modal-#{target.id}"
    assert has_element?(view, modal_save)

    view |> element(modal_save) |> render_click()
    refute has_element?(view, "#saved-#{target.id}")
    assert has_element?(view, "#release-modal-title")
    assert has_element?(view, ~s|#{modal_save}[aria-pressed="false"]|)

    view |> element(modal_save) |> render_click()
    assert has_element?(view, ~s|#{modal_save}[aria-pressed="true"]|)
    assert has_element?(view, "#release-modal-title")
    refute has_element?(view, "#saved-#{target.id}")

    # The re-save is the newest save, above the cards already loaded.
    render_click(view, "prev_page")
    render_click(view, "prev_page")

    assert card_ids(view) |> hd() == target.id
    assert has_element?(view, "#saved-#{target.id}")
    assert has_element?(view, "#release-modal-title")
    refute has_element?(view, "#feed[data-prev]")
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

  defp saved_cursor(scope, release) do
    saved = Repo.get_by!(SavedRelease, user_id: scope.user.id, release_id: release.id)
    encode_cursor(saved.inserted_at, saved.id)
  end

  defp encode_cursor(inserted_at, saved_id) do
    microseconds = DateTime.to_unix(inserted_at, :microsecond)

    Base.url_encode64(
      <<microseconds::signed-64, saved_id::unsigned-32>>,
      padding: false
    )
  end

  defp card_ids(view) do
    view
    |> render()
    |> then(&Regex.scan(~r/id="saved-(\d+)"/, &1))
    |> Enum.map(fn [_, id] -> String.to_integer(id) end)
  end
end
