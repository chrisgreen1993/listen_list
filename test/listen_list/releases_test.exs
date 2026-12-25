defmodule ListenList.ReleasesTest do
  use ListenList.DataCase

  alias ListenList.Releases
  alias ListenList.Utils.Time
  alias ListenList.Reddit.Embed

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

    test "keeps an existing thumbnail when a reimport has no artwork" do
      release =
        release_fixture(%{
          reddit_id: "thumbnail-preserve",
          thumbnail_url: "https://example.com/art.jpg"
        })

      incoming =
        release
        |> Release.to_storable_map()
        |> Map.put(:thumbnail_url, nil)

      Releases.create_or_update_releases([incoming])

      assert Releases.get_release!(release.id).thumbnail_url == "https://example.com/art.jpg"
    end

    test "updates an existing thumbnail when a reimport has artwork" do
      release = release_fixture(%{reddit_id: "thumbnail-update", thumbnail_url: nil})

      incoming =
        release
        |> Release.to_storable_map()
        |> Map.put(:thumbnail_url, "https://example.com/new-art.jpg")

      Releases.create_or_update_releases([incoming])

      assert Releases.get_release!(release.id).thumbnail_url ==
               "https://example.com/new-art.jpg"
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
          artist: "Artist #{weeks_ago}-#{i}",
          album: "Album #{weeks_ago}-#{i}",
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
          min_per_period: 4,
          max_periods: 2,
          scan_windows: 0
        )

      # Without scanning, the quiet week (2 releases) ends the search early:
      # only the first, dense week is returned.
      assert strict.ends == [week_end(0)]

      scanning =
        Releases.fetch_period_window(~D[2020-01-09], :week, [],
          min_per_period: 4,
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
              artist: "Artist #{period}-#{index}-#{release_number}",
              album: "Album #{period}-#{index}-#{release_number}",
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

    test "list_releases_for_period/4 keeps one release per artist and album" do
      date_time = DateTime.new!(~D[2020-01-06], ~T[12:00:00], "Etc/UTC")
      start_date = DateTime.new!(~D[2020-01-02], ~T[00:00:00], "Etc/UTC")
      end_date = DateTime.new!(~D[2020-01-09], ~T[00:00:00], "Etc/UTC")

      release_fixture(%{
        reddit_id: "dup-low",
        artist: "The Band",
        album: "Great Album",
        score: 10,
        post_created_at: date_time
      })

      release_fixture(%{
        reddit_id: "dup-high",
        artist: "  the  band ",
        album: "GREAT ALBUM",
        score: 50,
        post_created_at: date_time
      })

      release_fixture(%{
        reddit_id: "other",
        artist: "Other Artist",
        album: "Other Album",
        score: 20,
        post_created_at: date_time
      })

      releases = Releases.list_releases_for_period(start_date, end_date, 10)

      assert length(releases) == 2
      assert Enum.map(releases, & &1.score) == [50, 20]
      assert hd(releases).artist == "  the  band "
    end

    test "list_releases_for_period/4 deduplicates before applying the limit" do
      date_time = DateTime.new!(~D[2020-01-06], ~T[12:00:00], "Etc/UTC")
      start_date = DateTime.new!(~D[2020-01-02], ~T[00:00:00], "Etc/UTC")
      end_date = DateTime.new!(~D[2020-01-09], ~T[00:00:00], "Etc/UTC")

      for {id, artist, score} <- [
            {"dup-1", "Duplicate", 100},
            {"dup-2", "Duplicate", 90},
            {"unique-1", "Unique One", 50},
            {"unique-2", "Unique Two", 40}
          ] do
        release_fixture(%{
          reddit_id: id,
          artist: artist,
          album: "Album",
          score: score,
          post_created_at: date_time
        })
      end

      releases = Releases.list_releases_for_period(start_date, end_date, 2)
      assert Enum.map(releases, & &1.score) == [100, 50]
    end

    test "period windows deduplicate releases and still fill the period" do
      date_time = DateTime.new!(~D[2020-01-06], ~T[12:00:00], "Etc/UTC")

      for {id, artist, score} <- [
            {"dup-1", "Duplicate", 100},
            {"dup-2", "Duplicate", 90},
            {"unique-1", "Unique One", 50},
            {"unique-2", "Unique Two", 40},
            {"unique-3", "Unique Three", 30}
          ] do
        release_fixture(%{
          reddit_id: id,
          artist: artist,
          album: "Album",
          score: score,
          post_created_at: date_time
        })
      end

      periods =
        Releases.list_top_releases_grouped_by_period(
          DateTime.new!(week_end(0), ~T[00:00:00], "Etc/UTC"),
          :week,
          max_per_period: 3,
          max_periods: 1,
          min_per_period: 3
        )

      assert [%{releases: releases}] = periods
      assert Enum.map(releases, & &1.score) == [100, 50, 40]
    end

    test "releases without an artist or album are not treated as duplicates" do
      date_time = DateTime.new!(~D[2020-01-06], ~T[12:00:00], "Etc/UTC")
      start_date = DateTime.new!(~D[2020-01-02], ~T[00:00:00], "Etc/UTC")
      end_date = DateTime.new!(~D[2020-01-09], ~T[00:00:00], "Etc/UTC")

      for {id, score} <- [{"missing-1", 20}, {"missing-2", 10}] do
        release_fixture(%{
          reddit_id: id,
          artist: nil,
          album: nil,
          score: score,
          post_created_at: date_time
        })
      end

      assert length(Releases.list_releases_for_period(start_date, end_date, 10)) == 2
    end

    test "weekly email still requires four qualifying releases" do
      create_week(0, 3)

      assert Releases.list_top_releases_for_weekly_email() == nil
    end
  end

  describe "subreddit filtering" do
    import ListenList.ReleasesFixtures

    defp create_release(attrs) do
      release_fixture(
        Map.merge(
          %{
            album: "Album",
            score: 10,
            post_created_at: DateTime.new!(~D[2020-01-06], ~T[12:00:00], "Etc/UTC")
          },
          attrs
        )
      )
    end

    test "list_releases_for_period/4 filters before deduplicating by artist and album" do
      create_release(%{
        reddit_id: "shared-indie",
        artist: "Shared Artist",
        subreddit: "indieheads",
        score: 100
      })

      create_release(%{
        reddit_id: "shared-hiphop",
        artist: "Shared Artist",
        subreddit: "hiphopheads",
        score: 50
      })

      create_release(%{
        reddit_id: "indie-only",
        artist: "Indie Only",
        subreddit: "indieheads",
        score: 30
      })

      create_release(%{
        reddit_id: "hiphop-only",
        artist: "HipHop Only",
        subreddit: "hiphopheads",
        score: 40
      })

      start_date = DateTime.new!(~D[2020-01-02], ~T[00:00:00], "Etc/UTC")
      end_date = DateTime.new!(~D[2020-01-09], ~T[00:00:00], "Etc/UTC")

      all = Releases.list_releases_for_period(start_date, end_date, 10)

      assert Enum.map(all, &{&1.artist, &1.subreddit}) == [
               {"Shared Artist", "indieheads"},
               {"HipHop Only", "hiphopheads"},
               {"Indie Only", "indieheads"}
             ]

      hiphop =
        Releases.list_releases_for_period(start_date, end_date, 10, subreddits: ["hiphopheads"])

      assert Enum.map(hiphop, &{&1.artist, &1.score, &1.subreddit}) == [
               {"Shared Artist", 50, "hiphopheads"},
               {"HipHop Only", 40, "hiphopheads"}
             ]

      indie =
        Releases.list_releases_for_period(start_date, end_date, 10, subreddits: ["indieheads"])

      assert Enum.map(indie, &{&1.artist, &1.score, &1.subreddit}) == [
               {"Shared Artist", 100, "indieheads"},
               {"Indie Only", 30, "indieheads"}
             ]

      assert Releases.list_releases_for_period(start_date, end_date, 10, subreddits: []) == []
    end

    test "period windows apply the subreddit filter before qualifying a period" do
      week = week_end(0) |> Timex.shift(weeks: -1) |> Date.add(1)
      date_time = DateTime.new!(week, ~T[12:00:00], "Etc/UTC")

      for {subreddit, count} <- [{"indieheads", 4}, {"hiphopheads", 4}],
          i <- 1..count do
        create_release(%{
          reddit_id: "#{subreddit}-#{i}",
          artist: "#{subreddit} Artist #{i}",
          album: "#{subreddit} Album #{i}",
          subreddit: subreddit,
          score: 100 - i,
          post_created_at: date_time
        })
      end

      periods =
        Releases.list_top_releases_grouped_by_period(
          DateTime.new!(week_end(0), ~T[00:00:00], "Etc/UTC"),
          :week,
          max_per_period: 4,
          max_periods: 1,
          min_per_period: 4,
          subreddits: ["hiphopheads"]
        )

      assert [%{releases: releases}] = periods
      assert length(releases) == 4
      assert Enum.all?(releases, &(&1.subreddit == "hiphopheads"))

      assert [] =
               Releases.list_top_releases_grouped_by_period(
                 DateTime.new!(week_end(0), ~T[00:00:00], "Etc/UTC"),
                 :week,
                 max_per_period: 4,
                 max_periods: 1,
                 min_per_period: 4,
                 subreddits: ["popheads"]
               )
    end
  end
end
