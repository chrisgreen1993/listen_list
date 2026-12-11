defmodule ListenListWeb.Components.ReleaseModal do
  use Phoenix.Component

  alias Phoenix.LiveView.JS
  alias ListenListWeb.Components.ReleaseEmbed
  import ListenListWeb.Components.ReleaseEmbed, only: [release_embed: 1]
  import ListenListWeb.CoreComponents

  attr :release, :map
  attr :on_cancel, :string

  def release_modal(assigns) do
    assigns = assign(assigns, :embed?, ReleaseEmbed.embed?(assigns.release))

    ~H"""
    <.modal id="release-modal" show on_cancel={JS.push(@on_cancel)}>
      <h2 class="font-bold text-xl mb-2">{@release.album}</h2>
      <p class="text-gray-700 text-base">{@release.artist}</p>
      <!-- Keep the Bandcamp player at its playable width, but allow scrolling on narrow screens. -->
      <div :if={@embed?} class="mt-4 overflow-x-auto">
        <div class="flex justify-start sm:justify-center">
          <.release_embed release={@release} />
        </div>
      </div>
      <img
        :if={!@embed? && @release.thumbnail_url}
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
end
