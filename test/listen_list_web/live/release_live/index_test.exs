defmodule ListenListWeb.ReleaseLive.IndexTest do
  use ListenListWeb.ConnCase

  import ListenList.ReleasesFixtures

  alias ListenList.Utils.Time

  defp latest_week_end do
    DateTime.utc_now() |> Time.end_of_release_period(:week) |> DateTime.to_date()
  end

  # The end date of the week `weeks_ago` weeks before the current one, which is
  # what the period blocks are keyed on.
  defp week_end(weeks_ago) do
    latest_week_end() |> Timex.shift(weeks: -weeks_ago)
  end

  defp period_block(weeks_ago), do: "#releases-#{Date.to_iso8601(week_end(weeks_ago))}"

  defp create_week(weeks_ago, count, attrs \\ %{}) do
    start_date = week_end(weeks_ago) |> Timex.shift(weeks: -1) |> Date.add(1)

    for i <- 1..count do
      release_fixture(
        Map.merge(
          %{
            reddit_id: "index-test-#{weeks_ago}-#{i}",
            artist: "Artist #{weeks_ago}-#{i}",
            score: 1_000 - i,
            thumbnail_url: "https://example.com/artwork.jpg",
            post_created_at: DateTime.new!(start_date, ~T[12:00:00], "Etc/UTC")
          },
          attrs
        )
      )
    end
  end

  defp create_filter_releases(subreddit, count, score_base) do
    start_date = week_end(0) |> Timex.shift(weeks: -1) |> Date.add(1)

    for i <- 1..count do
      release_fixture(%{
        reddit_id: "filter-#{subreddit}-#{i}",
        artist: "#{subreddit} Artist #{i}",
        album: "#{subreddit} Album #{i}",
        subreddit: subreddit,
        score: score_base - i,
        thumbnail_url: "https://example.com/artwork.jpg",
        post_created_at: DateTime.new!(start_date, ~T[12:00:00], "Etc/UTC")
      })
    end
  end

  test "renders the index page when the current period has no releases", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/")

    assert html =~ "Send me new music"
    refute has_element?(view, "#feed[data-next]")
    refute has_element?(view, "#feed[data-prev]")
    refute has_element?(view, ~s|[data-role="top-sentinel"]|)
  end

  test "shows the newest periods and no previous cursor", %{conn: conn} do
    create_week(0, 6)
    create_week(1, 6)

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, period_block(0))
    assert has_element?(view, period_block(1))
    assert has_element?(view, "#feed[data-next=next_periods]")
    refute has_element?(view, "#feed[data-prev]")
  end

  test "keeps scanning past weeks with no releases", %{conn: conn} do
    create_week(0, 6)
    create_week(1, 6)
    # A week with no releases is skipped.
    create_week(3, 6)

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, period_block(0))
    assert has_element?(view, period_block(1))
    refute has_element?(view, period_block(2))
    # ... and the feed keeps going past it instead of ending there.
    assert has_element?(view, period_block(3))
  end

  test "shows periods with fewer than four releases", %{conn: conn} do
    create_week(0, 6)
    create_week(1, 6)
    create_week(2, 2)

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, period_block(2))
    assert has_element?(view, ~s|#{period_block(2)} a|, "View all →")
  end

  test "shows a period and View all link for a low-volume filtered subreddit", %{conn: conn} do
    create_filter_releases("popheads", 2, 500)

    {:ok, view, _html} =
      live(conn, ~p"/?#{[period: "week", subreddits: "popheads"]}")

    assert has_element?(view, period_block(0))

    expected_path =
      ~p"/releases?#{[period: :week, start: week_end(0) |> Timex.shift(weeks: -1), end: week_end(0), subreddits: "popheads"]}"

    assert has_element?(view, ~s|#{period_block(0)} a[href="#{expected_path}"]|, "View all →")
  end

  test "appends older periods and mirrors the window in the URL", %{conn: conn} do
    for weeks_ago <- 0..19, do: create_week(weeks_ago, 5)

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, period_block(0))
    refute has_element?(view, period_block(19))

    # Three windows of five periods fill the stream limit of fifteen.
    for _ <- 1..3, do: render_click(view, "next_periods")

    assert has_element?(view, period_block(19))
    # The newest blocks were trimmed, so the window is no longer at the newest
    # end and the URL has to describe where it starts.
    refute has_element?(view, period_block(0))
    assert_patch(view, ~p"/?period=week&before=#{Date.to_iso8601(week_end(5))}")
  end

  test "keeps the window in step with the page when an up-load scans over a gap", %{conn: conn} do
    # 3, 5 and 7 are the only qualifying periods above the dense run, so an
    # up-load from the top of that run scans through the gaps and into periods
    # that are already rendered.
    for weeks_ago <- [3, 5, 7] ++ Enum.to_list(10..19), do: create_week(weeks_ago, 5)

    {:ok, view, _html} =
      live(conn, ~p"/?period=week&before=#{Date.to_iso8601(week_end(10))}")

    assert has_element?(view, period_block(10))
    assert has_element?(view, period_block(19))
    refute has_element?(view, period_block(7))

    # Older releases arriving while the reader is scrolled down.
    for weeks_ago <- 20..24, do: create_week(weeks_ago, 5)

    render_click(view, "prev_periods")
    assert has_element?(view, period_block(7))

    render_click(view, "prev_periods")
    assert has_element?(view, period_block(3))

    # Back down: the window is capped at fifteen periods, so the three sparse
    # periods are trimmed and the cursor names the new top of the page.
    render_click(view, "next_periods")

    refute has_element?(view, period_block(3))
    refute has_element?(view, period_block(7))
    assert has_element?(view, period_block(10))
    assert has_element?(view, period_block(24))
    assert_patch(view, ~p"/?period=week&before=#{Date.to_iso8601(week_end(10))}")
  end

  test "rebuilds the window from the before cursor", %{conn: conn} do
    for weeks_ago <- 0..19, do: create_week(weeks_ago, 5)

    {:ok, view, _html} =
      live(conn, ~p"/?period=week&before=#{Date.to_iso8601(week_end(10))}")

    # The window starts at the cursor and holds the older periods.
    assert has_element?(view, period_block(10))
    assert has_element?(view, period_block(19))
    refute has_element?(view, period_block(0))
    # There is newer content above, so more can be loaded upwards.
    assert has_element?(view, "#feed[data-prev=prev_periods]")
  end

  test "changing the period replaces the feed", %{conn: conn} do
    create_week(0, 6)
    create_week(1, 6)

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, period_block(0))
    assert has_element?(view, ~s|a[href="/?period=month"][data-phx-link="patch"]|)

    render_patch(view, ~p"/?period=month")

    refute has_element?(view, period_block(0))
    assert has_element?(view, "#feed[data-next=next_periods]")
  end

  test "highlights the selected period tab", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, ~s|a[href="/?period=week"][aria-current="page"].bg-forest|)
    refute has_element?(view, ~s|a[href="/?period=month"].bg-forest|)

    render_patch(view, ~p"/?period=month")

    assert has_element?(view, ~s|a[href="/?period=month"][aria-current="page"].bg-forest|)
    refute has_element?(view, ~s|a[href="/?period=week"].bg-forest|)

    render_patch(view, ~p"/?period=year")

    assert has_element?(view, ~s|a[href="/?period=year"][aria-current="page"].bg-forest|)
  end

  test "selects the period tab from a direct URL", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/?period=month")

    assert has_element?(view, ~s|a[href="/?period=month"][aria-current="page"].bg-forest|)
    refute has_element?(view, ~s|a[href="/?period=week"].bg-forest|)
  end

  test "falls back to week for an unknown period param", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/?period=bogus")

    assert has_element?(view, ~s|a[href="/?period=week"][aria-current="page"].bg-forest|)
  end

  test "account buttons open the single email-only account modal", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, ~s|button#nav-newsletter|, "Send me new music")
    assert has_element?(view, ~s|button#top-signin|, "Sign in")
    assert has_element?(view, ~s|button#nav-saved|, "Saved")
    refute has_element?(view, "#account-modal-title")

    html = view |> element("#nav-newsletter") |> render_click()

    assert html =~ ~s(id="account-modal-title")
    assert html =~ ~s(id="account-modal-description")
    assert has_element?(view, ~s|#account_modal_form[action="/users/log-in"][method="post"]|)
    assert has_element?(view, ~s|input#account_modal_email[name="user[email]"][required]|)
    refute has_element?(view, "#account_modal_name")
    refute has_element?(view, "#account-modal-switch")
    assert html =~ "flex flex-col gap-5"
    assert html =~ ~s(name="_csrf_token")

    render_click(view, "hide_account_modal", %{})
    refute has_element?(view, "#account-modal-title")
  end

  test "lists the subreddit filters, all selected by default", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    for subreddit <- ["indieheads", "hiphopheads", "popheads"] do
      assert has_element?(
               view,
               ~s|button[phx-click="toggle_subreddit"][phx-value-subreddit="#{subreddit}"][aria-pressed="true"]|
             )
    end
  end

  test "deselecting a subreddit filters the feed and mirrors the selection in the URL", %{
    conn: conn
  } do
    create_filter_releases("indieheads", 5, 500)
    create_filter_releases("hiphopheads", 5, 1_000)

    {:ok, view, _html} = live(conn, ~p"/")

    html = render(view)
    assert html =~ "hiphopheads Artist 1"
    refute html =~ "indieheads Artist 1"

    view
    |> element(~s|button[phx-value-subreddit="hiphopheads"]|)
    |> render_click()

    html = render(view)
    assert html =~ "indieheads Artist 1"
    refute html =~ "hiphopheads Artist 1"

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="hiphopheads"][aria-pressed="false"]|
           )

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="indieheads"][aria-pressed="true"]|
           )

    assert_patch(view, ~p"/?#{[period: "week", subreddits: "indieheads,popheads"]}")

    assert has_element?(
             view,
             ~s|a[href="/?period=month&subreddits=indieheads%2Cpopheads"]|
           )
  end

  test "restores the subreddit filter from the URL", %{conn: conn} do
    create_filter_releases("indieheads", 5, 500)
    create_filter_releases("hiphopheads", 5, 1_000)

    {:ok, view, _html} =
      live(conn, ~p"/?#{[period: "week", subreddits: "hiphopheads"]}")

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="hiphopheads"][aria-pressed="true"]|
           )

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="indieheads"][aria-pressed="false"]|
           )

    html = render(view)
    assert html =~ "hiphopheads Artist 1"
    refute html =~ "indieheads Artist 1"
  end

  test "falls back to all subreddits when none are requested", %{conn: conn} do
    create_filter_releases("indieheads", 5, 500)

    {:ok, view, _html} = live(conn, ~p"/?#{[period: "week", subreddits: "none"]}")

    for subreddit <- ["indieheads", "hiphopheads", "popheads"] do
      assert has_element?(
               view,
               ~s|button[phx-value-subreddit="#{subreddit}"][aria-pressed="true"]|
             )
    end

    assert render(view) =~ "indieheads Artist 1"
  end

  test "does not allow deselecting the last selected subreddit", %{conn: conn} do
    create_filter_releases("indieheads", 5, 500)
    create_filter_releases("hiphopheads", 5, 1_000)

    {:ok, view, _html} = live(conn, ~p"/")

    view
    |> element(~s|button[phx-value-subreddit="hiphopheads"]|)
    |> render_click()

    view
    |> element(~s|button[phx-value-subreddit="popheads"]|)
    |> render_click()

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="indieheads"][aria-pressed="true"][disabled]|
           )

    # Even if an event arrives directly, the last selection is preserved.
    render_click(view, "toggle_subreddit", %{"subreddit" => "indieheads"})

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="indieheads"][aria-pressed="true"]|
           )

    assert has_element?(
             view,
             ~s|button[phx-value-subreddit="hiphopheads"][aria-pressed="false"]|
           )
  end

  test "falls back to all subreddits for malformed subreddit params", %{conn: conn} do
    create_filter_releases("indieheads", 5, 500)

    {:ok, view, _html} = live(conn, "/?subreddits[]=hiphopheads")

    for subreddit <- ["indieheads", "hiphopheads", "popheads"] do
      assert has_element?(
               view,
               ~s|button[phx-value-subreddit="#{subreddit}"][aria-pressed="true"]|
             )
    end
  end

  describe "release modal" do
    defp open_modal(conn, attrs) do
      [release | _] = create_week(0, 5, attrs)

      {:ok, view, _html} = live(conn, ~p"/")

      html =
        view
        |> element(~s|a[phx-value-id="#{release.id}"]|)
        |> render_click()

      {release, html}
    end

    test "renders a labelled dialog", %{conn: conn} do
      {_release, html} = open_modal(conn, %{embed: nil})

      assert html =~ ~s(id="release-modal-title")
      assert html =~ ~s(id="release-modal-description")
      assert html =~ "pr-12"
    end

    test "shows the subreddit on the card and in the modal", %{conn: conn} do
      {_release, html} = open_modal(conn, %{embed: nil, subreddit: "hiphopheads"})

      assert html =~ ~s(id="release-modal-subreddit")
      assert html =~ "https://reddit.com/r/hiphopheads"
      assert html =~ "r/hiphopheads"
    end

    test "renders the bandcamp player", %{conn: conn} do
      {_release, html} =
        open_modal(conn, %{
          embed: %{
            "provider_name" => "BandCamp",
            "item_type" => "album",
            "item_id" => 2_981_052_713
          }
        })

      assert html =~ "https://bandcamp.com/EmbeddedPlayer/album=2981052713/"
      assert html =~ "width: 350px; height: 470px;"
      assert html =~ ~s(class="mt-4 overflow-x-auto")
      assert html =~ ~s(class="flex justify-start sm:justify-center")
      assert html =~ ~s(class="shrink-0")
    end

    test "renders the spotify player", %{conn: conn} do
      {_release, html} =
        open_modal(conn, %{
          embed: %{"provider_name" => "Spotify", "item_type" => "album", "item_id" => "7dI5ylJ"}
        })

      assert html =~ "https://open.spotify.com/embed/album/7dI5ylJ"
    end

    test "renders the oEmbed markup reddit provided", %{conn: conn} do
      {_release, html} =
        open_modal(conn, %{
          embed: %{"provider_name" => "Spotify", "html" => "<iframe src=\"spotify\"></iframe>"}
        })

      assert html =~ "<iframe src=\"spotify\"></iframe>"
    end

    test "renders the thumbnail when the release has no embed", %{conn: conn} do
      {release, html} = open_modal(conn, %{embed: nil})

      refute html =~ "<iframe"
      assert html =~ ~s|src="#{release.thumbnail_url}"|
    end

    test "falls back to the thumbnail when the embed data can't be played", %{conn: conn} do
      {release, html} = open_modal(conn, %{embed: %{"provider_name" => "Spotify"}})

      refute html =~ "<iframe"
      assert html =~ ~s|src="#{release.thumbnail_url}"|
    end
  end
end
