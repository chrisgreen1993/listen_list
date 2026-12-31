defmodule ListenListWeb.ReleaseLive.SearchTest do
  use ListenListWeb.ConnCase

  import ListenList.ReleasesFixtures

  alias ListenList.Releases
  alias ListenList.SavedReleases

  test "the header provides search on every page and marks Search current on its page", %{
    conn: conn
  } do
    {:ok, feed, _html} = live(conn, ~p"/")

    assert has_element?(
             feed,
             ~s|#release-search-form[action="/search"][method="get"][role="search"]|
           )

    assert has_element?(feed, ~s|label[for="release-search-query"]|, "Album or artist")
    assert has_element?(feed, ~s|#release-search-form input[type="search"][name="q"]|)
    assert has_element?(feed, ~s|#release-search-form button#nav-search[type="submit"]|, "Search")
    refute has_element?(feed, "#nav-search[aria-current]")

    {:ok, view, _html} = live(conn, ~p"/search")
    assert has_element?(view, ~s|#nav-search[aria-current="page"]|)
    refute has_element?(view, ~s|nav a[href^="/?period="][aria-current]|)
    assert has_element?(view, ~s|label[for="release-search-query"]|, "Album or artist")
    refute has_element?(view, "section #release-search-form")
    assert has_element?(view, "#search-heading", "Search Results")
    assert has_element?(view, "#search-initial")
    refute has_element?(view, "#search-results")
  end

  test "loads deep links with trimmed punctuation queries in the header field and clears them",
       %{conn: conn} do
    first = release_fixture(%{artist: "Amber Atlas"})
    second = release_fixture(%{album: "Café & 100%_True?"})
    first_path = search_path("atlas")
    second_path = search_path(second.album)

    {:ok, view, _html} = live(conn, first_path)
    assert has_element?(view, "#search-release-#{first.id}")
    refute has_element?(view, "#search-release-#{second.id}")
    assert has_element?(view, ~s|#release-search-query[value="atlas"]|)

    render_patch(view, second_path)
    assert has_element?(view, "#search-release-#{second.id}")
    refute has_element?(view, "#search-release-#{first.id}")
    assert has_element?(view, ~s|#release-search-query[value="#{second.album}"]|)

    render_patch(view, ~p"/search?#{[q: "  atlas  "]}")
    assert has_element?(view, "#search-release-#{first.id}")
    assert has_element?(view, ~s|#release-search-query[value="atlas"]|)

    render_patch(view, ~p"/search?#{[q: ""]}")
    assert has_element?(view, "#search-initial")
    refute has_element?(view, "#search-results")
    assert has_element?(view, ~s|#release-search-query[value=""]|)
  end

  test "distinguishes no matches, invalid terms, and an out-of-range page", %{conn: conn} do
    {:ok, view, _html} = live(conn, search_path("missing"))
    assert has_element?(view, "#search-no-matches", "missing")
    refute has_element?(view, "#search-out-of-range")

    for params <- [[q: String.duplicate("a", 201)], [q: <<0>>], [q: %{name: "missing"}]] do
      render_patch(view, ~p"/search?#{params}")
      assert has_element?(view, "#search-invalid")
      refute has_element?(view, "#search-no-matches")
    end

    render_patch(view, search_path("missing", 3))
    assert has_element?(view, "#search-out-of-range")
    assert has_element?(view, "#search-first-page")

    view |> element("#search-first-page") |> render_click()
    assert_patch(view, search_path("missing"))
    assert has_element?(view, "#search-no-matches")
  end

  test "paginates twenty cards and preserves the query on the page links", %{conn: conn} do
    [oldest | first_page] =
      for n <- 1..21, do: release_fixture(%{album: "Harbor #{n}"})

    {:ok, view, _html} = live(conn, search_path("harbor"))

    for release <- first_page do
      assert has_element?(view, "#search-release-#{release.id}")
    end

    refute has_element?(view, "#search-release-#{oldest.id}")
    refute has_element?(view, "#search-previous-page")

    view |> element("#search-next-page") |> render_click()
    assert_patch(view, search_path("harbor", 2))
    assert has_element?(view, "#search-release-#{oldest.id}")
    refute has_element?(view, "#search-next-page")

    view |> element("#search-previous-page") |> render_click()
    assert_patch(view, search_path("harbor"))
    refute has_element?(view, "#search-release-#{oldest.id}")
  end

  test "defaults malformed page parameters to page one", %{conn: conn} do
    release = release_fixture(%{album: "Harbor"})
    {:ok, view, _html} = live(conn, search_path("harbor"))

    for page <- ["x", "0", "-1", "2x", "1001", "9999999999999999999", %{number: "2"}] do
      render_patch(view, search_path("harbor", page))
      assert has_element?(view, "#search-release-#{release.id}")
      refute has_element?(view, "#search-previous-page")
    end
  end

  test "only opens public, visible results and closes stale details when the URL changes", %{
    conn: conn
  } do
    visible = release_fixture(%{album: "Glass Harbor"})
    hidden = release_fixture(%{album: "Hidden Harbor", import_status: :in_review})
    unrelated = release_fixture(%{album: "Elsewhere"})
    {:ok, view, _html} = live(conn, search_path("harbor"))

    refute has_element?(view, "#search-release-#{hidden.id}")

    for release <- [hidden, unrelated] do
      render_click(view, "show_release_modal", %{"id" => to_string(release.id)})
      refute has_element?(view, "#release-modal-title")
    end

    detail_link = ~s|#search-release-#{visible.id} a[phx-click="show_release_modal"]|
    view |> element(detail_link) |> render_click()
    assert has_element?(view, "#release-modal-title", visible.album)

    render_patch(view, search_path("elsewhere"))
    refute has_element?(view, "#release-modal-title")

    render_patch(view, search_path("harbor"))
    assert {:ok, _release} = Releases.update_release(visible, %{import_status: :rejected})
    view |> element(detail_link) |> render_click()
    refute has_element?(view, "#release-modal-title")
  end

  test "signed-out saves prompt for sign-in with the selected release", %{conn: conn} do
    release = release_fixture(%{album: "Glass Harbor"})
    {:ok, view, _html} = live(conn, search_path("harbor"))

    view |> element("#save-card-#{release.id}") |> render_click()
    assert has_element?(view, "#account-modal-title", "Sign in or sign up")

    assert has_element?(
             view,
             ~s|#account_modal_form input[name="release_id"][value="#{release.id}"]|
           )

    render_patch(view, search_path("elsewhere"))
    refute has_element?(view, "#account-modal-title")
  end

  describe "signed in" do
    setup :register_and_log_in_user

    test "loads saved state and updates it on a search result", %{conn: conn, scope: scope} do
      release = release_fixture(%{album: "Glass Harbor"})
      assert {:ok, :saved} = SavedReleases.save_release(scope, release.id)
      {:ok, view, _html} = live(conn, search_path("harbor"))

      button = "#save-card-#{release.id}"
      assert has_element?(view, ~s|#{button}[aria-pressed="true"]|)
      view |> element(button) |> render_click()
      assert has_element?(view, ~s|#{button}[aria-pressed="false"]|)
      refute MapSet.member?(SavedReleases.saved_release_ids(scope, [release.id]), release.id)

      view |> element(button) |> render_click()
      assert has_element?(view, ~s|#{button}[aria-pressed="true"]|)
      assert MapSet.member?(SavedReleases.saved_release_ids(scope, [release.id]), release.id)
    end
  end

  defp search_path(query, page \\ nil)
  defp search_path(query, nil), do: ~p"/search?#{[q: query]}"
  defp search_path(query, page), do: ~p"/search?#{[q: query, page: page]}"
end
