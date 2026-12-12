defmodule Mix.Tasks.MigrateReleaseEmbedsTest do
  use ListenList.DataCase

  import ListenList.ReleasesFixtures

  alias ListenList.Releases

  @spotify_markup %{
    "provider_name" => "Spotify",
    "html" =>
      ~s|<iframe class="embedly-embed" src="https://cdn.embedly.com/widgets/media.html?src=https%3A%2F%2Fopen.spotify.com%2Fembed%2Falbum%2F25vAyjfccw1CQoiNAPJWuy%3Futm_source%3Doembed&display_name=Spotify"></iframe>|
  }

  @bandcamp_markup %{
    "provider_name" => "BandCamp",
    "html" =>
      ~s|<iframe class="embedly-embed" src="https://cdn.embedly.com/widgets/media.html?src=https%3A%2F%2Fbandcamp.com%2FEmbeddedPlayer%2Fv%3D2%2Falbum%3D1099299603%2Fsize%3Dlarge%2F&display_name=BandCamp"></iframe>|
  }

  @youtube_markup %{
    "provider_name" => "YouTube",
    "html" => ~s|<iframe src="https://www.youtube.com/embed/sLdlh1OVnfM?feature=oembed"></iframe>|
  }

  test "converts spotify and bandcamp markup into a provider and id" do
    spotify = release_fixture(%{reddit_id: "migrate-spotify", embed: @spotify_markup})
    bandcamp = release_fixture(%{reddit_id: "migrate-bandcamp", embed: @bandcamp_markup})

    Mix.Tasks.MigrateReleaseEmbeds.run([])

    assert %{
             "provider_name" => "Spotify",
             "item_type" => "album",
             "item_id" => "25vAyjfccw1CQoiNAPJWuy"
           } =
             Releases.get_release!(spotify.id).embed

    assert %{"provider_name" => "BandCamp", "item_type" => "album", "item_id" => 1_099_299_603} =
             Releases.get_release!(bandcamp.id).embed
  end

  test "leaves markup for providers we don't play ourselves" do
    youtube = release_fixture(%{reddit_id: "migrate-youtube", embed: @youtube_markup})

    Mix.Tasks.MigrateReleaseEmbeds.run([])

    assert Releases.get_release!(youtube.id).embed == @youtube_markup
  end

  test "leaves releases without an embed alone" do
    release = release_fixture(%{reddit_id: "migrate-empty", embed: nil})

    Mix.Tasks.MigrateReleaseEmbeds.run([])

    assert Releases.get_release!(release.id).embed == nil
  end

  test "is safe to run again" do
    release = release_fixture(%{reddit_id: "migrate-twice", embed: @bandcamp_markup})

    Mix.Tasks.MigrateReleaseEmbeds.run([])
    converted = Releases.get_release!(release.id).embed

    assert %{converted: 0} = Mix.Tasks.MigrateReleaseEmbeds.run([])
    assert Releases.get_release!(release.id).embed == converted
  end

  test "reports how many releases were converted and left as markup" do
    release_fixture(%{reddit_id: "migrate-count-a", embed: @spotify_markup})
    release_fixture(%{reddit_id: "migrate-count-b", embed: @youtube_markup})

    assert %{converted: 1, as_markup: 1} = Mix.Tasks.MigrateReleaseEmbeds.run([])
  end
end
