defmodule ListenList.Reddit.API do
  @moduledoc """
  Module for fetching new release posts from Reddit.

  Each configured subreddit is searched for posts in the `[FRESH ALBUM]`
  format. Most subreddits put the tag in the post title, while some (such as
  /r/popheads) use it as the post flair.
  """

  alias HTTPoison
  alias ListenList.Reddit.Post
  require Logger

  @user_agent "listenlist-reddit"

  @access_token_endpoint "https://www.reddit.com/api/v1/access_token"

  @subreddits [
    %{name: "indieheads", match: :title},
    %{name: "hiphopheads", match: :title},
    %{name: "popheads", match: :flair}
  ]

  @default_api_options [
    restrict_sr: "on",
    sort: "new",
    limit: 100,
    t: "all"
  ]

  @info_endpoint "https://oauth.reddit.com/api/info"
  @info_batch_size 100

  def subreddits, do: @subreddits

  def subreddit_names, do: Enum.map(@subreddits, & &1.name)

  # Fetch the access token for redit oauth, using the client credentials flow
  def fetch_access_token() do
    [client_id: client_id, client_secret: client_secret] =
      Application.get_env(:listen_list, :reddit_oauth)

    headers = [
      {"User-Agent", @user_agent},
      {"Authorization", "Basic #{Base.encode64(client_id <> ":" <> client_secret)}"}
    ]

    form_body = [
      {"grant_type", "client_credentials"},
      {"duration", "permanent"}
    ]

    case HTTPoison.post(@access_token_endpoint, {:form, form_body}, headers) do
      {:ok, %{status_code: 200, body: body}} ->
        {:ok, %{"access_token" => access_token}} = Jason.decode(body)
        access_token

      {:ok, %{status_code: status_code}} ->
        Logger.error("HTTP request failed with status code #{status_code}")

      {:error, reason} ->
        Logger.error("HTTP request failed with reason #{inspect(reason)}")
    end
  end

  # fetch new releases using the Reddit search API for every configured subreddit
  # This will keep paging through the search results using the after param
  # but Reddit will only ever return ~250 search results
  def fetch_new_releases(access_token, opts \\ []) do
    getter = Keyword.get(opts, :getter, &HTTPoison.get/2)
    subreddits = Keyword.get(opts, :subreddits, @subreddits)

    Enum.flat_map(subreddits, &fetch_subreddit_releases(access_token, &1, getter))
  end

  defp fetch_subreddit_releases(access_token, subreddit, getter, api_options \\ [], acc \\ []) do
    query_params =
      @default_api_options
      |> Keyword.merge(api_options)
      |> Keyword.put(:q, search_query(subreddit))

    search_url =
      "https://oauth.reddit.com/r/#{subreddit.name}/search?" <> URI.encode_query(query_params)

    headers = [
      {"User-Agent", @user_agent},
      {"Authorization", "Bearer #{access_token}"}
    ]

    case get_with_retry(getter, search_url, headers) do
      {:ok, %{status_code: 200, body: body}} ->
        case decode_search_page(body) do
          {:ok, posts, next_after} ->
            posts =
              posts
              |> Enum.filter(&valid_search_child?(&1, subreddit.match))
              |> attach_missing_thumbnails(access_token, getter)

            releases = Enum.map(posts, &Post.build_release(&1["data"], :api))

            acc = acc ++ releases

            if next_after do
              # add the after param so we can fetch the next page of results
              fetch_subreddit_releases(
                access_token,
                subreddit,
                getter,
                Keyword.put(api_options, :after, next_after),
                acc
              )
            else
              acc
            end

          :error ->
            Logger.error(
              "HTTP request for r/#{subreddit.name} search returned an invalid response"
            )

            acc
        end

      {:ok, %{status_code: status_code}} ->
        Logger.error(
          "HTTP request failed for r/#{subreddit.name} with status code #{status_code}"
        )

        acc

      {:error, reason} ->
        Logger.error("HTTP request failed for r/#{subreddit.name} with reason #{inspect(reason)}")

        acc
    end
  end

  defp search_query(%{match: :title}), do: "self:no " <> Post.new_release_identifier()

  defp search_query(%{match: :flair}) do
    ~s(self:no flair:"#{Post.new_release_identifier()}")
  end

  defp decode_search_page(body) do
    case Jason.decode(body) do
      {:ok, %{"data" => %{"children" => posts, "after" => next_after}}}
      when is_list(posts) and (is_binary(next_after) or is_nil(next_after)) ->
        {:ok, posts, next_after}

      _ ->
        :error
    end
  end

  defp valid_search_child?(%{"data" => data}, match) when is_map(data) do
    is_binary(data["id"]) and Post.valid?(data, match)
  end

  defp valid_search_child?(_, _), do: false

  # Search results for some subreddits don't include thumbnails or previews, so
  # fetch the post details in batches for the posts that are missing artwork.
  defp attach_missing_thumbnails(posts, access_token, getter) do
    ids =
      posts
      |> Enum.map(& &1["data"])
      |> Enum.reject(&Post.has_thumbnail?/1)
      |> Enum.map(& &1["id"])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    if ids == [] do
      posts
    else
      details = fetch_post_details(access_token, ids, getter: getter)

      Enum.map(posts, fn %{"data" => data} = child ->
        case Map.get(details, data["id"]) do
          nil -> child
          details -> %{child | "data" => merge_thumbnail_data(data, details)}
        end
      end)
    end
  end

  @doc """
  Fetches Reddit post details by id, returning a map of post id to post data.
  Failed requests log an error and return an empty map.
  """
  def fetch_post_details(access_token, ids, opts \\ []) do
    getter = Keyword.get(opts, :getter, &HTTPoison.get/2)

    ids
    |> Enum.chunk_every(@info_batch_size)
    |> Enum.reduce(%{}, fn chunk, acc ->
      Map.merge(acc, fetch_post_details_batch(access_token, chunk, getter))
    end)
  end

  defp fetch_post_details_batch(access_token, ids, getter) do
    query = URI.encode_query(id: Enum.map_join(ids, ",", &"t3_#{&1}"), raw_json: 1)
    url = @info_endpoint <> "?" <> query

    headers = [
      {"User-Agent", @user_agent},
      {"Authorization", "Bearer #{access_token}"}
    ]

    case get_with_retry(getter, url, headers) do
      {:ok, %{status_code: 200, body: body}} ->
        case Jason.decode(body) do
          {:ok, %{"data" => %{"children" => children}}} when is_list(children) ->
            Enum.reduce(children, %{}, fn
              %{"data" => %{"id" => id} = data}, acc when is_binary(id) -> Map.put(acc, id, data)
              _, acc -> acc
            end)

          _ ->
            Logger.error("HTTP request for post details returned an invalid response")
            %{}
        end

      {:ok, %{status_code: status_code}} ->
        Logger.error("HTTP request for post details failed with status code #{status_code}")
        %{}

      {:error, reason} ->
        Logger.error("HTTP request for post details failed with reason #{inspect(reason)}")
        %{}
    end
  end

  defp merge_thumbnail_data(data, details) do
    data
    |> maybe_put("thumbnail", details["thumbnail"])
    |> maybe_put("preview", details["preview"])
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp get_with_retry(getter, url, headers, attempts \\ 2) do
    case getter.(url, headers) do
      {:error, reason} when attempts > 0 ->
        Logger.warning("HTTP request failed with reason #{inspect(reason)}; retrying")
        Process.sleep(100)
        get_with_retry(getter, url, headers, attempts - 1)

      result ->
        result
    end
  end
end
