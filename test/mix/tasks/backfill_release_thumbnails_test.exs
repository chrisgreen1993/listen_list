defmodule Mix.Tasks.BackfillReleaseThumbnailsTest do
  use ListenList.DataCase

  import ListenList.ReleasesFixtures

  alias ListenList.Releases

  defp preview_details(url) do
    %{
      "preview" => %{
        "images" => [%{"source" => %{"url" => url}}]
      }
    }
  end

  test "backfills missing artwork from Reddit post details" do
    release =
      release_fixture(%{
        reddit_id: "thumb-backfill-1",
        thumbnail_url: nil
      })

    url = "https://external-preview.redd.it/art.jpg?a=1&amp;b=2"

    assert %{updated: 1, missing: 0} =
             Mix.Tasks.BackfillReleaseThumbnails.run([],
               details_fetcher: fn ids ->
                 assert ids == ["thumb-backfill-1"]
                 %{"thumb-backfill-1" => preview_details(url)}
               end
             )

    assert Releases.get_release!(release.id).thumbnail_url ==
             "https://external-preview.redd.it/art.jpg?a=1&b=2"
  end

  test "leaves releases without available artwork and reports them" do
    release = release_fixture(%{reddit_id: "thumb-backfill-none", thumbnail_url: nil})

    assert %{updated: 0, missing: 1} =
             Mix.Tasks.BackfillReleaseThumbnails.run([], details_fetcher: fn _ids -> %{} end)

    assert Releases.get_release!(release.id).thumbnail_url == nil
  end

  test "skips releases that already have artwork and rejected releases" do
    existing =
      release_fixture(%{
        reddit_id: "thumb-backfill-existing",
        thumbnail_url: "https://example.com/existing.jpg"
      })

    rejected =
      release_fixture(%{
        reddit_id: "thumb-backfill-rejected",
        thumbnail_url: nil,
        import_status: :rejected
      })

    parent = self()

    assert %{updated: 0, missing: 0} =
             Mix.Tasks.BackfillReleaseThumbnails.run([],
               details_fetcher: fn ids ->
                 send(parent, {:requested, ids})
                 %{}
               end
             )

    refute_received {:requested, _}
    assert Releases.get_release!(existing.id).thumbnail_url == "https://example.com/existing.jpg"
    assert Releases.get_release!(rejected.id).thumbnail_url == nil
  end

  test "is safe to run again" do
    release = release_fixture(%{reddit_id: "thumb-backfill-twice", thumbnail_url: nil})

    details_fetcher = fn ["thumb-backfill-twice"] ->
      %{"thumb-backfill-twice" => preview_details("https://external-preview.redd.it/art.jpg")}
    end

    assert %{updated: 1} =
             Mix.Tasks.BackfillReleaseThumbnails.run([], details_fetcher: details_fetcher)

    assert Releases.get_release!(release.id).thumbnail_url ==
             "https://external-preview.redd.it/art.jpg"

    assert %{updated: 0, missing: 0} =
             Mix.Tasks.BackfillReleaseThumbnails.run([], details_fetcher: details_fetcher)
  end
end
