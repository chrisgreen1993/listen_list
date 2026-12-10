defmodule ListenListWeb.Components.ReleaseModal do
  use Phoenix.Component

  alias Phoenix.LiveView.JS
  import Phoenix.HTML
  import ListenListWeb.CoreComponents

  attr :release, :map
  attr :on_cancel, :string

  def release_modal(assigns) do
    assigns = assign(assigns, :embed_html, embed_html(assigns.release))

    ~H"""
    <.modal id="release-modal" show on_cancel={JS.push(@on_cancel)}>
      <h2 class="font-bold text-xl mb-2">{@release.album}</h2>
      <p class="text-gray-700 text-base">{@release.artist}</p>
      <!-- Embeds declare their own size: Spotify fills the width, Bandcamp's player has a fixed
      width so it is centred rather than stretched -->
      <div :if={@embed_html} class="mt-4 flex justify-center">
        {raw(HtmlEntities.decode(@embed_html))}
      </div>
      <img
        :if={is_nil(@embed_html) && @release.thumbnail_url}
        class="w-full mt-4"
        src={@release.thumbnail_url}
        alt={@release.album}
      />
      <p class="text-gray-700 mt-4">
        Links: <a href={@release.post_url} target="_blank" class="text-blue-400 underline">Reddit</a>
        |
        <a href={@release.url} target="_blank" class="text-blue-400 underline">
          {URI.parse(@release.url).host}
        </a>
      </p>
    </.modal>
    """
  end

  # The embed is stored as the oEmbed data Reddit used to provide, or as a map we build ourselves
  # from the release url. Only render it when there is actually some html to show.
  defp embed_html(%{embed: %{"html" => html}}) when is_binary(html), do: html
  defp embed_html(_release), do: nil
end
