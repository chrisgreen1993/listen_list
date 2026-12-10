defmodule ListenList.ReleasesTest do
  use ListenList.DataCase

  alias ListenList.Releases

  describe "releases" do
    alias ListenList.Releases.Release

    import ListenList.ReleasesFixtures

    @invalid_attrs %{url: nil}

    test "list_releases/0 returns all releases" do
      release = release_fixture()
      assert Releases.list_releases() == [release]
    end

    test "get_release!/1 returns the release with given id" do
      release = release_fixture()
      assert Releases.get_release!(release.id) == release
    end

    test "create_release/1 with valid data creates a release" do
      valid_attrs = %{
        album: "some album",
        artist: "some artist",
        url: "some url",
        reddit_id: "some reddit_id",
        score: 1,
        post_url: "some post_url",
        thumbnail_url: "some_thumbnail_url",
        post_raw: %{},
        post_created_at: DateTime.from_unix!(0),
        import_status: :auto,
        import_type: :api
      }

      assert {:ok, %Release{} = release} = Releases.create_release(valid_attrs)
      assert release.artist == "some artist"
      assert release.url == "some url"
    end

    test "create_release/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Releases.create_release(@invalid_attrs)
    end

    test "update_release/2 with valid data updates the release" do
      release = release_fixture()
      update_attrs = %{artist: "some updated artist", url: "some updated url"}

      assert {:ok, %Release{} = release} = Releases.update_release(release, update_attrs)
      assert release.artist == "some updated artist"
      assert release.url == "some updated url"
    end

    test "update_release/2 with invalid data returns error changeset" do
      release = release_fixture()
      assert {:error, %Ecto.Changeset{}} = Releases.update_release(release, @invalid_attrs)
      assert release == Releases.get_release!(release.id)
    end

    test "delete_release/1 deletes the release" do
      release = release_fixture()
      assert {:ok, %Release{}} = Releases.delete_release(release)
      assert_raise Ecto.NoResultsError, fn -> Releases.get_release!(release.id) end
    end

    test "change_release/1 returns a release changeset" do
      release = release_fixture()
      assert %Ecto.Changeset{} = Releases.change_release(release)
    end
  end

  describe "period windows" do
    import ListenList.ReleasesFixtures

    # The week ending Thursday 2020-01-09, counted back `weeks_ago` weeks.
    # placeholder replaced by helper
    @week_end %{weeks_ago: 0}

    defp week_end(weeks_ago), do: ~D[2020-01-09] |> Timex.shift(weeks: -weeks_ago)

    defp create_week(weeks_ago, count) do
      start_date = week_end(weeks_ago) |> Timex.shift(weeks: -1) |> Date.add(1)

      for i <- 1..count do
        release_fixture(%{
          reddit_id: "window-test-#{weeks_ago}-#{i}",
          score: 100 - i,
          post_created_at: DateTime.new!(start_date, ~T[12:00:00], "Etc/UTC")
        })
      end
    end

    test "fetch_period_window/4 returns the fetched window and its ends" do
      create_week(0, 6)
      create_week(1, 6)

      fetch = Releases.fetch_period_window(~D[2020-01-09], :week, [], max_periods: 2)

      assert length(fetch.periods) == 2
      assert fetch.ends == [week_end(0), week_end(1)]
      assert fetch.new_ends == fetch.ends
    end

    test "fetch_period_window/4 flags periods already in the window as not new" do
      create_week(0, 6)

      fetch =
        Releases.fetch_period_window(~D[2020-01-09], :week, [week_end(0)], max_periods: 1)

      # The fetch only found periods that are already on screen: the feed has
      # reached its end in that direction and must not re-stream them.
      assert fetch.ends == [week_end(0)]
      assert fetch.new_ends == []
    end

    test "callers that omit scan_windows keep the strict behaviour" do
      create_week(0, 6)

      # The weekly email calls like this — no scan_windows. This used to raise
      # MatchError because the merged keyword order no longer matched the
      # options pattern.
      # The direct contract takes a DateTime, like the email's call does.
      end_date = DateTime.new!(~D[2020-01-09], ~T[00:00:00], "Etc/UTC")

      periods =
        Releases.list_top_releases_grouped_by_period(end_date, :week,
          max_per_period: 4,
          max_periods: 1
        )

      assert [%{period_end: period_end, releases: releases}] = periods
      assert period_end == week_end(0)
      assert length(releases) == 4
    end

    test "fetch_period_window/4 skips quiet weeks when scan_windows allows it" do
      create_week(0, 6)
      create_week(1, 2)
      create_week(2, 6)

      strict =
        Releases.fetch_period_window(~D[2020-01-09], :week, [],
          max_periods: 2,
          scan_windows: 0
        )

      # Without scanning, the quiet week (2 releases) ends the search early:
      # only the first, dense week is returned.
      assert strict.ends == [week_end(0)]

      scanning =
        Releases.fetch_period_window(~D[2020-01-09], :week, [],
          max_periods: 2,
          scan_windows: 1
        )

      # The quiet week (2 releases, below the minimum) is skipped.
      assert scanning.ends == [week_end(0), week_end(2)]
      assert Enum.find(scanning.periods, &(&1.period_end == week_end(1))) == nil
    end
  end
end
