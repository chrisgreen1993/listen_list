defmodule ListenListWeb.UserLive.Account do
  use ListenListWeb, :live_view

  alias ListenList.Accounts
  alias ListenList.Accounts.Scope

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    changeset = Accounts.change_user_profile(user)

    {:ok,
     assign(socket,
       profile_form: to_form(changeset, as: :account),
       delete_modal?: false,
       account_modal: nil
     )}
  end

  @impl true
  def handle_event("validate_profile", %{"account" => attrs}, socket) do
    user = socket.assigns.current_scope.user

    changeset =
      user
      |> Accounts.change_user_profile(attrs)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, profile_form: to_form(changeset, as: :account))}
  end

  def handle_event("update_profile", %{"account" => attrs}, socket) do
    user = socket.assigns.current_scope.user

    case Accounts.update_user_profile(user, attrs) do
      {:ok, updated_user} ->
        {:noreply,
         socket
         |> assign(
           current_scope: Scope.for_user(updated_user),
           profile_form: to_form(Accounts.change_user_profile(updated_user), as: :account)
         )
         |> put_flash(:info, "Account updated.")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(profile_form: to_form(changeset, as: :account))
         |> put_flash(:error, "Please check the highlighted fields and try again.")}
    end
  end

  def handle_event("show_delete_modal", _params, socket) do
    {:noreply, assign(socket, :delete_modal?, true)}
  end

  def handle_event("hide_delete_modal", _params, socket) do
    {:noreply, assign(socket, :delete_modal?, false)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.site_nav period={nil} current_scope={@current_scope} account_modal={@account_modal} />

    <div class="mb-[26px] mt-12 flex items-center justify-between gap-[18px] border-b-[3px] border-ink pb-3">
      <h2
        id="account-heading"
        class="m-0 font-display text-[clamp(24px,3.4vw,38px)] font-normal uppercase leading-none tracking-[0.02em]"
      >
        Account
      </h2>
    </div>

    <section class="mb-8 max-w-2xl border-2 border-ink bg-paper p-5 shadow-sticker-lg sm:p-7">
      <h3 class="mb-2 mt-0 font-display text-[clamp(24px,3vw,32px)] font-normal uppercase leading-none">
        Profile &amp; email
      </h3>
      <p class="mb-6 mt-0 font-body text-sm text-muted">
        Update the name shown in your weekly email and choose whether to receive it.
      </p>

      <.form
        for={@profile_form}
        id="account_profile_form"
        phx-change="validate_profile"
        phx-submit="update_profile"
      >
        <div class="flex flex-col gap-5">
          <.input
            field={@profile_form[:name]}
            type="text"
            label="Name (optional)"
            placeholder="Name"
            autocomplete="name"
          />

          <div>
            <.input
              field={@profile_form[:weekly_email_opt_in]}
              type="checkbox"
              label="Send me the weekly new music email"
            />
            <p class="mb-0 mt-1 font-body text-sm text-muted">
              One email a week with the best new releases. You can unsubscribe anytime.
            </p>
          </div>

          <div>
            <.button type="submit">Save changes</.button>
          </div>
        </div>
      </.form>
    </section>

    <section class="max-w-2xl border-2 border-ink bg-cream p-5 shadow-sticker sm:p-7">
      <h3 class="mb-2 mt-0 font-display text-[clamp(24px,3vw,32px)] font-normal uppercase leading-none">
        Delete account
      </h3>
      <p class="mb-5 mt-0 font-body text-sm text-ink">
        Deleting your account removes your saved releases and weekly email preferences. This cannot
        be undone.
      </p>
      <button
        id="show_delete_account"
        type="button"
        phx-click="show_delete_modal"
        class="cursor-pointer rounded-none border-2 border-ink bg-accent px-4 py-2 font-mono text-[11px] font-bold uppercase tracking-[0.06em] text-paper shadow-sticker-sm transition-[transform,box-shadow] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent"
      >
        Delete account
      </button>
    </section>

    <.modal
      :if={@delete_modal?}
      id="delete-account-modal"
      show
      on_cancel={JS.push("hide_delete_modal")}
    >
      <h2
        id="delete-account-title"
        class="mb-3 mt-0 pr-12 font-display text-[clamp(28px,4vw,40px)] font-normal uppercase leading-none tracking-[0.015em]"
      >
        Delete your account?
      </h2>
      <p class="mb-6 mt-0 font-body text-base text-ink">
        This permanently deletes your account, saved releases, and weekly email preferences. This
        cannot be undone.
      </p>

      <div class="flex flex-wrap items-center gap-3">
        <button
          type="button"
          phx-click="hide_delete_modal"
          class="cursor-pointer rounded-none border-2 border-ink bg-paper px-4 py-2 font-mono text-[11px] font-bold uppercase tracking-[0.06em] text-ink shadow-sticker-sm transition-[transform,box-shadow] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent"
        >
          Cancel
        </button>

        <.form for={%{}} id="delete_account_form" action={~p"/users/account"} method="delete">
          <button
            type="submit"
            class="cursor-pointer rounded-none border-2 border-ink bg-accent px-4 py-2 font-mono text-[11px] font-bold uppercase tracking-[0.06em] text-paper shadow-sticker-sm transition-[transform,box-shadow] duration-150 hover:-translate-x-px hover:-translate-y-px hover:shadow-sticker focus-visible:outline focus-visible:outline-[3px] focus-visible:outline-offset-2 focus-visible:outline-accent"
          >
            Delete account
          </button>
        </.form>
      </div>
    </.modal>
    """
  end
end
