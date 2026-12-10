defmodule ListenList.Reddit.Embed do
  @moduledoc """
  Builds embed data for release URLs.

  Reddit used to include oEmbed data for link posts in `secure_media`, and that data was stored
  as-is on the release. Reddit stopped providing it for Spotify and Bandcamp links in June 2025,
  so embeds are now resolved from the release URL instead.

  Embeds are stored as maps in the same shape Reddit used to provide, e.g.
  `%{"provider_name" => "Spotify", "html" => "<iframe ...></iframe>"}`.
  """

  alias HTTPoison
  alias HtmlEntities
  require Logger

  @providers [spotify: "Spotify", bandcamp: "BandCamp"]

  @user_agent "listenlist-reddit"
  @http_timeout 10_000
  @http_options [timeout: @http_timeout, recv_timeout: @http_timeout, follow_redirect: true]

  @spotify_url_regex ~r{^https?://open\.spotify\.com/(?:intl-[a-zA-Z-]+/)?(album|track|artist|playlist|show|episode)/([A-Za-z0-9]+)}
  @spotify_oembed_endpoint "https://open.spotify.com/oembed"

  # The album/track data is embedded in the page as a JSON blob in an HTML attribute
  @bandcamp_tralbum_regex ~r/data-tralbum="([^"]+)"/
  @bandcamp_item_types ["album", "track"]

  def supported_provider?(%{"provider_name" => provider_name}) do
    Enum.member?(Keyword.values(@providers), provider_name)
  end

  def supported_provider?(_), do: false

  def extract_album_details(%{
        "provider_name" => unquote(@providers[:spotify]),
        "description" => description
      }) do
    # Spotify can have two different formats for the description
    # The newer format: "Listen to Album on Spotify. Artist · Album · 2024 · 11 songs."
    # The older format: "Album, an album by Artist on Spotify"
    # We try to match both formats
    regexes = [
      ~r/Listen to (?<album>.+) on Spotify\. (?<artist>.+?) · /,
      ~r/(?<album>.+), an? .+? by (?<artist>.+?) on Spotify/
    ]

    decoded_description = HtmlEntities.decode(description)

    Enum.reduce_while(regexes, nil, fn regex, _ ->
      case Regex.named_captures(regex, decoded_description) do
        %{"album" => album, "artist" => artist} ->
          {:halt, %{album: album, artist: artist}}

        _ ->
          {:cont, nil}
      end
    end)
  end

  def extract_album_details(%{
        "provider_name" => unquote(@providers[:bandcamp]),
        "title" => title
      }) do
    regex = ~r/(?<album>.+), by (?<artist>.+)/
    decoded_title = HtmlEntities.decode(title)

    case Regex.named_captures(regex, decoded_title) do
      %{"album" => album, "artist" => artist} ->
        %{album: album, artist: artist}

      _ ->
        nil
    end
  end

  def extract_album_details(_),
    do: nil

  @doc """
  Resolves the embed for a release URL.

  Returns a map in the same shape Reddit used to provide, or `nil` if the URL isn't supported or
  the embed can't be resolved. Never raises.
  """
  def build_embed(url) when is_binary(url) do
    case provider_for_url(url) do
      :spotify -> spotify_embed(url)
      :bandcamp -> bandcamp_embed(url)
      nil -> nil
    end
  end

  def build_embed(_), do: nil

  @doc """
  Adds an embed to each release that doesn't have one yet.

  Only supports URLs we can build an embed for, fetches each unique URL once and never raises.
  Releases are returned unchanged when no embed could be resolved.
  """
  def attach_embeds(releases, resolver \\ &build_embed/1)

  def attach_embeds(releases, resolver) when is_list(releases) do
    pending_urls =
      releases
      |> Enum.reject(&has_embed?/1)
      |> Enum.map(&Map.get(&1, :url))
      |> Enum.filter(&supported_url?/1)
      |> Enum.uniq()

    embeds_by_url =
      pending_urls
      |> Task.async_stream(fn url -> {url, resolve(url, resolver)} end,
        max_concurrency: 4,
        timeout: @http_timeout + 5_000,
        on_timeout: :kill_task,
        ordered: true
      )
      |> Enum.reduce(%{}, fn
        {:ok, {url, %{} = embed}}, acc -> Map.put(acc, url, embed)
        _failed_or_timed_out, acc -> acc
      end)

    Enum.map(releases, fn release ->
      embed = Map.get(embeds_by_url, Map.get(release, :url))

      # Don't replace an embed we already have, but do fill in a missing one
      if is_map(embed) and not has_embed?(release) do
        Map.put(release, :embed, embed)
      else
        release
      end
    end)
  end

  defp resolve(url, resolver) do
    resolver.(url)
  rescue
    error ->
      Logger.debug("Resolving the embed for #{url} raised #{inspect(error)}")
      nil
  end

  defp has_embed?(release) do
    embed = Map.get(release, :embed)
    is_map(embed) and is_binary(embed["html"])
  end

  defp supported_url?(url), do: provider_for_url(url) != nil

  defp provider_for_url(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) ->
        cond do
          host == "open.spotify.com" -> :spotify
          host == "bandcamp.com" -> :bandcamp
          String.ends_with?(host, ".bandcamp.com") -> :bandcamp
          true -> nil
        end

      _ ->
        nil
    end
  end

  defp provider_for_url(_), do: nil

  ## Spotify

  @doc """
  Builds a Spotify embed from the release URL alone, without any network requests.

  Used as a fallback when Spotify's oEmbed endpoint is unavailable.
  """
  def spotify_embed_from_url(url) when is_binary(url) do
    case Regex.run(@spotify_url_regex, url) do
      [_, type, id] ->
        %{"provider_name" => @providers[:spotify], "html" => spotify_iframe(type, id)}

      _ ->
        nil
    end
  end

  def spotify_embed_from_url(_), do: nil

  # Prefer the markup from Spotify's oEmbed endpoint, it's the source of truth, and fall back to
  # building the iframe ourselves from the URL.
  defp spotify_embed(url) do
    endpoint = @spotify_oembed_endpoint <> "?" <> URI.encode_query(%{"url" => url})

    with {:ok, body} <- http_get(endpoint),
         {:ok, %{"html" => html}} when is_binary(html) <- Jason.decode(body) do
      %{"provider_name" => @providers[:spotify], "html" => html}
    else
      _ -> spotify_embed_from_url(url)
    end
  end

  defp spotify_iframe(type, id) do
    height = if type == "track", do: 152, else: 352

    ~s|<iframe style="border-radius: 12px" width="100%" height="#{height}" frameborder="0" | <>
      ~s|allowfullscreen allow="autoplay; clipboard-write; encrypted-media; fullscreen; | <>
      ~s|picture-in-picture" loading="lazy" | <>
      ~s|src="https://open.spotify.com/embed/#{type}/#{id}"></iframe>|
  end

  ## Bandcamp

  @doc """
  Builds a Bandcamp embed from the HTML of an album or track page.

  Bandcamp has no oEmbed endpoint, but the numeric album/track id needed to build an embed is
  available in the `data-tralbum` JSON blob on the page.

  The markup matches the "large" player Bandcamp generates when you share an album or track: the
  full artwork with the player controls underneath.
  """
  def bandcamp_embed_from_html(html, _url \\ nil)

  def bandcamp_embed_from_html(html, _url) when is_binary(html) do
    with [_, encoded_tralbum] <- Regex.run(@bandcamp_tralbum_regex, html),
         {:ok, tralbum} when is_map(tralbum) <-
           encoded_tralbum |> HtmlEntities.decode() |> Jason.decode(),
         item_type when item_type in @bandcamp_item_types <- tralbum["item_type"],
         id when is_integer(id) <- tralbum["id"] do
      %{
        "provider_name" => @providers[:bandcamp],
        "html" => bandcamp_iframe(item_type, id, bandcamp_fallback(tralbum))
      }
    else
      _ -> nil
    end
  end

  def bandcamp_embed_from_html(_, _), do: nil

  defp bandcamp_embed(url) do
    case http_get(url) do
      {:ok, body} -> bandcamp_embed_from_html(body, url)
      :error -> nil
    end
  end

  # Bandcamp wraps the player in a link so there is still something to click if iframes don't load
  defp bandcamp_fallback(tralbum) do
    title = get_in(tralbum, ["current", "title"])
    artist = tralbum["artist"]
    url = tralbum["url"]

    case {url, title, artist} do
      {url, title, artist} when is_binary(url) and is_binary(title) and is_binary(artist) ->
        ~s|<a href="#{html_escape(url)}">#{html_escape(title)} by #{html_escape(artist)}</a>|

      _ ->
        ""
    end
  end

  # The large player is designed for a 350px wide frame - stretching it hides the controls, so the
  # width is fixed and the modal centres it instead.
  defp bandcamp_iframe(item_type, id, fallback) do
    height = if item_type == "track", do: 440, else: 470

    ~s|<iframe style="border: 0; width: 350px; height: #{height}px;" seamless | <>
      ~s|src="https://bandcamp.com/EmbeddedPlayer/#{item_type}=#{id}/size=large/bgcol=ffffff/| <>
      ~s|linkcol=0687f5/tracklist=false/transparent=true/">#{fallback}</iframe>|
  end

  defp html_escape(value) do
    value
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end

  defp http_get(url) do
    case HTTPoison.get(url, [{"User-Agent", @user_agent}], @http_options) do
      {:ok, %{status_code: 200, body: body}} ->
        {:ok, body}

      {:ok, %{status_code: status_code}} ->
        Logger.debug("Fetching the embed for #{url} failed with status code #{status_code}")
        :error

      {:error, reason} ->
        Logger.debug("Fetching the embed for #{url} failed with reason #{inspect(reason)}")
        :error
    end
  rescue
    error ->
      Logger.debug("Fetching the embed for #{url} raised #{inspect(error)}")
      :error
  end
end
