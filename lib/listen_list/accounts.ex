defmodule ListenList.Accounts do
  @moduledoc """
  Passwordless accounts, sign-in tokens, and sessions.
  """

  import Ecto.Query, warn: false
  require Logger
  alias ListenList.Repo

  alias ListenList.Accounts.{User, UserToken, UserNotifier, WeeklyEmailToken}
  alias ListenList.Releases

  # Link requests are limited per email and per IP across all app instances,
  # using login tokens already stored in PostgreSQL as the shared record.
  @login_window_minutes 10
  @email_login_limit 3
  @ip_login_limit 10

  ## Database getters

  def get_user_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: email)
  end

  def get_user!(id), do: Repo.get!(User, id)

  @doc """
  Returns confirmed users who opted in to the weekly new music email.
  """
  def list_confirmed_weekly_email_users do
    Repo.all(
      from user in User,
        where: not is_nil(user.confirmed_at) and user.weekly_email_opt_in == true,
        order_by: [asc: user.id, asc: user.email]
    )
  end

  @doc """
  Returns a changeset for updating the user's display name and weekly email
  preference.
  """
  def change_user_profile(%User{} = user, attrs \\ %{}) do
    User.profile_changeset(user, attrs)
  end

  @doc """
  Updates the user's display name and weekly email preference.
  """
  def update_user_profile(%User{} = user, attrs) do
    user
    |> User.profile_changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a user account. Saved releases and tokens cascade with the account.
  """
  def delete_user_account(%User{} = user), do: Repo.delete(user)

  @doc """
  Turns off weekly emails for the user identified by an email unsubscribe
  token without affecting their account or saved releases.
  """
  def unsubscribe_weekly_email_by_token(token) do
    with {:ok, id} <- WeeklyEmailToken.verify_unsubscribe_token(token),
         %User{} = user <- Repo.get(User, id) do
      user
      |> Ecto.Changeset.change(weekly_email_opt_in: false)
      |> Repo.update()
    else
      nil -> {:error, :not_found}
      {:error, :invalid} -> {:error, :invalid_token}
      {:error, _reason} = error -> error
    end
  end

  ## User registration

  @doc """
  Registers an unconfirmed user. Access is only granted after a magic link has
  been verified.
  """
  def register_user(attrs) do
    %User{}
    |> User.email_changeset(attrs)
    |> Repo.insert()
  end

  ## Session

  def generate_user_session_token(user) do
    {token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token)
    token
  end

  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)
    Repo.one(query)
  end

  def delete_user_session_token(token) do
    Repo.delete_all(from(UserToken, where: [token: ^token, context: "session"]))
    :ok
  end

  ## Magic links

  @doc """
  Gets the user for a valid, unexpired magic link without consuming it.

  A GET request can render a confirmation page, while only the CSRF-protected
  POST consumes the token and creates a session.
  """
  def get_user_by_magic_link_token(token) do
    case get_magic_link_entry(token) do
      {user, _token} -> user
      nil -> nil
    end
  end

  @doc """
  Gets the user and token record for a valid, unexpired magic link without
  consuming either. Used to render the confirmation page.
  """
  def get_magic_link_entry(token) do
    with {:ok, query} <- UserToken.verify_magic_link_token_query(token),
         {%User{} = user, %UserToken{} = user_token} <- Repo.one(query) do
      {user, user_token}
    else
      _ -> nil
    end
  end

  @doc """
  Consumes a magic link once, confirming the account if needed, and returns
  `{user, tokens_to_disconnect, pending_release_id}`.
  """
  def login_user_by_magic_link(token, opts \\ []) do
    case UserToken.verify_magic_link_token_query(token) do
      {:ok, query} ->
        Repo.transact(fn ->
          with {%User{} = user, _token} <- Repo.one(query),
               {:ok, locked_user} <- lock_user_for_confirmation(user.id),
               {_user, %UserToken{} = user_token} <-
                 query |> lock("FOR UPDATE") |> Repo.one() do
            confirm_user(locked_user, user_token, opts)
          else
            _ -> Repo.rollback(:not_found)
          end
        end)

      :error ->
        {:error, :not_found}
    end
  end

  # Serialize concurrent confirmations for the same account by locking the user
  # row before touching any token rows. Without this ordering, two different
  # magic links for one unconfirmed account can deadlock on the shared user row
  # and each other's tokens.
  defp lock_user_for_confirmation(user_id) do
    case Repo.one(from user in User, where: user.id == ^user_id, lock: "FOR UPDATE") do
      %User{} = locked_user -> {:ok, locked_user}
      nil -> :not_found
    end
  end

  defp confirm_user(user, user_token, opts) do
    pending_release_id = user_token.pending_release_id

    case apply_new_account_profile(user, opts) do
      {:ok, updated_user} when not is_nil(user.confirmed_at) ->
        Repo.delete!(user_token)
        {:ok, {updated_user, [], pending_release_id}}

      {:ok, updated_user} ->
        {:ok, confirmed_user} =
          updated_user |> User.confirm_changeset() |> Repo.update()

        tokens = Repo.all_by(UserToken, user_id: user.id)

        Repo.delete_all(from(token in UserToken, where: token.user_id == ^user.id))

        {:ok, {confirmed_user, tokens, pending_release_id}}

      {:error, _changeset} ->
        Repo.rollback(:invalid_profile)
    end
  end

  defp apply_new_account_profile(user, opts) do
    attrs = new_account_profile_attrs(user, opts)

    user
    |> User.profile_changeset(attrs)
    |> Repo.update()
  end

  # The optional name and weekly email prompt are only shown while confirming a
  # new account. Existing confirmed accounts keep their existing profile values.
  defp new_account_profile_attrs(%User{confirmed_at: nil}, opts) do
    %{}
    |> maybe_put_opt(:name, Keyword.get(opts, :name, :unset))
    |> maybe_put_opt(:weekly_email_opt_in, Keyword.get(opts, :weekly_email_opt_in, :unset))
  end

  defp new_account_profile_attrs(_user, _opts), do: %{}

  defp maybe_put_opt(attrs, _key, :unset), do: attrs
  defp maybe_put_opt(attrs, key, value), do: Map.put(attrs, key, value)

  @doc """
  Requests a sign-in link for a new or returning listener.

  Always returns `:ok`, whether the email is new, existing, invalid, or
  currently rate-limited, so callers cannot enumerate accounts.
  """
  def request_login_instructions(email, ip, magic_link_url_fun, opts \\ [])
      when is_function(magic_link_url_fun, 1) do
    with {:ok, email} <- normalize_email(email),
         {:ok, result} <- issue_throttled_login_token(email, ip, opts) do
      case result do
        {user, encoded_token, token_id} ->
          case UserNotifier.deliver_login_instructions(user, magic_link_url_fun.(encoded_token)) do
            {:ok, _email} ->
              :ok

            {:error, reason} ->
              Logger.error("Failed to deliver sign-in link: #{inspect(reason)}")
              Repo.delete_all(from token in UserToken, where: token.id == ^token_id)
              :ok
          end

        :throttled ->
          :ok
      end
    else
      _ -> :ok
    end
  end

  @doc """
  Delivers a magic link directly without the request throttle. User-facing
  requests should go through `request_login_instructions/4`.
  """
  def deliver_login_instructions(%User{} = user, magic_link_url_fun, opts \\ [])
      when is_function(magic_link_url_fun, 1) do
    {encoded_token, user_token} = build_login_token(user, opts)
    Repo.insert!(user_token)
    UserNotifier.deliver_login_instructions(user, magic_link_url_fun.(encoded_token))
  end

  defp build_login_token(user, opts) do
    UserToken.build_email_token(user, "login",
      requested_ip: Keyword.get(opts, :requested_ip),
      pending_release_id: validated_pending_release_id(opts)
    )
  end

  # Only an existing public release can ride along on a sign-in token.
  defp validated_pending_release_id(opts) do
    case Keyword.get(opts, :pending_release_id) do
      id when is_integer(id) and id > 0 ->
        if Releases.get_public_release(id), do: id, else: nil

      _ ->
        nil
    end
  end

  defp issue_throttled_login_token(email, ip, opts) do
    Repo.transact(fn ->
      lock_login_keys(email, ip)
      prune_expired_login_tokens()

      if login_rate_limited?(email, ip) do
        {:ok, :throttled}
      else
        with {:ok, user} <- find_or_register_user(email) do
          {encoded_token, user_token} =
            build_login_token(user, Keyword.put(opts, :requested_ip, ip))

          user_token = Repo.insert!(user_token)
          {:ok, {user, encoded_token, user_token.id}}
        end
      end
    end)
  end

  defp normalize_email(email) when is_binary(email) do
    normalized = email |> String.trim() |> String.downcase()
    changeset = User.email_changeset(%User{}, %{email: normalized}, validate_unique: false)

    if changeset.valid?, do: {:ok, normalized}, else: :error
  end

  defp normalize_email(_), do: :error

  defp find_or_register_user(email) do
    case get_user_by_email(email) do
      %User{} = user -> {:ok, user}
      nil -> register_user(%{email: email})
    end
  end

  # Serialize link requests for the same email and IP across app instances.
  defp lock_login_keys(email, ip) do
    email_key = advisory_key("login:email:" <> email)
    ip_key = advisory_key("login:ip:" <> ip)

    Repo.query!(
      "SELECT pg_advisory_xact_lock($1), pg_advisory_xact_lock($2)",
      [email_key, ip_key]
    )
  end

  defp advisory_key(value) do
    <<key::signed-integer-64, _rest::binary>> = :crypto.hash(:sha256, value)
    key
  end

  defp prune_expired_login_tokens do
    cutoff =
      DateTime.utc_now()
      |> DateTime.add(-UserToken.magic_link_validity_in_minutes(), :minute)

    Repo.delete_all(
      from token in UserToken,
        where: token.context == "login" and token.inserted_at < ^cutoff
    )
  end

  defp login_rate_limited?(email, ip) do
    window_start = DateTime.utc_now() |> DateTime.add(-@login_window_minutes, :minute)

    email_count =
      Repo.one(
        from token in UserToken,
          where:
            token.context == "login" and token.inserted_at > ^window_start and
              fragment("lower(?)", token.sent_to) == ^email,
          select: count(token.id)
      )

    ip_count =
      Repo.one(
        from token in UserToken,
          where:
            token.context == "login" and token.inserted_at > ^window_start and
              token.requested_ip == ^ip,
          select: count(token.id)
      )

    email_count >= @email_login_limit or ip_count >= @ip_login_limit
  end
end
