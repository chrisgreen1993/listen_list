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

  describe "spotify_embed/1" do
    test "resolves the item type and id for albums and playlists" do
      for type <- ~w(album playlist artist show episode) do
        assert Embed.spotify_embed("https://open.spotify.com/#{type}/7dI5ylJAXD8DmLeBlhOcMp") ==
                 %{
                   "provider_name" => "Spotify",
                   "item_type" => type,
                   "item_id" => "7dI5ylJAXD8DmLeBlhOcMp"
                 }
      end
    end

    test "resolves tracks" do
      assert Embed.spotify_embed("https://open.spotify.com/track/3KlXQiQMbAnGz3cXADWMed") ==
               %{
                 "provider_name" => "Spotify",
                 "item_type" => "track",
                 "item_id" => "3KlXQiQMbAnGz3cXADWMed"
               }
    end

    test "handles locale prefixed urls" do
      assert %{"item_type" => "album", "item_id" => "7dI5ylJAXD8DmLeBlhOcMp"} =
               Embed.spotify_embed(
                 "https://open.spotify.com/intl-de/album/7dI5ylJAXD8DmLeBlhOcMp"
               )
    end

    test "ignores query params and fragments" do
      assert %{"item_type" => "album", "item_id" => "7dI5ylJAXD8DmLeBlhOcMp"} =
               Embed.spotify_embed(
                 "https://open.spotify.com/album/7dI5ylJAXD8DmLeBlhOcMp?si=abc#frag"
               )
    end

    test "returns nil for urls it can't resolve" do
      assert Embed.spotify_embed("https://example.com/album/123") == nil
      assert Embed.spotify_embed("https://open.spotify.com/collection/tracks") == nil
      assert Embed.spotify_embed(nil) == nil
    end
  end

  describe "resolve_embed/2" do
    test "resolves spotify without fetching anything" do
      fetcher = fn _url -> flunk("spotify should not make a request") end

      assert {:ok, %{"provider_name" => "Spotify", "item_type" => "album", "item_id" => "abc"}} =
               Embed.resolve_embed("https://open.spotify.com/album/abc", fetcher)
    end

    test "resolves bandcamp from the page" do
      fetcher = fn _url -> {:ok, @bandcamp_album_page} end

      assert {:ok, %{"provider_name" => "BandCamp", "item_id" => 2_981_052_713}} =
               Embed.resolve_embed(
                 "https://nilsfrahm.bandcamp.com/album/room-for-the-elephant",
                 fetcher
               )
    end

    test "reports when bandcamp throttles us" do
      for status <- [403, 429] do
        fetcher = fn _url -> {:error, {:status, status}} end

        assert {:throttled, ^status} =
                 Embed.resolve_embed("https://nilsfrahm.bandcamp.com/album/x", fetcher)
      end
    end

    test "is unresolved for other errors, missing pages and unsupported urls" do
      assert :unresolved =
               Embed.resolve_embed(
                 "https://nilsfrahm.bandcamp.com/album/x",
                 fn _url -> {:error, {:status, 404}} end
               )

      assert :unresolved =
               Embed.resolve_embed(
                 "https://nilsfrahm.bandcamp.com/album/x",
                 fn _url -> {:error, :timeout} end
               )

      assert :unresolved =
               Embed.resolve_embed(
                 "https://nilsfrahm.bandcamp.com/album/x",
                 fn _url -> {:ok, "<html>nothing here</html>"} end
               )

      assert :unresolved = Embed.resolve_embed("https://youtu.be/xyz")
    end
  end

  describe "bandcamp_embed_from_html/2" do
    test "resolves the item type and id for album pages" do
      assert Embed.bandcamp_embed_from_html(@bandcamp_album_page) == %{
               "provider_name" => "BandCamp",
               "item_type" => "album",
               "item_id" => 2_981_052_713
             }
    end

    test "resolves the item type and id for track pages" do
      assert Embed.bandcamp_embed_from_html(@bandcamp_track_page) == %{
               "provider_name" => "BandCamp",
               "item_type" => "track",
               "item_id" => 1_239_642_624
             }
    end

    test "stores the provider and id rather than any markup" do
      embed = Embed.bandcamp_embed_from_html(@bandcamp_album_page)

      refute Map.has_key?(embed, "html")

      assert embed == %{
               "provider_name" => "BandCamp",
               "item_type" => "album",
               "item_id" => 2_981_052_713
             }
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

  # The markup Reddit stored was usually wrapped in an embedly iframe
  @spotify_markup %{
    "provider_name" => "Spotify",
    "html" =>
      ~s|<iframe class="embedly-embed" src="https://cdn.embedly.com/widgets/media.html?src=https%3A%2F%2Fopen.spotify.com%2Fembed%2Falbum%2F25vAyjfccw1CQoiNAPJWuy%3Futm_source%3Doembed&display_name=Spotify" width="456" height="352"></iframe>|
  }

  @bandcamp_markup %{
    "provider_name" => "BandCamp",
    "html" =>
      ~s|<iframe class="embedly-embed" src="https://cdn.embedly.com/widgets/media.html?src=https%3A%2F%2Fbandcamp.com%2FEmbeddedPlayer%2Fv%3D2%2Falbum%3D1099299603%2Fsize%3Dlarge%2Flinkcol%3D0084B4%2Fnotracklist%3Dtrue%2Ftwittercard%3Dtrue%2F&display_name=BandCamp" width="400" height="472"></iframe>|
  }

  @youtube_markup %{
    "provider_name" => "YouTube",
    "html" =>
      ~s|<iframe width="267" height="200" src="https://www.youtube.com/embed/sLdlh1OVnfM?feature=oembed"></iframe>|
  }

  describe "embed_from_markup/1" do
    test "converts the embedly wrapped spotify markup reddit stored" do
      assert Embed.embed_from_markup(@spotify_markup) == %{
               "provider_name" => "Spotify",
               "item_type" => "album",
               "item_id" => "25vAyjfccw1CQoiNAPJWuy"
             }
    end

    test "converts the embedly wrapped bandcamp markup reddit stored" do
      assert Embed.embed_from_markup(@bandcamp_markup) == %{
               "provider_name" => "BandCamp",
               "item_type" => "album",
               "item_id" => 1_099_299_603
             }
    end

    test "converts a direct player url" do
      assert %{"item_type" => "track", "item_id" => "3KlXQiQMbAnGz3cXADWMed"} =
               Embed.embed_from_markup(%{
                 "html" =>
                   ~s|<iframe src="https://open.spotify.com/embed/track/3KlXQiQMbAnGz3cXADWMed"></iframe>|
               })
    end

    test "leaves markup for providers we don't play ourselves" do
      assert Embed.embed_from_markup(@youtube_markup) == nil
    end

    test "returns nil when there is no markup or it can't be parsed" do
      assert Embed.embed_from_markup(nil) == nil
      assert Embed.embed_from_markup(%{"html" => nil}) == nil
      assert Embed.embed_from_markup(%{"html" => "<div>nothing</div>"}) == nil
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
          %{"provider_name" => "Fake", "item_type" => "album", "item_id" => url}
        end
      end

      %{resolver: resolver}
    end

    test "adds an embed to releases that don't have one", %{resolver: resolver} do
      releases = [%{reddit_id: "a", url: "https://open.spotify.com/album/abc", embed: nil}]

      assert [
               %{
                 embed: %{
                   "provider_name" => "Fake",
                   "item_type" => "album",
                   "item_id" => "https://open.spotify.com/album/abc"
                 }
               }
             ] = Embed.attach_embeds(releases, resolver)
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

    test "leaves releases with resolved embed data alone", %{resolver: resolver} do
      embed = %{"provider_name" => "BandCamp", "item_type" => "album", "item_id" => 12_345}
      releases = [%{reddit_id: "a", url: "https://x.bandcamp.com/album/y", embed: embed}]

      assert [%{embed: ^embed}] = Embed.attach_embeds(releases, resolver)
      refute_received {:resolved, _}
    end

    test "leaves releases with oEmbed markup from reddit alone", %{resolver: resolver} do
      embed = %{"provider_name" => "Spotify", "html" => "<iframe>existing</iframe>"}
      releases = [%{reddit_id: "a", url: "https://open.spotify.com/album/abc", embed: embed}]

      assert [%{embed: ^embed}] = Embed.attach_embeds(releases, resolver)
      refute_received {:resolved, _}
    end

    test "fills in an embed that can't be played", %{resolver: resolver} do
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
