defmodule ListenList.Reddit.EmbedTest do
  use ExUnit.Case
  alias ListenList.Reddit.Embed

  describe "supported_provider?" do
    test "returns true for supported providers" do
      assert Embed.supported_provider?(%{"provider_name" => "Spotify"})
      assert Embed.supported_provider?(%{"provider_name" => "BandCamp"})
    end

    test "returns false for unsupported providers" do
      refute Embed.supported_provider?(%{"provider_name" => "YouTube"})
    end
  end

  describe "extract_album_details" do
    test "extracts album and artist if the embed provider is Spotify and the release is an album" do
      embed_desc =
        "Listen to Embed Album 123!!! on Spotify. Embed Artist 123!!! · Album · 2024 · 11 songs."

      embed = %{"provider_name" => "Spotify", "description" => embed_desc}
      expected = %{album: "Embed Album 123!!!", artist: "Embed Artist 123!!!"}

      assert Embed.extract_album_details(embed) == expected
    end

    test "extracts album and artist if the embed provider is Spotify and the release is an Ep" do
      embed_desc =
        "Listen to Embed Album 123!!! on Spotify. Embed Artist 123!!! · Ep · 2024 · 11 songs."

      embed = %{"provider_name" => "Spotify", "description" => embed_desc}
      expected = %{album: "Embed Album 123!!!", artist: "Embed Artist 123!!!"}

      assert Embed.extract_album_details(embed) == expected
    end

    test "extracts album and artist if the embed provider is Spotify and the description uses the old format and the release is an album" do
      embed_desc =
        "Embed Album 123!!!, an animal, an album by Embed Artist 123!!! on Spotify"

      embed = %{"provider_name" => "Spotify", "description" => embed_desc}
      expected = %{album: "Embed Album 123!!!, an animal", artist: "Embed Artist 123!!!"}

      assert Embed.extract_album_details(embed) == expected
    end

    test "extracts album and artist if the embed provider is Spotify and the description uses the old format and the release is a single" do
      embed_desc =
        "Embed Album 123!!!, a test, a single by Embed Artist 123!!! on Spotify"

      embed = %{"provider_name" => "Spotify", "description" => embed_desc}
      expected = %{album: "Embed Album 123!!!, a test", artist: "Embed Artist 123!!!"}

      assert Embed.extract_album_details(embed) == expected
    end

    test "extracts album and artist if the embed provider is Spotify and the release is an album and the description is HTML encoded" do
      embed_desc =
        "Listen to Embed Album&#39;s 123!!! on Spotify. Embed Artist&#39;s 123!!! · Album · 2024 · 11 songs."

      embed = %{"provider_name" => "Spotify", "description" => embed_desc}
      expected = %{album: "Embed Album's 123!!!", artist: "Embed Artist's 123!!!"}

      assert Embed.extract_album_details(embed) == expected
    end

    test "returns nil if the embed provider is supported but the description cannot be parsed" do
      embed_desc =
        "Embed Album INCORRECT Embed Artist, released 24 May 2024 1. Track One 2. Track Two."

      embed = %{"provider_name" => "BandCamp", "description" => embed_desc}
      assert Embed.extract_album_details(embed) == nil
    end

    test "returns nil for unsupported providers" do
      provider_info = %{"provider_name" => "YouTube", "description" => "Some description"}
      assert Embed.extract_album_details(provider_info) == nil
    end

    test "extracts album and artist from the title if the embed provider is BandCamp" do
      embed_title =
        "Embed Album 123!!!, by Embed Artist 123!!!"

      embed = %{"provider_name" => "BandCamp", "title" => embed_title}
      expected = %{album: "Embed Album 123!!!", artist: "Embed Artist 123!!!"}

      assert Embed.extract_album_details(embed) == expected
    end

    test "extracts album and artist if the embed provider is BandCamp and the title is HTML encoded" do
      embed_title =
        "Embed Album&#39;s 123!!!, by Embed Artist&#39;s 123!!!"

      embed = %{"provider_name" => "BandCamp", "title" => embed_title}
      expected = %{album: "Embed Album's 123!!!", artist: "Embed Artist's 123!!!"}

      assert Embed.extract_album_details(embed) == expected
    end
  end

  # Trimmed down version of a bandcamp album page. The data we need is in the data-tralbum
  # attribute, HTML escaped, exactly as it appears on the real pages.
  @bandcamp_album_page ~s|<html><body>
    <div id="pagedata" data-blob="{&quot;some&quot;:&quot;other data&quot;}"></div>
    <script type="text/javascript" data-tralbum="{&quot;FREE&quot;:1,&quot;PAID&quot;:1,&quot;artist&quot;:&quot;Nils Frahm&quot;,&quot;current&quot;:{&quot;id&quot;:2981052713,&quot;type&quot;:&quot;album&quot;,&quot;title&quot;:&quot;Room for the Elephant&quot;},&quot;id&quot;:2981052713,&quot;item_type&quot;:&quot;album&quot;,&quot;url&quot;:&quot;https://nilsfrahm.bandcamp.com/album/room-for-the-elephant&quot;}" data-embed="track_play_auxiliary"></script>
  </body></html>|

  @bandcamp_track_page ~s|<html><body>
    <script type="text/javascript" data-tralbum="{&quot;artist&quot;:&quot;JFDR&quot;,&quot;current&quot;:{&quot;album_id&quot;:2553266066,&quot;id&quot;:1239642624,&quot;type&quot;:&quot;track&quot;,&quot;title&quot;:&quot;flow my tears&quot;},&quot;id&quot;:1239642624,&quot;item_type&quot;:&quot;track&quot;,&quot;url&quot;:&quot;https://jfdr.bandcamp.com/track/flow-my-tears&quot;}" data-embed="track_play_auxiliary"></script>
  </body></html>|

  describe "spotify_embed_from_url/1" do
    test "builds an iframe for albums and playlists" do
      for type <- ~w(album playlist artist show episode) do
        assert %{"provider_name" => "Spotify", "html" => html} =
                 Embed.spotify_embed_from_url(
                   "https://open.spotify.com/#{type}/7dI5ylJAXD8DmLeBlhOcMp"
                 )

        assert html =~ ~s(src="https://open.spotify.com/embed/#{type}/7dI5ylJAXD8DmLeBlhOcMp")
        assert html =~ ~s(height="352")
      end
    end

    test "builds a shorter iframe for tracks" do
      assert %{"html" => html} =
               Embed.spotify_embed_from_url(
                 "https://open.spotify.com/track/3KlXQiQMbAnGz3cXADWMed"
               )

      assert html =~ ~s(src="https://open.spotify.com/embed/track/3KlXQiQMbAnGz3cXADWMed")
      assert html =~ ~s(height="152")
    end

    test "handles locale prefixed urls" do
      assert %{"html" => html} =
               Embed.spotify_embed_from_url(
                 "https://open.spotify.com/intl-de/album/7dI5ylJAXD8DmLeBlhOcMp"
               )

      assert html =~ ~s(src="https://open.spotify.com/embed/album/7dI5ylJAXD8DmLeBlhOcMp")
    end

    test "ignores query params and fragments" do
      assert %{"html" => html} =
               Embed.spotify_embed_from_url(
                 "https://open.spotify.com/album/7dI5ylJAXD8DmLeBlhOcMp?si=abc#frag"
               )

      assert html =~ ~s(src="https://open.spotify.com/embed/album/7dI5ylJAXD8DmLeBlhOcMp")
    end

    test "returns nil for urls it can't build an embed for" do
      assert Embed.spotify_embed_from_url("https://example.com/album/123") == nil
      assert Embed.spotify_embed_from_url("https://open.spotify.com/collection/tracks") == nil
      assert Embed.spotify_embed_from_url(nil) == nil
    end
  end

  describe "bandcamp_embed_from_html/2" do
    test "builds an album player for album pages" do
      assert %{"provider_name" => "BandCamp", "html" => html} =
               Embed.bandcamp_embed_from_html(@bandcamp_album_page)

      assert html =~ ~s(src="https://bandcamp.com/EmbeddedPlayer/album=2981052713/)
      assert html =~ "tracklist=false"
    end

    test "uses the large player, sized like the markup Bandcamp generates" do
      assert %{"html" => html} = Embed.bandcamp_embed_from_html(@bandcamp_album_page)

      assert html =~ ~s(style="border: 0; width: 350px; height: 470px;")
      refute html =~ "artwork=small"
      assert html =~ ~s(<a href="https://nilsfrahm.bandcamp.com/album/room-for-the-elephant">)
      assert html =~ "Room for the Elephant by Nils Frahm"
    end

    test "builds a track player for track pages" do
      assert %{"provider_name" => "BandCamp", "html" => html} =
               Embed.bandcamp_embed_from_html(@bandcamp_track_page)

      assert html =~ ~s(src="https://bandcamp.com/EmbeddedPlayer/track=1239642624/)
      assert html =~ ~s(style="border: 0; width: 350px; height: 440px;")
      assert html =~ "flow my tears by JFDR"
    end

    test "escapes html in the fallback link" do
      page =
        ~s|<div data-tralbum="{&quot;artist&quot;:&quot;Simon &amp; Garfunkel&quot;,&quot;current&quot;:{&quot;title&quot;:&quot;A &lt; B&quot;},&quot;id&quot;:1,&quot;item_type&quot;:&quot;album&quot;,&quot;url&quot;:&quot;https://example.bandcamp.com/album/a?x=1&amp;y=2&quot;}"></div>|

      assert %{"html" => html} = Embed.bandcamp_embed_from_html(page)

      assert html =~ "A &lt; B by Simon &amp; Garfunkel"
      assert html =~ "https://example.bandcamp.com/album/a?x=1&amp;y=2"
    end

    test "returns nil when the page has no data-tralbum" do
      assert Embed.bandcamp_embed_from_html("<html><body>nope</body></html>") == nil
    end

    test "returns nil when the data-tralbum is not valid json" do
      assert Embed.bandcamp_embed_from_html(~s|<div data-tralbum="not json"></div>|) == nil
    end

    test "returns nil when the item type is not an album or a track" do
      page =
        ~s|<div data-tralbum="{&quot;id&quot;:1,&quot;item_type&quot;:&quot;package&quot;}"></div>|

      assert Embed.bandcamp_embed_from_html(page) == nil
    end

    test "returns nil when there is no id" do
      page = ~s|<div data-tralbum="{&quot;item_type&quot;:&quot;album&quot;}"></div>|
      assert Embed.bandcamp_embed_from_html(page) == nil
    end

    test "returns nil for private or deleted albums" do
      assert Embed.bandcamp_embed_from_html(nil) == nil
    end
  end

  describe "attach_embeds/1" do
    setup do
      parent = self()

      resolver = fn url ->
        send(parent, {:resolved, url})

        if String.contains?(url, "unresolvable") do
          nil
        else
          %{"provider_name" => "Fake", "html" => "<iframe src=\"#{url}\"></iframe>"}
        end
      end

      %{resolver: resolver}
    end

    test "adds an embed to releases that don't have one", %{resolver: resolver} do
      releases = [%{reddit_id: "a", url: "https://open.spotify.com/album/abc", embed: nil}]

      assert [
               %{
                 embed: %{
                   "html" => "<iframe src=\"https://open.spotify.com/album/abc\"></iframe>"
                 }
               }
             ] =
               Embed.attach_embeds(releases, resolver)
    end

    test "resolves each unique url once", %{resolver: resolver} do
      releases = [
        %{reddit_id: "a", url: "https://open.spotify.com/album/abc", embed: nil},
        %{reddit_id: "b", url: "https://open.spotify.com/album/abc", embed: nil}
      ]

      Embed.attach_embeds(releases, resolver)

      assert_received {:resolved, "https://open.spotify.com/album/abc"}
      refute_received {:resolved, _}
    end

    test "leaves releases that already have an embed alone", %{resolver: resolver} do
      embed = %{"provider_name" => "Spotify", "html" => "<iframe>existing</iframe>"}
      releases = [%{reddit_id: "a", url: "https://open.spotify.com/album/abc", embed: embed}]

      assert [%{embed: ^embed}] = Embed.attach_embeds(releases, resolver)
      refute_received {:resolved, _}
    end

    test "fills in an embed that doesn't have any html", %{resolver: resolver} do
      releases = [
        %{reddit_id: "a", url: "https://open.spotify.com/album/abc", embed: %{"html" => nil}}
      ]

      assert [%{embed: %{"provider_name" => "Fake"}}] = Embed.attach_embeds(releases, resolver)
    end

    test "doesn't resolve urls we can't embed", %{resolver: resolver} do
      releases = [%{reddit_id: "a", url: "https://youtu.be/xyz", embed: nil}]

      assert [%{embed: nil}] = Embed.attach_embeds(releases, resolver)
      refute_received {:resolved, _}
    end

    test "leaves the release alone when no embed could be resolved", %{resolver: resolver} do
      releases = [
        %{reddit_id: "a", url: "https://nilsfrahm.bandcamp.com/album/unresolvable", embed: nil}
      ]

      assert [%{embed: nil, reddit_id: "a"}] = Embed.attach_embeds(releases, resolver)
    end

    test "leaves the release alone when the resolver raises" do
      releases = [%{reddit_id: "a", url: "https://open.spotify.com/album/abc", embed: nil}]
      resolver = fn _url -> raise "boom" end

      assert [%{embed: nil, reddit_id: "a"}] = Embed.attach_embeds(releases, resolver)
    end

    test "keeps the order and the rest of the release data", %{resolver: resolver} do
      releases = [
        %{reddit_id: "a", url: "https://open.spotify.com/album/abc", embed: nil, score: 1},
        %{reddit_id: "b", url: "https://youtu.be/xyz", embed: nil, score: 2},
        %{reddit_id: "c", url: "https://open.spotify.com/track/def", embed: nil, score: 3}
      ]

      assert [%{reddit_id: "a"}, %{reddit_id: "b"}, %{reddit_id: "c"}] =
               Embed.attach_embeds(releases, resolver)
    end
  end
end
