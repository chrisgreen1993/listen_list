defmodule ListenList.Reddit.Post do
  alias ListenList.Reddit.Embed
  @new_release_identifier "[FRESH ALBUM]"

  def new_release_identifier, do: @new_release_identifier

  defp release_field_mappers do
    %{
      "id" => &%{reddit_id: &1},
      "subreddit" => &%{subreddit: &1},
      "url" => &%{url: remove_invalid_url(&1)},
      "score" => &%{score: &1},
      "permalink" => &%{post_url: "https://reddit.com" <> &1},
      "created_utc" => &created_timestamp_to_post_created_at/1,
      "secure_media" => &%{embed: &1["oembed"]}
    }
  end

  defp remove_invalid_url(url) when is_binary(url) do
    uri = URI.parse(url)

    if uri.scheme != nil and is_binary(uri.host) and uri.host =~ ".", do: url, else: nil
  end

  defp remove_invalid_url(_), do: nil

  @doc """
  Returns the post's artwork URL, falling back to Reddit's preview image when
  the thumbnail is missing. Search results for some subreddits omit the
  thumbnail, while the post details endpoint provides the preview.
  """
  def thumbnail_url(post) when is_map(post) do
    case normalize_thumbnail_url(post["thumbnail"]) do
      nil -> preview_thumbnail_url(post)
      url -> url
    end
  end

  def thumbnail_url(_), do: nil

  def has_thumbnail?(post), do: not is_nil(thumbnail_url(post))

  defp preview_thumbnail_url(%{
         "preview" => %{"images" => [%{"source" => %{"url" => url}} | _]}
       }) do
    normalize_thumbnail_url(url)
  end

  defp preview_thumbnail_url(_), do: nil

  defp normalize_thumbnail_url(url) when is_binary(url) do
    url |> HtmlEntities.decode() |> remove_invalid_url()
  end

  defp normalize_thumbnail_url(_), do: nil

  # Check that the post matches the fresh album format for the subreddit and has not been removed.
  # Most subreddits put the tag in the title, while some use it as the post flair.
  def valid?(post, match \\ :title)

  def valid?(%{"removed_by_category" => removed_by_category} = post, match) do
    matches_identifier?(post, match) && is_nil(removed_by_category)
  end

  def valid?(post, match) when is_map(post), do: matches_identifier?(post, match)

  defp matches_identifier?(%{"title" => title}, :title), do: valid_title?(title)

  defp matches_identifier?(%{"link_flair_text" => flair}, :flair), do: valid_flair?(flair)

  defp matches_identifier?(_, _), do: false

  defp valid_title?(title) when is_binary(title),
    do: String.starts_with?(title, @new_release_identifier)

  defp valid_title?(_), do: false

  defp valid_flair?(flair) when is_binary(flair) do
    flair |> String.trim() |> String.upcase() == String.upcase(@new_release_identifier)
  end

  defp valid_flair?(_), do: false

  # Extract the artist and album from the post title
  # The title should be in the format "[FRESH ALBUM] Artist - Album"
  # where - can be any type of unicode dash
  def title_to_artist_and_album(title) do
    cleaned_title =
      title
      |> String.replace(@new_release_identifier, "")
      |> String.trim()
      |> HtmlEntities.decode()

    # Match the delimeter between artist and album, this can be any type od unicode dash
    # either once or twice, with at least one spaceon each side
    delimiter_regex_string = "\\s+\\p{Pd}{1,2}\\s+"

    # This matches the artist and album, with the artist being non-greedy
    # so that it stops at the first occurence of the delimiter
    # Note that this is not ideal, as an artist name could contain a match for the delimiter,
    # therefore causing us to put artist information in the album field.
    # However, it is more likely that the album name will contain delimeter matches than the artist name.
    regex = ~r/(?<artist>.+?)#{delimiter_regex_string}(?<album>.+)/u

    case Regex.named_captures(regex, cleaned_title) do
      %{"artist" => artist, "album" => album} ->
        %{artist: artist, album: album}

      _ ->
        nil
    end
  end

  defp to_integer(value) when is_binary(value), do: String.to_integer(value)
  defp to_integer(value), do: value

  # Convert reddits unix timestamp to a proper DateTime.
  # Note that sometimes the data we get from the historical reddit dumps
  # can have the timestamp as a string instead of an integer
  defp created_timestamp_to_post_created_at(timestamp) do
    post_created_at =
      timestamp
      |> to_integer()
      |> trunc()
      |> DateTime.from_unix!()

    %{post_created_at: post_created_at}
  end

  # Extract artist and album from the post
  # First, if the post has an embed from a supported provider, extract the album details from the description.
  # If there is no embed, or the provider is not supported, or the embed description cannot be parsed, extract the artist and album from the title.
  defp extract_artist_and_album(post) do
    embed = post["secure_media"]["oembed"]

    maybe_album_details =
      with true <- Embed.supported_provider?(embed),
           %{} = album_details <- Embed.extract_album_details(embed) do
        album_details
      else
        _ ->
          title_to_artist_and_album(post["title"])
      end

    case maybe_album_details do
      nil -> %{artist: nil, album: nil, import_status: :in_review}
      %{artist: artist, album: album} -> %{artist: artist, album: album, import_status: :auto}
    end
  end

  def build_release(post, import_type) do
    Enum.reduce(release_field_mappers(), %{}, fn {k, function}, acc ->
      if value = Map.get(post, k) do
        Map.merge(acc, function.(value))
      else
        acc
      end
    end)
    |> Map.merge(%{thumbnail_url: thumbnail_url(post)})
    |> Map.merge(extract_artist_and_album(post))
    |> Map.merge(%{post_raw: post, import_type: import_type})
  end
end
