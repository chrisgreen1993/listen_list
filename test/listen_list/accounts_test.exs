defmodule ListenList.AccountsTest do
  use ListenList.DataCase, async: true

  import Ecto.Query
  alias ListenList.Accounts
  alias ListenList.Accounts.{User, UserToken}
  alias ListenList.Repo

  import ListenList.AccountsFixtures
  import ListenList.ReleasesFixtures

  describe "register_user/1" do
    test "requires a valid, unique email" do
      assert {:error, changeset} = Accounts.register_user(%{})
      assert %{email: ["can't be blank"]} = errors_on(changeset)

      assert {:error, changeset} = Accounts.register_user(%{email: "not valid"})
      assert %{email: ["must have the @ sign and no spaces"]} = errors_on(changeset)

      user = user_fixture()
      assert {:error, changeset} = Accounts.register_user(%{email: String.upcase(user.email)})
      assert %{email: ["has already been taken"]} = errors_on(changeset)

      {:ok, new_user} = Accounts.register_user(%{email: "new@example.com"})
      assert new_user.confirmed_at == nil
    end
  end

  describe "request_login_instructions/4" do
    test "creates an unconfirmed account and one login token for a new email" do
      assert :ok =
               Accounts.request_login_instructions(
                 "new@example.com",
                 "203.0.113.1",
                 &"[TOKEN]#{&1}[TOKEN]"
               )

      user = Repo.get_by!(User, email: "new@example.com")
      assert user.confirmed_at == nil
      assert [token] = Repo.all_by(UserToken, user_id: user.id)
      assert token.context == "login"
      assert token.sent_to == "new@example.com"
      assert token.requested_ip == "203.0.113.1"
    end

    test "reuses the account for an existing email" do
      user = user_fixture()

      assert :ok =
               Accounts.request_login_instructions(
                 user.email,
                 "203.0.113.1",
                 &"[TOKEN]#{&1}[TOKEN]"
               )

      assert Repo.aggregate(User, :count) == 1
      assert Repo.aggregate(from(t in UserToken, where: t.context == "login"), :count) == 1
    end

    test "attaches a validated pending public release id to the login token" do
      release = release_fixture()
      hidden = release_fixture(%{import_status: :in_review})

      assert :ok =
               Accounts.request_login_instructions(
                 "pending@example.com",
                 "203.0.113.2",
                 &"[TOKEN]#{&1}[TOKEN]",
                 pending_release_id: release.id
               )

      token = Repo.get_by!(UserToken, sent_to: "pending@example.com")
      assert token.pending_release_id == release.id

      assert :ok =
               Accounts.request_login_instructions(
                 "hidden@example.com",
                 "203.0.113.3",
                 &"[TOKEN]#{&1}[TOKEN]",
                 pending_release_id: hidden.id
               )

      assert Repo.get_by!(UserToken, sent_to: "hidden@example.com").pending_release_id == nil

      assert :ok =
               Accounts.request_login_instructions(
                 "bogus@example.com",
                 "203.0.113.4",
                 &"[TOKEN]#{&1}[TOKEN]",
                 pending_release_id: 987_654_321
               )

      assert Repo.get_by!(UserToken, sent_to: "bogus@example.com").pending_release_id == nil
    end

    test "returns :ok without sending or creating for invalid email" do
      assert :ok =
               Accounts.request_login_instructions(
                 "not-an-email",
                 "203.0.113.1",
                 &"[TOKEN]#{&1}[TOKEN]"
               )

      assert Repo.aggregate(User, :count) == 0
      assert Repo.aggregate(UserToken, :count) == 0
    end

    test "limits link requests per email" do
      for _ <- 1..4 do
        assert :ok =
                 Accounts.request_login_instructions(
                   "limited@example.com",
                   "203.0.113.1",
                   &"[TOKEN]#{&1}[TOKEN]"
                 )
      end

      user = Repo.get_by!(User, email: "limited@example.com")
      assert Repo.aggregate(from(t in UserToken, where: t.user_id == ^user.id), :count) == 3
    end

    test "limits link requests per IP across addresses" do
      for i <- 1..11 do
        assert :ok =
                 Accounts.request_login_instructions(
                   "ip#{i}@example.com",
                   "203.0.113.9",
                   &"[TOKEN]#{&1}[TOKEN]"
                 )
      end

      assert Repo.aggregate(from(t in UserToken, where: t.requested_ip == "203.0.113.9"), :count) ==
               10
    end

    test "failed email delivery does not consume the rate-limit allowance" do
      Swoosh.Adapters.Test.fail_next_delivery(:timeout)

      assert :ok =
               Accounts.request_login_instructions(
                 "delivery-failure@example.com",
                 "203.0.113.30",
                 &"[TOKEN]#{&1}[TOKEN]"
               )

      user = Repo.get_by!(User, email: "delivery-failure@example.com")

      assert Repo.aggregate(
               from(token in UserToken,
                 where: token.context == "login" and token.user_id == ^user.id
               ),
               :count
             ) == 0

      # The full three-link allowance is still available after the failed send.
      for _ <- 1..3 do
        assert :ok =
                 Accounts.request_login_instructions(
                   "delivery-failure@example.com",
                   "203.0.113.30",
                   &"[TOKEN]#{&1}[TOKEN]"
                 )
      end

      assert Repo.aggregate(
               from(token in UserToken,
                 where: token.context == "login" and token.user_id == ^user.id
               ),
               :count
             ) == 3
    end

    test "old login tokens are pruned when a new link is requested" do
      assert :ok =
               Accounts.request_login_instructions(
                 "prune@example.com",
                 "203.0.113.4",
                 &"[TOKEN]#{&1}[TOKEN]"
               )

      Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])

      assert :ok =
               Accounts.request_login_instructions(
                 "prune@example.com",
                 "203.0.113.4",
                 &"[TOKEN]#{&1}[TOKEN]"
               )

      assert [token] = Repo.all(UserToken)
      assert token.inserted_at > ~N[2021-01-01 00:00:00]
    end
  end

  describe "magic links" do
    test "GET lookup does not consume the link, POST consumption confirms once" do
      user = unconfirmed_user_fixture()
      {encoded_token, _hashed_token} = generate_user_magic_link_token(user)

      assert Accounts.get_user_by_magic_link_token(encoded_token).id == user.id
      refute Repo.get!(User, user.id).confirmed_at

      assert {:ok, {confirmed_user, [_], nil}} =
               Accounts.login_user_by_magic_link(encoded_token)

      assert confirmed_user.confirmed_at
      assert Repo.get!(User, user.id).confirmed_at

      assert {:error, :not_found} = Accounts.login_user_by_magic_link(encoded_token)
    end

    test "consuming a link returns its pending release id" do
      release = release_fixture()
      user = unconfirmed_user_fixture()

      {encoded_token, user_token} =
        Accounts.UserToken.build_email_token(user, "login", pending_release_id: release.id)

      Repo.insert!(user_token)

      assert {:ok, {confirmed_user, [_], pending_release_id}} =
               Accounts.login_user_by_magic_link(encoded_token)

      assert confirmed_user.confirmed_at
      assert pending_release_id == release.id
    end

    test "confirmed user signs in without changing confirmed_at" do
      user = user_fixture()
      {encoded_token, _hashed_token} = generate_user_magic_link_token(user)

      assert {:ok, {^user, [], nil}} = Accounts.login_user_by_magic_link(encoded_token)
      assert {:error, :not_found} = Accounts.login_user_by_magic_link(encoded_token)
    end

    test "rejects malformed and expired tokens" do
      assert Accounts.get_user_by_magic_link_token("invalid") == nil
      assert {:error, :not_found} = Accounts.login_user_by_magic_link("invalid")

      user = user_fixture()
      {encoded_token, _hashed_token} = generate_user_magic_link_token(user)

      Repo.update_all(UserToken,
        set: [inserted_at: DateTime.add(DateTime.utc_now(), -16, :minute)]
      )

      assert Accounts.get_user_by_magic_link_token(encoded_token) == nil
      assert {:error, :not_found} = Accounts.login_user_by_magic_link(encoded_token)
    end
  end

  describe "weekly email accounts" do
    test "lists only confirmed users who opted in" do
      included = user_fixture(%{name: "Included", weekly_email_opt_in: true})
      _confirmed_not_opted_in = user_fixture(%{name: "No Email", weekly_email_opt_in: false})

      unconfirmed =
        unconfirmed_user_fixture(%{email: "unconfirmed-weekly@example.com"})
        |> Ecto.Changeset.change(name: "Unconfirmed", weekly_email_opt_in: true)
        |> Repo.update!()

      assert Accounts.list_confirmed_weekly_email_users() == [included]
      refute unconfirmed.id == included.id
    end

    test "unsubscribe token turns off weekly emails without deleting the account" do
      user = user_fixture(%{name: "Weekly Reader", weekly_email_opt_in: true})
      token = Accounts.WeeklyEmailToken.sign_unsubscribe_token(user.id)

      assert {:ok, unsubscribed} = Accounts.unsubscribe_weekly_email_by_token(token)
      refute unsubscribed.weekly_email_opt_in
      assert Repo.get!(User, user.id).email == user.email
      refute Repo.get!(User, user.id).weekly_email_opt_in
    end

    test "invalid unsubscribe token is rejected" do
      assert {:error, :invalid_token} = Accounts.unsubscribe_weekly_email_by_token("invalid")
    end
  end

  describe "sessions" do
    test "session tokens are stored, authenticated and deleted" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      assert {session_user, token_inserted_at} = Accounts.get_user_by_session_token(token)
      assert session_user.id == user.id
      assert session_user.authenticated_at
      assert token_inserted_at

      assert Accounts.delete_user_session_token(token) == :ok
      refute Accounts.get_user_by_session_token(token)
    end

    test "expired session token is rejected" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      refute Accounts.get_user_by_session_token(token)
    end
  end
end
