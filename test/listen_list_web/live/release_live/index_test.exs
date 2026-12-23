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

  test "renders the index page when the current period has no releases", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/")

    assert html =~ "Send me new music"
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

  test "skips weeks without enough releases", %{conn: conn} do
    create_week(0, 6)
    create_week(1, 6)
    # A quiet stretch: two releases is below the minimum per period.
    create_week(2, 2)
    create_week(3, 6)

    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, period_block(0))
    assert has_element?(view, period_block(1))
    refute has_element?(view, period_block(2))
    # ... and the feed keeps going past it instead of ending there.
    assert has_element?(view, period_block(3))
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

  test "shows validation errors in the subscribe modal and keeps the email", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    view |> element(~s|button[phx-click="show_subscribe_modal"]|) |> render_click()

    assert has_element?(view, "#subscribe-modal-title")
    assert has_element?(view, "#subscribe-modal-description")

    view
    |> form("#subscribe-modal form", %{
      "subscriber" => %{"name" => "   ", "email" => "someone@example.com"}
    })
    |> render_submit()

    assert has_element?(view, "#subscribe-modal")

    assert has_element?(
             view,
             ~s|input#subscriber_name[aria-invalid="true"][aria-describedby="subscriber_name-error"]|
           )

    assert has_element?(view, "#subscriber_name-error")
    assert has_element?(view, ~s|input#subscriber_email[value="someone@example.com"]|)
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
