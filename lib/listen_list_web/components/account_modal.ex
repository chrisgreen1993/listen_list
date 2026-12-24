defmodule ListenListWeb.Components.AccountModal do
  @moduledoc """
  Single email-only sign-in / signup modal used by all account entry points.
  New listeners are asked about the weekly email after clicking their magic link.
  """
  use Phoenix.Component
  use ListenListWeb, :verified_routes

  alias Phoenix.LiveView.JS
  import ListenListWeb.CoreComponents

  attr :on_cancel, :string, required: true
  attr :current_scope, :any, default: nil
  attr :release_id, :integer, default: nil
  attr :pending_release, :map, default: nil

  def account_modal(assigns) do
    current_user =
      case assigns.current_scope do
        %{user: %{} = user} -> user
        _ -> nil
      end

    assigns = assign(assigns, :email_value, (current_user && current_user.email) || "")

    ~H"""
    <.modal id="account-modal" show on_cancel={JS.push(@on_cancel)}>
      <h2
        id="account-modal-title"
        class="mb-2 mt-0 pr-12 font-display text-[clamp(28px,4vw,40px)] font-normal uppercase leading-none tracking-[0.015em]"
      >
        Sign in or sign up
      </h2>
      <p id="account-modal-description" class="mb-6 mt-0 font-body text-[15px] text-muted">
        Enter your email and we'll send you a link to sign up or sign in
      </p>

      <div
        :if={@pending_release}
        id="account-modal-pending-release"
        class="mb-5 border-2 border-ink bg-sun p-3 font-mono text-xs"
      >
        Sign in to save <strong>{@pending_release.album}</strong> by {@pending_release.artist}.
        We'll save it automatically after you confirm your email.
      </div>

      <.form for={%{}} id="account_modal_form" action={~p"/users/log-in"} method="post">
        <input :if={@release_id} type="hidden" name="release_id" value={@release_id} />
        <div class="mt-2 flex flex-col gap-5">
          <.input
            name="user[email]"
            id="account_modal_email"
            type="email"
            label="Email"
            value={@email_value}
            placeholder="Email"
            autocomplete="username"
            spellcheck="false"
            required
          />
          <div class="mt-1">
            <.button type="submit">Email me a sign-in link</.button>
          </div>
        </div>
      </.form>
    </.modal>
    """
  end
end
