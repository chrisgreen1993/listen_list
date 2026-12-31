defmodule ListenListWeb.ReleaseLive.PeriodTest do
  use ListenListWeb.ConnCase

  import ListenList.ReleasesFixtures

  @period_start ~D[2020-01-02]
  @period_end ~D[2020-01-09]

  defp period_path(params \\ []) do
    query = Keyword.merge([period: :week, start: @period_start, end: @period_end], params)

    ~p"/releases?#{query}"
  end

  # Creates `count` releases inside the period, highest score first so the
  # expected card order is creation order.
  defp create_releases(count, opts \\ []) do
    prefix = Keyword.get(opts, :prefix, "period-test")

    post_created_at =
      Keyword.get(opts, :post_created_at, DateTime.new!(@period_start, ~T[12:00:00], "Etc/UTC"))

    subreddit = Keyword.get(opts, :subreddit, "indieheads")

    for i <- 1..count do
      release_fixture(%{
        reddit_id: "#{prefix}-#{i}",
        artist: "#{prefix} Artist #{i}",
        album: "#{prefix} Album #{i}",
        subreddit: subreddit,
        score: 1_000 - i,
        post_created_at: post_created_at
      })
    end
  end

  test "renders a period with no releases", %{conn: conn} do
    {:ok, _view, html} = live(conn, period_path(start: ~D[1990-01-01], end: ~D[1990-02-01]))

    assert html =~ "Top releases"
  end

  test "redirects to the index for an unknown period", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/"}}} = live(conn, period_path(period: "bogus"))
  end

  test "falls back to all subreddits for malformed subreddit params", %{conn: conn} do
    create_releases(4, prefix: "indie", subreddit: "indieheads")

    {:ok, view, _html} = live(conn, period_path() <> "&subreddits[]=hiphopheads")

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="indieheads"][aria-pressed="true"]|
           )

    assert render(view) =~ "indie Artist 1"
  end

  test "links period tabs to the index and marks the current period", %{conn: conn} do
    {:ok, view, _html} = live(conn, period_path())

    assert has_element?(view, ~s|a[href="/?period=week"][aria-current="true"].bg-forest|)
    assert has_element?(view, ~s|a[href="/?period=month"]|)
    refute has_element?(view, ~s|a[href="/?period=month"].bg-forest|)
  end

  test "account actions open the email-only account modal", %{conn: conn} do
    {:ok, view, _html} = live(conn, period_path())

    view |> element("#nav-newsletter") |> render_click()

    assert has_element?(view, "#account-modal-title", "Sign in or sign up")
    assert has_element?(view, ~s|#account_modal_form input#account_modal_email[required]|)
    refute has_element?(view, "#account_modal_name")
  end

  test "restores the subreddit filter from the URL and keeps it on period tabs", %{
    conn: conn
  } do
    create_releases(4, prefix: "hiphop", subreddit: "hiphopheads")
    create_releases(4, prefix: "indie", subreddit: "indieheads")

    {:ok, view, _html} = live(conn, period_path(subreddits: "hiphopheads"))

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="hiphopheads"][aria-pressed="true"]|
           )

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="indieheads"][aria-pressed="false"]|
           )

    html = render(view)
    assert html =~ "hiphop Artist 1"
    refute html =~ "indie Artist 1"
    assert has_element?(view, ~s|a[href="/?period=week&subreddits=hiphopheads"]|)
  end

  test "deselecting a subreddit rebuilds the period and keeps the filter in the URL", %{
    conn: conn
  } do
    create_releases(4, prefix: "hiphop", subreddit: "hiphopheads")
    create_releases(4, prefix: "indie", subreddit: "indieheads")

    {:ok, view, _html} = live(conn, period_path())

    assert render(view) =~ "hiphop Artist 1"
    assert render(view) =~ "indie Artist 1"

    view
    |> element(~s|button[phx-value-subreddit="hiphopheads"]|)
    |> render_click()

    html = render(view)
    refute html =~ "hiphop Artist 1"
    assert html =~ "indie Artist 1"

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="hiphopheads"][aria-pressed="false"]|
           )

    assert_patch(view, period_path(subreddits: "indieheads,popheads"))
  end

  test "pagination preserves the subreddit filter", %{conn: conn} do
    create_releases(70, prefix: "hiphop", subreddit: "hiphopheads")

    {:ok, view, _html} = live(conn, period_path(subreddits: "hiphopheads"))

    render_click(view, "next_page")

    assert_patch(
      view,
      ~p"/releases?#{[period: :week, start: @period_start, end: @period_end, page: 2, subreddits: "hiphopheads"]}"
    )
  end

  test "renders the first window of releases", %{conn: conn} do
    releases = create_releases(70)

    {:ok, view, _html} = live(conn, period_path())

    # A window is three pages; the fourth page is not loaded yet.
    assert has_element?(view, "#releases-#{Enum.at(releases, 0).id}")
    assert has_element?(view, "#releases-#{Enum.at(releases, 59).id}")
    refute has_element?(view, "#releases-#{Enum.at(releases, 60).id}")
    assert has_element?(view, "#feed[data-next=next_page]")
    refute has_element?(view, "#feed[data-prev]")
  end

  test "loads the next page and mirrors the window in the URL", %{conn: conn} do
    releases = create_releases(70)

    {:ok, view, _html} = live(conn, period_path())

    render_click(view, "next_page")

    assert has_element?(view, "#releases-#{Enum.at(releases, 60).id}")
    assert has_element?(view, "#releases-#{Enum.at(releases, 69).id}")
    # The window now starts at page 2, which is what a back navigation needs.
    assert_patch(view, period_path(page: 2))
  end

  test "loads the previous page without re-fetching what is on screen", %{conn: conn} do
    releases = create_releases(70)

    {:ok, view, _html} = live(conn, period_path())

    render_click(view, "next_page")
    # The window is pages 2..4, so page 1 is gone from the DOM.
    refute has_element?(view, "#releases-#{Enum.at(releases, 0).id}")

    render_click(view, "prev_page")

    assert has_element?(view, "#releases-#{Enum.at(releases, 0).id}")
    assert_patch(view, period_path(page: 1))
  end

  test "does nothing when there is no previous page", %{conn: conn} do
    releases = create_releases(25)

    {:ok, view, _html} = live(conn, period_path())

    render_click(view, "prev_page")

    assert has_element?(view, "#releases-#{Enum.at(releases, 0).id}")
    assert has_element?(view, "#releases-#{Enum.at(releases, 24).id}")
  end

  test "stops at the last page", %{conn: conn} do
    releases = create_releases(25)

    {:ok, view, _html} = live(conn, period_path())

    # 25 releases fit in two pages, so there is nothing left to load: the feed
    # has no next event to push, and loading another page is a no-op.
    assert has_element?(view, "#releases-#{Enum.at(releases, 24).id}")
    refute has_element?(view, "#feed[data-next]")

    render_click(view, "next_page")

    assert has_element?(view, "#releases-#{Enum.at(releases, 24).id}")
    refute has_element?(view, "#feed[data-next]")
  end

  test "rebuilds the window from the page cursor", %{conn: conn} do
    releases = create_releases(70)

    {:ok, view, _html} = live(conn, period_path(page: 3))

    # Page 3 is the first page of the restored window.
    assert has_element?(view, "#releases-#{Enum.at(releases, 40).id}")
    assert has_element?(view, "#releases-#{Enum.at(releases, 69).id}")
    refute has_element?(view, "#releases-#{Enum.at(releases, 0).id}")
    assert has_element?(view, "#feed[data-prev=prev_page]")
  end

  test "ignores an invalid page cursor", %{conn: conn} do
    releases = create_releases(25)

    {:ok, view, _html} = live(conn, period_path(page: "nope"))

    assert has_element?(view, "#releases-#{Enum.at(releases, 0).id}")
  end

  test "a patch to different bounds rebuilds the stream even with the same page", %{conn: conn} do
    this_week = create_releases(70)

    other_start = ~D[2020-01-09]

    other_week =
      create_releases(30,
        prefix: "other-period",
        post_created_at: DateTime.new!(other_start, ~T[12:00:00], "Etc/UTC")
      )

    {:ok, view, _html} = live(conn, period_path(page: 2))

    assert has_element?(view, "#releases-#{Enum.at(this_week, 40).id}")

    # Same LiveView, same `page` cursor, different period: the window on screen
    # belongs to the old period, so it has to be rebuilt rather than kept.
    render_patch(view, period_path(start: other_start, end: ~D[2020-01-16], page: 2))

    refute has_element?(view, "#releases-#{Enum.at(this_week, 40).id}")
    assert has_element?(view, "#releases-#{Enum.at(other_week, 25).id}")
    refute has_element?(view, "#releases-#{Enum.at(other_week, 0).id}")
  end
end
