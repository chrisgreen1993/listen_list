defmodule ListenListWeb.Components.SaveButton do
  @moduledoc """
  Shared keyboard-accessible save toggle used on release cards and in the
  release details modal. The accessible name stays stable for the release while
  `aria-pressed` communicates saved state.
  """
  use Phoenix.Component

  attr :id, :string, required: true
  attr :release, :map, required: true
  attr :saved?, :boolean, default: false
  attr :on_toggle, :string, required: true

  def save_button(assigns) do
    ~H"""
    <button
      id={@id}
      type="button"
      phx-click={@on_toggle}
      phx-value-id={@release.id}
      aria-pressed={to_string(@saved?)}
      aria-label={"Save #{@release.album} by #{@release.artist}"}
      class={[
        "inline-flex cursor-pointer items-center justify-center border-2 border-ink px-2.5 py-1 font-mono text-[9.5px] font-bold uppercase leading-[1.45] tracking-[0.04em] shadow-sticker-sm transition-[transform,box-shadow,background-color] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent",
        if(@saved?, do: "bg-forest text-cream", else: "bg-paper text-ink hover:bg-sun")
      ]}
    >
      {if @saved?, do: "Saved", else: "Save"}
    </button>
    """
  end
end
