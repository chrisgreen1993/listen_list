defmodule Mix.Tasks.BackfillReleaseEmbedsTest do
  use ListenList.DataCase

  import ListenList.ReleasesFixtures

  alias ListenList.Releases

  # Spotify resolves from the url alone, and hosts we don't support are skipped, so these tests
  # never touch the network.
  test "resolves spotify releases from their url" do
    release =
      release_fixture(%{
        reddit_id: "backfill-spotify",
        url: "https://open.spotify.com/album/7dI5ylJAXD8DmLeBlhOcMp?si=abc"
      })

    Mix.Tasks.BackfillReleaseEmbeds.run([])

    assert %{
             "provider_name" => "Spotify",
             "item_type" => "album",
             "item_id" => "7dI5ylJAXD8DmLeBlhOcMp"
           } =
             Releases.get_release!(release.id).embed
  end

  test "leaves releases from unsupported hosts alone" do
    release =
      release_fixture(%{reddit_id: "backfill-youtube", url: "https://youtu.be/Uf0QLCMkgPQ"})

    Mix.Tasks.BackfillReleaseEmbeds.run([])

    assert Releases.get_release!(release.id).embed == nil
  end

  test "leaves rejected releases alone" do
    release =
      release_fixture(%{
        reddit_id: "backfill-rejected",
        url: "https://open.spotify.com/album/7dI5ylJAXD8DmLeBlhOcMp",
        import_status: :rejected
      })

    Mix.Tasks.BackfillReleaseEmbeds.run([])

    assert Releases.get_release!(release.id).embed == nil
  end

  test "keeps an embed a release already has" do
    existing = %{"provider_name" => "Spotify", "item_type" => "album", "item_id" => "existing"}

    release =
      release_fixture(%{
        reddit_id: "backfill-has-embed",
        url: "https://open.spotify.com/album/7dI5ylJAXD8DmLeBlhOcMp",
        embed: existing
      })

    Mix.Tasks.BackfillReleaseEmbeds.run([])

    assert Releases.get_release!(release.id).embed == existing
  end

  test "paces every Bandcamp request, including requests in the same batch" do
    for id <- ["pace-one", "pace-two"] do
      release_fixture(%{reddit_id: id, url: "https://artist.bandcamp.com/album/#{id}"})
    end

    parent = self()
    sleeper = fn ms -> send(parent, {:paused, ms}) end

    resolver = fn url ->
      send(parent, {:fetched, url})
      {:ok, %{"provider_name" => "BandCamp", "item_type" => "album", "item_id" => 123}}
    end

    assert %{updated: 2} =
             Mix.Tasks.BackfillReleaseEmbeds.run(["25", "500"],
               resolver: resolver,
               sleeper: sleeper
             )

    assert_receive {:paused, 500}
    assert_receive {:fetched, _}
    assert_receive {:paused, 500}
    assert_receive {:fetched, _}
    refute_receive {:paused, _}
  end

  test "stops on throttling and resumes on the next run" do
    for id <- ["throttle-one", "throttle-two"] do
      release_fixture(%{reddit_id: id, url: "https://artist.bandcamp.com/album/#{id}"})
    end

    parent = self()

    throttled = fn url ->
      send(parent, {:attempted, url})
      {:throttled, 429}
    end

    assert %{updated: 0} =
             Mix.Tasks.BackfillReleaseEmbeds.run(["25", "0"], resolver: throttled)

    assert_receive {:attempted, _}
    refute_receive {:attempted, _}

    resolver = fn _ ->
      {:ok, %{"provider_name" => "BandCamp", "item_type" => "album", "item_id" => 123}}
    end

    assert %{updated: 2} =
             Mix.Tasks.BackfillReleaseEmbeds.run(["25", "0"], resolver: resolver)
  end

  test "is safe to run again" do
    release =
      release_fixture(%{
        reddit_id: "backfill-twice",
        url: "https://open.spotify.com/track/3KlXQiQMbAnGz3cXADWMed"
      })

    Mix.Tasks.BackfillReleaseEmbeds.run([])
    resolved = Releases.get_release!(release.id).embed

    assert %{updated: 0} = Mix.Tasks.BackfillReleaseEmbeds.run([])
    assert Releases.get_release!(release.id).embed == resolved
  end
end
