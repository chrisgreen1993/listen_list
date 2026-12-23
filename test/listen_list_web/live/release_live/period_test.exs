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

    for i <- 1..count do
      release_fixture(%{
        reddit_id: "#{prefix}-#{i}",
        score: 1_000 - i,
        post_created_at: post_created_at
      })
    end
  end

  test "renders a period with no releases", %{conn: conn} do
    {:ok, _view, html} = live(conn, period_path(start: ~D[1990-01-01], end: ~D[1990-02-01]))

    assert html =~ "Top releases"
  end

  test "links period tabs to the index and marks the current period", %{conn: conn} do
    {:ok, view, _html} = live(conn, period_path())

    assert has_element?(view, ~s|a[href="/?period=week"][aria-current="true"].bg-forest|)
    assert has_element?(view, ~s|a[href="/?period=month"]|)
    refute has_element?(view, ~s|a[href="/?period=month"].bg-forest|)
  end

  test "shows validation errors in the subscribe modal", %{conn: conn} do
    {:ok, view, _html} = live(conn, period_path())

    view |> element(~s|button[phx-click="show_subscribe_modal"]|) |> render_click()

    view
    |> form("#subscribe-modal form", %{
      "subscriber" => %{"name" => "   ", "email" => "someone@example.com"}
    })
    |> render_submit()

    assert has_element?(view, "#subscriber_name-error")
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
