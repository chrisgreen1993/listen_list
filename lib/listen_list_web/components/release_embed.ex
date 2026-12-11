defmodule ListenListWeb.Components.ReleaseEmbed do
  @moduledoc """
  Renders the playable embed for a release.

  Releases store the provider and the provider's id for the release, so all of the markup and
  sizing lives here and styling changes don't need a data backfill. Releases imported before
  June 2025 still have the oEmbed markup Reddit provided, which is rendered as-is.
  """
  use Phoenix.Component

  import Phoenix.HTML

  # Spotify players have a fixed height per item type, and fill the width of the modal
  @spotify_heights %{"track" => 152}
  @spotify_default_height 352

  # The large Bandcamp player is designed for a 350px wide frame - stretching it hides the controls
  @bandcamp_width 350
  @bandcamp_heights %{"track" => 440}
  @bandcamp_default_height 470

  attr :release, :map, required: true

  def release_embed(assigns) do
    case embed_data(Map.get(assigns.release, :embed)) do
      {:legacy_oembed, html} ->
        assigns |> assign(:html, html) |> legacy_oembed()

      {:spotify, item_type, item_id} ->
        assigns
        |> assign(item_type: item_type, item_id: item_id)
        |> spotify_embed()

      {:bandcamp, item_type, item_id} ->
        assigns
        |> assign(item_type: item_type, item_id: item_id)
        |> bandcamp_embed()

      :none ->
        ~H""
    end
  end

  @doc """
  Whether there is anything to render for the release.
  """
  def embed?(release), do: embed_data(Map.get(release, :embed)) != :none

  # The oEmbed markup Reddit used to provide, stored on releases imported before June 2025 and on
  # releases from providers we don't resolve ourselves (YouTube, Apple, ...)
  defp embed_data(%{"html" => html}) when is_binary(html), do: {:legacy_oembed, html}

  defp embed_data(%{"provider_name" => "Spotify", "item_type" => item_type, "item_id" => item_id})
       when is_binary(item_type) and not is_nil(item_id),
       do: {:spotify, item_type, item_id}

  defp embed_data(%{
         "provider_name" => "BandCamp",
         "item_type" => item_type,
         "item_id" => item_id
       })
       when item_type in ["album", "track"] and not is_nil(item_id),
       do: {:bandcamp, item_type, item_id}

  defp embed_data(_), do: :none

  defp legacy_oembed(assigns) do
    ~H"""
    {raw(HtmlEntities.decode(@html))}
    """
  end

  defp spotify_embed(assigns) do
    assigns = assign(assigns, :height, spotify_height(assigns.item_type))

    ~H"""
    <iframe
      style="border-radius: 12px"
      width="100%"
      height={@height}
      title="Spotify embed"
      frameborder="0"
      allowfullscreen
      allow="autoplay; clipboard-write; encrypted-media; fullscreen; picture-in-picture"
      loading="lazy"
      src={"https://open.spotify.com/embed/#{@item_type}/#{@item_id}"}
    ></iframe>
    """
  end

  defp bandcamp_embed(assigns) do
    assigns =
      assigns
      |> assign(:style, bandcamp_style(assigns.item_type))
      |> assign(:src, bandcamp_src(assigns.item_type, assigns.item_id))

    ~H"""
    <iframe class="shrink-0" style={@style} seamless src={@src}>
      <a href={@release.url}>{@release.album} by {@release.artist}</a>
    </iframe>
    """
  end

  defp spotify_height(item_type),
    do: Map.get(@spotify_heights, item_type, @spotify_default_height)

  defp bandcamp_style(item_type) do
    height = Map.get(@bandcamp_heights, item_type, @bandcamp_default_height)

    "border: 0; width: #{@bandcamp_width}px; height: #{height}px;"
  end

  defp bandcamp_src(item_type, item_id) do
    "https://bandcamp.com/EmbeddedPlayer/#{item_type}=#{item_id}/size=large/bgcol=ffffff/" <>
      "linkcol=0687f5/tracklist=false/transparent=true/"
  end
end
