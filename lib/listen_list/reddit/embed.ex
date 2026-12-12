defmodule ListenList.Reddit.Embed do
  @moduledoc """
  Resolves where a release can be played from.

  Reddit used to include oEmbed markup for link posts in `secure_media`, and that markup was
  stored on the release. Reddit stopped providing it for Spotify and Bandcamp links in June 2025,
  so the provider is now resolved from the release URL instead.

  Only the provider and the provider's id for the release are stored, e.g.
  `%{"provider_name" => "BandCamp", "item_type" => "album", "item_id" => 3039092472}`.
  The markup is built by `ListenListWeb.Components.ReleaseEmbed` so that styling can change
  without rewriting stored data. Releases imported before the cutoff still have the oEmbed markup
  Reddit provided.
  """

  alias HTTPoison
  alias HtmlEntities
  require Logger

  @providers [spotify: "Spotify", bandcamp: "BandCamp"]

  @user_agent "listenlist-reddit"
  @http_timeout 10_000
  @http_options [timeout: @http_timeout, recv_timeout: @http_timeout, follow_redirect: true]

  @spotify_url_regex ~r{^https?://open\.spotify\.com/(?:intl-[a-zA-Z-]+/)?(album|track|artist|playlist|show|episode)/([A-Za-z0-9]+)}

  # The album/track data is embedded in the page as a JSON blob in an HTML attribute
  @bandcamp_tralbum_regex ~r/data-tralbum="([^"]+)"/
  @bandcamp_item_types ["album", "track"]

  # Responses that mean the provider wants us to back off rather than retry
  @throttle_statuses [403, 429]

  # Reddit's oEmbed markup points at the player either directly or through embedly, e.g.
  # https://cdn.embedly.com/widgets/media.html?src=https%3A%2F%2Fopen.spotify.com%2Fembed%2Falbum%2F...
  @spotify_markup_regex ~r{open\.spotify\.com/embed/(album|track|artist|playlist|show|episode)/([A-Za-z0-9]+)}
  @bandcamp_markup_regex ~r{bandcamp\.com/EmbeddedPlayer/(?:v=\d+/)?(album|track)=(\d+)}

  def supported_provider?(%{"provider_name" => provider_name}) do
    Enum.member?(Keyword.values(@providers), provider_name)
  end

  def supported_provider?(_), do: false

  # Only used for posts that come with Reddit's oEmbed data, which is everything imported before
  # June 2025 and anything imported from a dump file. New API imports have no oEmbed data, so their
  # artist and album come from the post title instead.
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
  Resolves the provider and the provider's id for a release URL.

  Returns `nil` if the URL isn't supported or the release couldn't be resolved. Never raises.
  """
  def build_embed(url) when is_binary(url) do
    case resolve_embed(url) do
      {:ok, embed} -> embed
      _ -> nil
    end
  end

  def build_embed(_), do: nil

  @doc """
  Resolves a release URL, reporting when a provider asked us to back off.

  Returns `{:ok, embed}`, `:unresolved` when there is nothing to resolve or the release couldn't
  be resolved, or `{:throttled, status_code}` when the provider rate limited us. Long running
  callers use the throttle result to stop instead of retrying every release.
  """
  def resolve_embed(url, fetcher \\ &http_get/1)

  def resolve_embed(url, fetcher) when is_binary(url) do
    case provider_for_url(url) do
      :spotify -> {:ok, spotify_embed(url)}
      :bandcamp -> bandcamp_embed_result(url, fetcher)
      nil -> :unresolved
    end
  end

  def resolve_embed(_, _), do: :unresolved

  @doc """
  Adds embed data to each release that doesn't have any yet.

  Only supports URLs we can resolve, fetches each unique URL once and never raises. Releases are
  returned unchanged when nothing could be resolved.
  """
  def attach_embeds(releases, resolver \\ &build_embed/1)

  def attach_embeds(releases, resolver) when is_list(releases) do
    pending_urls =
      releases
      |> Enum.reject(&has_embed?(Map.get(&1, :embed)))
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
      if is_map(embed) and not has_embed?(Map.get(release, :embed)) do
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

  # Releases imported before Reddit stopped providing oEmbed markup have that markup stored, and
  # releases resolved since have a provider, an item type and an id.
  @doc "Whether stored embed data can be rendered."
  def has_embed?(%{"html" => html}) when is_binary(html), do: html != ""

  def has_embed?(%{"provider_name" => provider, "item_type" => type, "item_id" => id})
      when provider in ["Spotify", "BandCamp"] and is_binary(type) and not is_nil(id),
      do: true

  def has_embed?(_), do: false

  @doc "Converts supported legacy markup and treats empty embeds as missing."
  def normalize_embed(%{"html" => html} = embed) when is_binary(html) and html != "",
    do: embed_from_markup(embed) || embed

  def normalize_embed(embed), do: if(has_embed?(embed), do: embed, else: nil)

  @doc "Whether the URL needs a Bandcamp page fetch."
  def bandcamp_url?(url), do: provider_for_url(url) == :bandcamp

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
  Resolves a Spotify embed from the release URL, without any network requests.
  """
  def spotify_embed(url) when is_binary(url) do
    case Regex.run(@spotify_url_regex, url) do
      [_, item_type, item_id] ->
        %{
          "provider_name" => @providers[:spotify],
          "item_type" => item_type,
          "item_id" => item_id
        }

      _ ->
        nil
    end
  end

  def spotify_embed(_), do: nil

  ## Bandcamp

  @doc """
  Resolves a Bandcamp embed from the HTML of an album or track page.

  Bandcamp has no oEmbed endpoint, but the numeric album/track id needed to play the release is
  available in the `data-tralbum` JSON blob on the page.
  """
  def bandcamp_embed_from_html(html, _url \\ nil)

  def bandcamp_embed_from_html(html, _url) when is_binary(html) do
    with [_, encoded_tralbum] <- Regex.run(@bandcamp_tralbum_regex, html),
         {:ok, tralbum} when is_map(tralbum) <-
           encoded_tralbum |> HtmlEntities.decode() |> Jason.decode(),
         item_type when item_type in @bandcamp_item_types <- tralbum["item_type"],
         item_id when is_integer(item_id) <- tralbum["id"] do
      %{
        "provider_name" => @providers[:bandcamp],
        "item_type" => item_type,
        "item_id" => item_id
      }
    else
      _ -> nil
    end
  end

  def bandcamp_embed_from_html(_, _), do: nil

  @doc """
  Extracts the provider and id from oEmbed markup Reddit stored on a release.

  Returns `nil` for releases we can't play ourselves (YouTube, Apple, ...), whose markup is
  rendered as-is instead.
  """
  def embed_from_markup(%{"html" => html}) when is_binary(html) do
    # The markup usually wraps the player url in an embedly iframe, so decode before matching
    decoded = URI.decode_www_form(html)

    with nil <- spotify_markup_embed(decoded) do
      bandcamp_markup_embed(decoded)
    end
  end

  def embed_from_markup(_), do: nil

  defp spotify_markup_embed(html) do
    case Regex.run(@spotify_markup_regex, html) do
      [_, item_type, item_id] ->
        %{
          "provider_name" => @providers[:spotify],
          "item_type" => item_type,
          "item_id" => item_id
        }

      _ ->
        nil
    end
  end

  defp bandcamp_markup_embed(html) do
    case Regex.run(@bandcamp_markup_regex, html) do
      [_, item_type, item_id] ->
        %{
          "provider_name" => @providers[:bandcamp],
          "item_type" => item_type,
          "item_id" => String.to_integer(item_id)
        }

      _ ->
        nil
    end
  end

  defp bandcamp_embed_result(url, fetcher) do
    case fetcher.(url) do
      {:ok, body} ->
        case bandcamp_embed_from_html(body, url) do
          %{} = embed -> {:ok, embed}
          nil -> :unresolved
        end

      {:error, {:status, status}} when status in @throttle_statuses ->
        Logger.warning("Fetching the embed for #{url} was throttled with status #{status}")
        {:throttled, status}

      _ ->
        :unresolved
    end
  rescue
    error ->
      Logger.debug("Resolving the embed for #{url} raised #{inspect(error)}")
      :unresolved
  end

  defp http_get(url) do
    case HTTPoison.get(url, [{"User-Agent", @user_agent}], @http_options) do
      {:ok, %{status_code: 200, body: body}} ->
        {:ok, body}

      {:ok, %{status_code: status_code}} ->
        Logger.debug("Fetching the embed for #{url} failed with status code #{status_code}")
        {:error, {:status, status_code}}

      {:error, reason} ->
        Logger.debug("Fetching the embed for #{url} failed with reason #{inspect(reason)}")
        {:error, reason}
    end
  rescue
    error ->
      Logger.debug("Fetching the embed for #{url} raised #{inspect(error)}")
      {:error, error}
  end
end
