defmodule ListenListWeb.UserLive.Confirmation do
  use ListenListWeb, :live_view

  alias ListenList.Accounts
  alias ListenList.Releases

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    # Looking up the token only renders this page. The token is verified and
    # consumed by the CSRF-protected POST to /users/log-in/confirm.
    case Accounts.get_magic_link_entry(token) do
      {user, user_token} ->
        pending_release =
          if user_token.pending_release_id do
            Releases.get_public_release(user_token.pending_release_id)
          end

        {:ok,
         assign(socket,
           user: user,
           token: token,
           pending_release_id: user_token.pending_release_id,
           pending_release: pending_release,
           account_modal: nil
         )}

      nil ->
        {:ok,
         socket
         |> assign(:account_modal, nil)
         |> put_flash(:error, "That sign-in link is invalid or has expired.")
         |> push_navigate(to: ~p"/")}
    end
  end

  @impl true
  def handle_event("show_account_modal", _params, socket) do
    {:noreply, assign(socket, :account_modal, %{release_id: nil, pending_release: nil})}
  end

  def handle_event("hide_account_modal", _params, socket) do
    {:noreply, assign(socket, :account_modal, nil)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section class="mx-auto max-w-xl border-2 border-ink bg-paper p-6 shadow-panel sm:p-10">
      <p class="m-0 font-mono text-[11px] font-bold uppercase tracking-[0.08em] text-muted">
        {@user.email}
      </p>
      <h1 class="mb-3 mt-2 font-display text-[clamp(36px,6vw,56px)] font-normal uppercase leading-[0.9] tracking-[0.012em]">
        {if @user.confirmed_at, do: "Sign in", else: "Confirm your email"}
      </h1>
      <p class="mb-6 mt-0 max-w-prose font-body text-base text-ink">
        {if @user.confirmed_at,
          do: "Confirm below to sign in",
          else: "Confirm below to verify your email and create your account"}
      </p>

      <div
        :if={@pending_release}
        id="confirmation-pending-release"
        class="mb-6 border-2 border-ink bg-sun p-3 font-mono text-xs"
      >
        <strong>{@pending_release.album}</strong>
        by {@pending_release.artist} will be added to your saved releases when you confirm.
      </div>

      <div
        :if={@pending_release_id && !@pending_release}
        id="confirmation-unavailable-release"
        class="mb-6 border-2 border-ink bg-[#f7ddd5] p-3 font-mono text-xs"
      >
        The release you selected isn't available to save anymore. You can still confirm and sign in
        to your saved list.
      </div>

      <.form
        for={%{}}
        id="confirmation_form"
        action={~p"/users/log-in/confirm"}
        method="post"
      >
        <input type="hidden" name="user[token]" value={@token} />

        <div :if={!@user.confirmed_at} class="flex flex-col gap-5">
          <.input
            name="user[name]"
            id="confirmation_name"
            type="text"
            label="Name (optional)"
            value=""
            placeholder="Name"
            autocomplete="name"
          />

          <div>
            <input type="hidden" name="user[weekly_email_opt_in]" value="false" />
            <label class="flex items-center gap-3 font-mono text-[11px] font-bold uppercase tracking-[0.06em]">
              <input
                id="confirmation_weekly_email_opt_in"
                type="checkbox"
                name="user[weekly_email_opt_in]"
                value="true"
                class="h-4 w-4"
              /> Send me the weekly new music email
            </label>
            <p class="mb-0 mt-1 font-body text-sm text-muted">
              One email a week with the best new releases. Unsubscribe anytime.
            </p>
          </div>
        </div>

        <div class="mt-6">
          <.button type="submit">Confirm and sign in</.button>
        </div>
      </.form>

      <.account_modal
        :if={@account_modal}
        current_scope={@current_scope}
        release_id={@account_modal.release_id}
        pending_release={@account_modal.pending_release}
        on_cancel="hide_account_modal"
      />
    </section>
    """
  end
end
