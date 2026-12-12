defmodule ListenListWeb.Components.ReleaseEmbedTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias ListenListWeb.Components.ReleaseEmbed

  defp release(embed) do
    %{
      album: "Room for the Elephant",
      artist: "Nils Frahm",
      url: "https://nilsfrahm.bandcamp.com/album/room-for-the-elephant",
      embed: embed
    }
  end

  defp render_embed(embed),
    do: render_component(&ReleaseEmbed.release_embed/1, release: release(embed))

  describe "bandcamp" do
    test "renders the large player with the artwork" do
      html =
        render_embed(%{
          "provider_name" => "BandCamp",
          "item_type" => "album",
          "item_id" => 2_981_052_713
        })

      assert html =~ ~s(style="border: 0; width: 350px; height: 470px;")
      assert html =~ "https://bandcamp.com/EmbeddedPlayer/album=2981052713/size=large/"
      assert html =~ "tracklist=false"
      refute html =~ "artwork=small"
    end

    test "uses a shorter player for tracks" do
      html =
        render_embed(%{
          "provider_name" => "BandCamp",
          "item_type" => "track",
          "item_id" => 1_239_642_624
        })

      assert html =~ ~s(height: 440px;)
      assert html =~ "https://bandcamp.com/EmbeddedPlayer/track=1239642624/"
    end

    test "includes a link for when the iframe doesn't load" do
      html =
        render_embed(%{"provider_name" => "BandCamp", "item_type" => "album", "item_id" => 1})

      assert html =~ ~s(<a href="https://nilsfrahm.bandcamp.com/album/room-for-the-elephant">)
      assert html =~ "Room for the Elephant by Nils Frahm"
    end

    test "escapes the release data in the link" do
      html =
        render_component(&ReleaseEmbed.release_embed/1,
          release: %{
            album: "Simon & Garfunkel <live>",
            artist: "A \"quoted\" artist",
            url: "https://example.bandcamp.com/album/a?x=1&y=2",
            embed: %{"provider_name" => "BandCamp", "item_type" => "album", "item_id" => 1}
          }
        )

      assert html =~ "Simon &amp; Garfunkel &lt;live&gt;"
      assert html =~ "A &quot;quoted&quot; artist"
      assert html =~ "album/a?x=1&amp;y=2"
    end
  end

  describe "spotify" do
    test "fills the width for albums" do
      html =
        render_embed(%{
          "provider_name" => "Spotify",
          "item_type" => "album",
          "item_id" => "7dI5ylJ"
        })

      assert html =~ ~s(src="https://open.spotify.com/embed/album/7dI5ylJ")
      assert html =~ ~s(width="100%")
      assert html =~ ~s(height="352")
    end

    test "uses a shorter player for tracks" do
      html =
        render_embed(%{
          "provider_name" => "Spotify",
          "item_type" => "track",
          "item_id" => "3KlXQiQM"
        })

      assert html =~ ~s(src="https://open.spotify.com/embed/track/3KlXQiQM")
      assert html =~ ~s(height="152")
    end
  end

  describe "oEmbed markup from reddit" do
    test "is rendered as-is" do
      html =
        render_embed(%{"provider_name" => "Spotify", "html" => "<iframe src=\"old\"></iframe>"})

      assert html =~ ~s(<iframe src="old"></iframe>)
    end

    test "is html decoded" do
      html = render_embed(%{"html" => "&lt;iframe src=&quot;old&quot;&gt;&lt;/iframe&gt;"})

      assert html =~ ~s(<iframe src="old"></iframe>)
    end
  end

  describe "release without an embed" do
    test "renders nothing for nil" do
      assert render_embed(nil) == ""
    end

    test "renders nothing for an unsupported provider" do
      assert render_embed(%{"provider_name" => "YouTube", "html" => nil}) == ""
    end

    test "renders nothing for embed data without an id" do
      assert render_embed(%{"provider_name" => "BandCamp", "item_type" => "album"}) == ""
    end
  end

  describe "embed?/1" do
    test "is true when there is something to render" do
      assert ReleaseEmbed.embed?(%{embed: %{"html" => "<iframe></iframe>"}})

      assert ReleaseEmbed.embed?(%{
               embed: %{"provider_name" => "BandCamp", "item_type" => "album", "item_id" => 1}
             })
    end

    test "is false when there isn't" do
      refute ReleaseEmbed.embed?(%{embed: nil})
      refute ReleaseEmbed.embed?(%{embed: %{"provider_name" => "Spotify"}})
      refute ReleaseEmbed.embed?(%{})
    end
  end
end
