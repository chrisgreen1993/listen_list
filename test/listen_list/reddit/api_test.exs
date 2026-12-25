defmodule ListenList.Reddit.APITest do
  use ExUnit.Case, async: true

  alias ListenList.Reddit.API

  defp reddit_post(attrs) do
    Map.merge(
      %{
        "id" => "post-1",
        "title" => "[FRESH ALBUM] Artist - Album",
        "url" => "https://open.spotify.com/album/123",
        "score" => 10,
        "permalink" => "/r/indieheads/post-1",
        "created_utc" => 1_614_556_800,
        "thumbnail" => "https://example.com/thumb.jpg",
        "secure_media" => nil,
        "removed_by_category" => nil
      },
      attrs
    )
  end

  defp response_body(posts, next_after \\ nil) do
    Jason.encode!(%{
      "data" => %{
        "children" => Enum.map(posts, &%{"data" => &1}),
        "after" => next_after
      }
    })
  end

  test "configures the title-tagged and flair-tagged subreddits" do
    assert Enum.map(API.subreddits(), &{&1.name, &1.match}) == [
             {"indieheads", :title},
             {"hiphopheads", :title},
             {"popheads", :flair}
           ]
  end

  test "fetches title-tagged and flair-tagged posts from their subreddits" do
    subreddits = [
      %{name: "hiphopheads", match: :title},
      %{name: "popheads", match: :flair}
    ]

    parent = self()

    getter = fn url, headers ->
      send(parent, {:request, url, headers})

      cond do
        String.contains?(url, "/r/hiphopheads/search") ->
          {:ok,
           %{
             status_code: 200,
             body:
               response_body([
                 reddit_post(%{"id" => "hhh-1", "title" => "[FRESH ALBUM] Rapper - Record"}),
                 reddit_post(%{"id" => "hhh-2", "title" => "[FRESH] Rapper - Single"}),
                 reddit_post(%{
                   "id" => "hhh-3",
                   "title" => "[FRESH ALBUM] Removed - Post",
                   "removed_by_category" => "deleted"
                 })
               ])
           }}

        String.contains?(url, "/r/popheads/search") ->
          {:ok,
           %{
             status_code: 200,
             body:
               response_body([
                 reddit_post(%{
                   "id" => "pop-1",
                   "title" => "Pop Artist - Pop Album",
                   "link_flair_text" => "[FRESH ALBUM]"
                 }),
                 reddit_post(%{
                   "id" => "pop-2",
                   "title" => "Pop Artist - Single",
                   "link_flair_text" => "[FRESH]"
                 }),
                 reddit_post(%{
                   "id" => "pop-3",
                   "title" => "Another Artist - Another Album"
                 })
               ])
           }}
      end
    end

    releases = API.fetch_new_releases("token", getter: getter, subreddits: subreddits)

    assert Enum.map(releases, &{&1.artist, &1.album}) == [
             {"Rapper", "Record"},
             {"Pop Artist", "Pop Album"}
           ]

    assert_received {:request, hiphop_url, hiphop_headers}
    assert hiphop_url =~ "/r/hiphopheads/search"

    assert %{"q" => "self:no [FRESH ALBUM]", "restrict_sr" => "on"} =
             URI.decode_query(URI.parse(hiphop_url).query)

    assert {"Authorization", "Bearer token"} in hiphop_headers

    assert_received {:request, popheads_url, _headers}
    assert popheads_url =~ "/r/popheads/search"

    assert %{"q" => ~s(self:no flair:"[FRESH ALBUM]")} =
             URI.decode_query(URI.parse(popheads_url).query)
  end

  test "pages through search results with the after param" do
    subreddits = [%{name: "hiphopheads", match: :title}]

    getter = fn url, _headers ->
      case URI.decode_query(URI.parse(url).query) do
        %{"after" => "t3_next"} ->
          {:ok, %{status_code: 200, body: response_body([reddit_post(%{"id" => "page-2"})])}}

        _ ->
          {:ok,
           %{
             status_code: 200,
             body: response_body([reddit_post(%{"id" => "page-1"})], "t3_next")
           }}
      end
    end

    releases = API.fetch_new_releases("token", getter: getter, subreddits: subreddits)
    assert length(releases) == 2
  end

  test "keeps other subreddits' releases when one subreddit request fails" do
    subreddits = [
      %{name: "hiphopheads", match: :title},
      %{name: "popheads", match: :flair}
    ]

    getter = fn url, _headers ->
      if String.contains?(url, "/r/hiphopheads/search") do
        {:ok, %{status_code: 500, body: ""}}
      else
        post =
          reddit_post(%{
            "id" => "pop-1",
            "title" => "Pop Artist - Pop Album",
            "link_flair_text" => "[FRESH ALBUM]"
          })

        {:ok, %{status_code: 200, body: response_body([post])}}
      end
    end

    assert [%{artist: "Pop Artist", album: "Pop Album"}] =
             API.fetch_new_releases("token", getter: getter, subreddits: subreddits)
  end

  test "skips a subreddit with an invalid search response and keeps going" do
    subreddits = [
      %{name: "hiphopheads", match: :title},
      %{name: "popheads", match: :flair}
    ]

    getter = fn url, _headers ->
      if String.contains?(url, "/r/hiphopheads/search") do
        {:ok, %{status_code: 200, body: "not json"}}
      else
        post =
          reddit_post(%{
            "id" => "pop-1",
            "title" => "Pop Artist - Pop Album",
            "link_flair_text" => "[FRESH ALBUM]"
          })

        {:ok, %{status_code: 200, body: response_body([post])}}
      end
    end

    assert [%{artist: "Pop Artist", album: "Pop Album"}] =
             API.fetch_new_releases("token", getter: getter, subreddits: subreddits)
  end

  test "ignores malformed children in a search response" do
    subreddits = [%{name: "hiphopheads", match: :title}]

    getter = fn _url, _headers ->
      body =
        Jason.encode!(%{
          "data" => %{
            "children" => [
              %{"data" => reddit_post(%{"id" => "good-1"})},
              %{"data" => "not a map"},
              "not a child",
              %{"data" => %{"id" => 123, "title" => "[FRESH ALBUM] Artist - Album"}},
              %{"data" => %{"id" => "bad-title", "title" => 123}}
            ],
            "after" => nil
          }
        })

      {:ok, %{status_code: 200, body: body}}
    end

    assert [%{artist: "Artist", album: "Album"}] =
             API.fetch_new_releases("token", getter: getter, subreddits: subreddits)
  end

  test "ignores malformed post details and keeps valid artwork" do
    subreddits = [%{name: "popheads", match: :flair}]

    getter = fn url, _headers ->
      cond do
        String.contains?(url, "/r/popheads/search") ->
          post =
            reddit_post(%{
              "id" => "pop-1",
              "title" => "Pop Artist - Pop Album",
              "link_flair_text" => "[FRESH ALBUM]",
              "thumbnail" => "",
              "preview" => nil
            })

          {:ok, %{status_code: 200, body: response_body([post])}}

        String.contains?(url, "/api/info") ->
          body =
            Jason.encode!(%{
              "data" => %{
                "children" => [
                  %{
                    "data" => %{
                      "id" => "pop-1",
                      "thumbnail" => "default",
                      "preview" => %{
                        "images" => [
                          %{"source" => %{"url" => "https://external-preview.redd.it/art.jpg"}}
                        ]
                      }
                    }
                  },
                  %{"data" => "not a map"},
                  "not a child",
                  %{"data" => %{"thumbnail" => "default"}}
                ]
              }
            })

          {:ok, %{status_code: 200, body: body}}
      end
    end

    assert [release] = API.fetch_new_releases("token", getter: getter, subreddits: subreddits)
    assert release.thumbnail_url == "https://external-preview.redd.it/art.jpg"
  end

  test "returns releases without artwork when post details are invalid" do
    subreddits = [%{name: "popheads", match: :flair}]

    getter = fn url, _headers ->
      cond do
        String.contains?(url, "/r/popheads/search") ->
          post =
            reddit_post(%{
              "id" => "pop-1",
              "title" => "Pop Artist - Pop Album",
              "link_flair_text" => "[FRESH ALBUM]",
              "thumbnail" => "",
              "preview" => nil
            })

          {:ok, %{status_code: 200, body: response_body([post])}}

        String.contains?(url, "/api/info") ->
          {:ok, %{status_code: 200, body: "not json"}}
      end
    end

    assert [release] = API.fetch_new_releases("token", getter: getter, subreddits: subreddits)
    assert release.thumbnail_url == nil
  end

  test "fetches post details to fill in missing artwork" do
    subreddits = [%{name: "popheads", match: :flair}]
    parent = self()

    getter = fn url, _headers ->
      cond do
        String.contains?(url, "/r/popheads/search") ->
          post =
            reddit_post(%{
              "id" => "pop-1",
              "title" => "Pop Artist - Pop Album",
              "link_flair_text" => "[FRESH ALBUM]",
              "thumbnail" => "",
              "preview" => nil
            })

          {:ok, %{status_code: 200, body: response_body([post])}}

        String.contains?(url, "/api/info") ->
          send(parent, {:info_request, URI.decode_query(URI.parse(url).query)})

          details = %{
            "id" => "pop-1",
            "thumbnail" => "default",
            "preview" => %{
              "images" => [
                %{
                  "source" => %{
                    "url" => "https://external-preview.redd.it/art.jpg?a=1&amp;b=2"
                  }
                }
              ]
            }
          }

          body = Jason.encode!(%{"data" => %{"children" => [%{"data" => details}]}})
          {:ok, %{status_code: 200, body: body}}
      end
    end

    assert [release] = API.fetch_new_releases("token", getter: getter, subreddits: subreddits)
    assert release.thumbnail_url == "https://external-preview.redd.it/art.jpg?a=1&b=2"
    assert_received {:info_request, %{"id" => "t3_pop-1"}}
  end

  test "retries a transient request error" do
    subreddits = [%{name: "hiphopheads", match: :title}]
    {:ok, counter} = Agent.start_link(fn -> 0 end)

    getter = fn _url, _headers ->
      attempt = Agent.get_and_update(counter, fn count -> {count + 1, count + 1} end)

      if attempt == 1 do
        {:error, :ssl_closed}
      else
        {:ok,
         %{
           status_code: 200,
           body:
             response_body([
               reddit_post(%{"id" => "hhh-1", "title" => "[FRESH ALBUM] Rapper - Record"})
             ])
         }}
      end
    end

    assert [%{artist: "Rapper", album: "Record"}] =
             API.fetch_new_releases("token", getter: getter, subreddits: subreddits)
  end
end
