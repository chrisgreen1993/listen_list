defmodule ListenList.ReleasesTest do
  use ListenList.DataCase

  alias ListenList.Releases
  alias ListenList.Utils.Time
  alias ListenList.Reddit.Embed

  describe "search_releases/3" do
    import ListenList.ReleasesFixtures

    test "matches a case-insensitive substring in either field and returns each release once" do
      artist = release_fixture(%{artist: "Amber Atlas", album: nil})
      album = release_fixture(%{album: "The Amber Hour", artist: nil, import_status: :manual})
      both = release_fixture(%{artist: "Amber Atlas", album: "The Amber Hour"})
      release_fixture(%{url: "https://example.com/amber", post_url: "https://example.org/amber"})

      assert Enum.map(Releases.search_releases("  mBeR  ", 20, 0), & &1.id) ==
               [both.id, album.id, artist.id]
    end

    test "does not match across fields or return hidden releases" do
      release_fixture(%{artist: "Amber Atlas", album: "Glass Harbor"})
      release_fixture(%{artist: "Hidden Amber", import_status: :in_review})
      release_fixture(%{album: "Hidden Amber", import_status: :rejected})

      assert Releases.search_releases("amber harbor", 20, 0) == []
      assert Releases.search_releases("hidden amber", 20, 0) == []
      assert Releases.search_releases(" \t ", 20, 0) == []
    end

    test "treats percent, underscore, and backslash as literal characters" do
      percent = release_fixture(%{album: "100% Real"})
      underscore = release_fixture(%{album: "One_Two"})
      backslash = release_fixture(%{artist: ~S(One\Two)})
      release_fixture(%{album: "One Two"})

      assert Enum.map(Releases.search_releases("%", 20, 0), & &1.id) == [percent.id]
      assert Enum.map(Releases.search_releases("_", 20, 0), & &1.id) == [underscore.id]
      assert Enum.map(Releases.search_releases("\\", 20, 0), & &1.id) == [backslash.id]
    end

    test "sorts newest posts first, breaks ties by descending id, and applies limit and offset" do
      new = ~U[2026-01-01 00:00:00Z]
      first = release_fixture(%{post_created_at: new})
      older = release_fixture(%{post_created_at: ~U[2025-01-01 00:00:00Z]})
      second = release_fixture(%{post_created_at: new})

      assert Enum.map(Releases.search_releases("some", 2, 0), & &1.id) == [second.id, first.id]
      assert Enum.map(Releases.search_releases("some", 2, 2), & &1.id) == [older.id]
      assert Releases.search_releases("some", 2, 3) == []
    end
  end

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

    test "reuses an existing embed instead of fetching it again" do
      embed = %{"provider_name" => "BandCamp", "item_type" => "album", "item_id" => 123}
      release = release_fixture(%{url: "https://artist.bandcamp.com/album/a", embed: embed})
      incoming = %{reddit_id: release.reddit_id, url: release.url, embed: nil}
      parent = self()
      resolver = fn _ -> send(parent, :fetched) end

      assert [%{embed: ^embed}] =
               [incoming] |> Releases.reuse_existing_embeds() |> Embed.attach_embeds(resolver)

      refute_received :fetched
    end

    test "retries an empty stored embed" do
      release =
        release_fixture(%{url: "https://artist.bandcamp.com/album/a", embed: %{"html" => nil}})

      incoming = %{reddit_id: release.reddit_id, url: release.url, embed: nil}
      embed = %{"provider_name" => "BandCamp", "item_type" => "album", "item_id" => 123}
      resolver = fn _ -> embed end

      assert [%{embed: ^embed}] =
               [incoming] |> Releases.reuse_existing_embeds() |> Embed.attach_embeds(resolver)
    end

    test "converts legacy markup when reimporting a migrated release" do
      embed = %{"provider_name" => "Spotify", "item_type" => "album", "item_id" => "abc"}
      release = release_fixture(%{embed: embed})

      incoming =
        release
        |> Release.to_storable_map()
        |> Map.put(:embed, %{
          "html" => ~s|<iframe src="https://open.spotify.com/embed/album/abc"></iframe>|
        })

      Releases.create_or_update_releases([incoming])

      assert Releases.get_release!(release.id).embed == embed
    end
  end

  describe "period windows" do
    import ListenList.ReleasesFixtures

    # The week ending Thursday 2020-01-09, counted back `weeks_ago` weeks.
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

    test "a sparse restored window issues one query per scanned batch" do
      for weeks_ago <- 0..30//2, do: create_week(weeks_ago, 5)

      handler_id = "period-query-#{System.unique_integer([:positive])}"
      test_pid = self()

      :ok =
        :telemetry.attach(
          handler_id,
          [:listen_list, :repo, :query],
          fn _event, _measurements, metadata, _config ->
            send(test_pid, {:release_query, metadata.query})
          end,
          nil
        )

      on_exit(fn -> :telemetry.detach(handler_id) end)

      fetch =
        Releases.fetch_period_window(~D[2020-01-09], :week, [],
          max_periods: 15,
          scan_windows: 2
        )

      assert length(fetch.periods) == 15
      assert fetch.ends == Enum.map(0..28//2, &week_end/1)
      assert_receive {:release_query, first_query}
      assert first_query =~ "LATERAL"
      assert_receive {:release_query, second_query}
      assert second_query =~ "LATERAL"
      refute_receive {:release_query, _}
    end

    test "batched lookup respects month and year boundaries" do
      for {period, end_date, newest_date, older_date} <- [
            {:month, ~D[2020-03-01], ~D[2020-02-29], ~D[2020-01-01]},
            {:year, ~D[2020-01-01], ~D[2019-12-31], ~D[2018-01-01]}
          ] do
        for {date, index} <- Enum.with_index([newest_date, older_date]) do
          for release_number <- 1..4 do
            release_fixture(%{
              reddit_id: "#{period}-#{index}-#{release_number}",
              post_created_at: DateTime.new!(date, ~T[12:00:00], "Etc/UTC")
            })
          end
        end

        periods =
          Releases.list_top_releases_grouped_by_period(
            DateTime.new!(end_date, ~T[00:00:00], "Etc/UTC"),
            period,
            max_periods: 2,
            max_per_period: 4
          )

        assert Enum.map(periods, & &1.period_end) ==
                 [end_date, Timex.shift(end_date, [{Time.period_unit(period), -1}])]

        assert Enum.all?(periods, &(length(&1.releases) == 4))
      end
    end

    test "batched periods keep the same score ordering and exclude unqualified releases" do
      week = week_end(0) |> Timex.shift(weeks: -1) |> Date.add(1)
      date_time = DateTime.new!(week, ~T[12:00:00], "Etc/UTC")

      for {id, score, status} <- [
            {"low", 1, :auto},
            {"tie-first", 10, :manual},
            {"tie-second", 10, :auto},
            {"excluded", 100, :in_review}
          ] do
        release_fixture(%{
          reddit_id: id,
          artist: id,
          score: score,
          import_status: status,
          post_created_at: date_time
        })
      end

      periods =
        Releases.list_top_releases_grouped_by_period(
          DateTime.new!(week_end(0), ~T[00:00:00], "Etc/UTC"),
          :week,
          max_periods: 1,
          max_per_period: 2,
          min_per_period: 2
        )

      assert [%{releases: releases}] = periods
      assert Enum.map(releases, & &1.artist) == ["tie-first", "tie-second"]
    end
  end
end
