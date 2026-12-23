defmodule ListenListWeb.Components.SubscribeModal do
  use Phoenix.Component

  alias Phoenix.LiveView.JS
  import ListenListWeb.CoreComponents

  attr :form, :any, required: true
  attr :on_cancel, :string
  attr :on_submit, :string

  def subscribe_modal(assigns) do
    ~H"""
    <.modal id="subscribe-modal" show on_cancel={JS.push(@on_cancel)}>
      <h2
        id="subscribe-modal-title"
        class="mb-2 mt-0 pr-12 font-display text-[clamp(28px,4vw,40px)] font-normal uppercase leading-none tracking-[0.015em]"
      >
        Sign up for our weekly email
      </h2>
      <p id="subscribe-modal-description" class="mb-1 text-[15px] text-muted">
        Enter your details and we'll send you a weekly email with the best new music
      </p>
      <.simple_form for={@form} phx-submit={JS.push(@on_submit)} class="max-w-sm">
        <.input field={@form[:name]} label="Name" placeholder="Name" required />
        <.input field={@form[:email]} type="email" label="Email" placeholder="Email" required />
        <:actions>
          <.button>
            Sign me up!
          </.button>
        </:actions>
      </.simple_form>
    </.modal>
    """
  end
end
