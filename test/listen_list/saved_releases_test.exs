defmodule ListenList.SavedReleasesTest do
  use ListenList.DataCase, async: true

  import Ecto.Query
  import ListenList.ReleasesFixtures
  import ListenList.AccountsFixtures

  alias ListenList.Accounts.Scope
  alias ListenList.Releases
  alias ListenList.Repo
  alias ListenList.SavedReleases
  alias ListenList.SavedReleases.SavedRelease

  setup do
    user = user_fixture()
    other_user = user_fixture()
    %{scope: Scope.for_user(user), user: user, other_scope: Scope.for_user(other_user)}
  end

  describe "save_release/2" do
    test "saves a public release for the scoped user idempotently", %{scope: scope, user: user} do
      release = release_fixture()

      assert {:ok, :saved} = SavedReleases.save_release(scope, release.id)
      assert {:ok, :saved} = SavedReleases.save_release(scope, release.id)

      assert [saved] = Repo.all(SavedRelease)
      assert saved.user_id == user.id
      assert saved.release_id == release.id
    end

    test "accepts string ids and keeps saves isolated per account", %{
      scope: scope,
      other_scope: other_scope
    } do
      release = release_fixture()

      assert {:ok, :saved} = SavedReleases.save_release(scope, "#{release.id}")
      assert {:ok, :saved} = SavedReleases.save_release(other_scope, release.id)
      assert Repo.aggregate(SavedRelease, :count) == 2
    end

    test "requires an authenticated scope", %{scope: scope} do
      release = release_fixture()

      assert {:error, :unauthenticated} = SavedReleases.save_release(nil, release.id)
      assert {:error, :unauthenticated} = SavedReleases.save_release(%Scope{}, release.id)
      assert {:error, :invalid_release} = SavedReleases.save_release(scope, nil)
    end

    test "rejects malformed, missing, and non-public release ids without crashing", %{
      scope: scope
    } do
      public = release_fixture()
      _ = public

      for bad_id <- [nil, "", "abc", "-1", "0", "1.5", "2 extra", 0, -5, 999_999_999, %{}] do
        assert {:error, _reason} = SavedReleases.save_release(scope, bad_id)
      end

      assert {:error, :invalid_release} = SavedReleases.save_release(scope, "abc")
      assert {:error, :unavailable_release} = SavedReleases.save_release(scope, 999_999_999)

      for status <- [:in_review, :rejected] do
        hidden = release_fixture(%{import_status: status})

        assert {:error, :unavailable_release} =
                 SavedReleases.save_release(scope, hidden.id)
      end

      assert Repo.aggregate(SavedRelease, :count) == 0
    end
  end

  describe "remove_release/2" do
    test "removes only the scoped user's save and is idempotent", %{
      scope: scope,
      other_scope: other_scope
    } do
      release = release_fixture()
      {:ok, :saved} = SavedReleases.save_release(scope, release.id)
      {:ok, :saved} = SavedReleases.save_release(other_scope, release.id)

      assert :ok = SavedReleases.remove_release(scope, release.id)
      assert :ok = SavedReleases.remove_release(scope, release.id)

      assert [%SavedRelease{}] = Repo.all(SavedRelease)
      assert Repo.one(SavedRelease).user_id != scope.user.id
    end

    test "rejects malformed and non-public ids without crashing", %{scope: scope} do
      assert {:error, :invalid_release} = SavedReleases.remove_release(scope, "nope")
      assert {:error, :unauthenticated} = SavedReleases.remove_release(nil, 1)

      release = release_fixture()
      {:ok, :saved} = SavedReleases.save_release(scope, release.id)
      Repo.update_all(Releases.Release, set: [import_status: :rejected])

      assert {:error, :unavailable_release} = SavedReleases.remove_release(scope, release.id)
      assert Repo.aggregate(SavedRelease, :count) == 1
    end
  end

  describe "list_saved_releases/2" do
    test "returns the user's eligible releases newest save first", %{
      scope: scope,
      other_scope: other_scope
    } do
      first = release_fixture(%{album: "First"})
      second = release_fixture(%{album: "Second"})
      third = release_fixture(%{album: "Third"})
      hidden = release_fixture(%{album: "Hidden"})
      other = release_fixture(%{album: "Other user"})

      for release <- [first, second, third, hidden] do
        {:ok, :saved} = SavedReleases.save_release(scope, release.id)
      end

      {:ok, :saved} = SavedReleases.save_release(other_scope, other.id)

      set_saved_time(first, ~U[2026-01-01 00:00:00.000000Z])
      set_saved_time(second, ~U[2026-01-02 00:00:00.000000Z])
      set_saved_time(third, ~U[2026-01-03 00:00:00.000000Z])
      set_saved_time(hidden, ~U[2026-01-04 00:00:00.000000Z])

      Repo.update_all(from(r in Releases.Release, where: r.id == ^hidden.id),
        set: [import_status: :rejected]
      )

      assert Enum.map(SavedReleases.list_saved_releases(scope), & &1.id) == [
               third.id,
               second.id,
               first.id
             ]

      assert Enum.map(SavedReleases.list_saved_releases(scope, limit: 2), & &1.id) == [
               third.id,
               second.id
             ]

      assert Enum.map(SavedReleases.list_saved_releases(scope, limit: 2, offset: 2), & &1.id) ==
               [first.id]
    end

    test "keyset pagination stays aligned when saves change ahead of the cursor", %{
      scope: scope
    } do
      releases =
        for i <- 1..5 do
          release = release_fixture(%{album: "Cursor #{i}"})
          {:ok, :saved} = SavedReleases.save_release(scope, release.id)
          set_saved_time(release, DateTime.add(~U[2026-01-01 00:00:00.000000Z], i, :second))
          release
        end

      [newest, second_newest, third | _] = Enum.reverse(releases)

      first_page = SavedReleases.list_saved_release_entries(scope, limit: 2)
      assert Enum.map(first_page, & &1.release.id) == [newest.id, second_newest.id]
      cursor = List.last(first_page).cursor

      # Another tab deletes a loaded save and adds a brand-new save.
      new_release = release_fixture(%{album: "Cursor new"})
      {:ok, :saved} = SavedReleases.save_release(scope, new_release.id)

      Repo.delete_all(
        from(saved in SavedRelease,
          where: saved.user_id == ^scope.user.id and saved.release_id == ^newest.id
        )
      )

      next_page =
        SavedReleases.list_saved_release_entries(scope, limit: 2, before: cursor)

      assert Enum.map(next_page, & &1.release.id) == [third.id, Enum.at(releases, 1).id]
      refute Enum.any?(next_page, &(&1.release.id == second_newest.id))
    end

    test "uses a stable id tiebreak for equal save times", %{scope: scope} do
      first = release_fixture()
      second = release_fixture()
      {:ok, :saved} = SavedReleases.save_release(scope, first.id)
      {:ok, :saved} = SavedReleases.save_release(scope, second.id)
      time = ~U[2026-01-01 00:00:00.000000Z]
      set_saved_time(first, time)
      set_saved_time(second, time)

      assert Enum.map(SavedReleases.list_saved_releases(scope), & &1.id) == [second.id, first.id]
    end

    test "reads nearest newer rows and inclusive starts with stable ordering", %{
      scope: scope,
      other_scope: other_scope
    } do
      releases =
        for i <- 1..8 do
          release = release_fixture(%{album: "Keyset #{i}"})
          {:ok, :saved} = SavedReleases.save_release(scope, release.id)
          set_saved_time(release, DateTime.add(~U[2026-01-01 00:00:00.000000Z], i, :second))
          release
        end

      hidden = release_fixture(%{album: "Hidden newer"})
      other = release_fixture(%{album: "Other newer"})
      {:ok, :saved} = SavedReleases.save_release(scope, hidden.id)
      {:ok, :saved} = SavedReleases.save_release(other_scope, other.id)
      set_saved_time(hidden, ~U[2026-01-01 00:00:09.000000Z])
      set_saved_time(other, ~U[2026-01-01 00:00:10.000000Z])

      Repo.update_all(from(r in Releases.Release, where: r.id == ^hidden.id),
        set: [import_status: :rejected]
      )

      cursor = List.last(SavedReleases.list_saved_release_entries(scope, limit: 4)).cursor

      newer = SavedReleases.list_saved_release_entries(scope, limit: 2, newer_than: cursor)

      assert Enum.map(newer, & &1.release.id) == [
               Enum.at(releases, 6).id,
               Enum.at(releases, 5).id
             ]

      all_newer =
        SavedReleases.list_saved_release_entries(scope, limit: 10, newer_than: cursor)

      assert Enum.map(all_newer, & &1.release.id) ==
               releases |> Enum.slice(5, 3) |> Enum.reverse() |> Enum.map(& &1.id)

      inclusive =
        SavedReleases.list_saved_release_entries(scope, limit: 10, starting_at: cursor)

      assert Enum.map(inclusive, & &1.release.id) ==
               releases |> Enum.take(5) |> Enum.reverse() |> Enum.map(& &1.id)
    end

    test "fetches one saved entry with its cursor for the owning account only", %{
      scope: scope,
      other_scope: other_scope
    } do
      release = release_fixture()
      hidden = release_fixture()
      {:ok, :saved} = SavedReleases.save_release(scope, release.id)
      {:ok, :saved} = SavedReleases.save_release(scope, hidden.id)

      Repo.update_all(from(r in Releases.Release, where: r.id == ^hidden.id),
        set: [import_status: :rejected]
      )

      entry = SavedReleases.saved_release_entry(scope, release.id)
      assert entry.release.id == release.id
      assert {inserted_at, saved_id} = entry.cursor
      assert %DateTime{} = inserted_at
      assert is_integer(saved_id)

      assert SavedReleases.saved_release_entry(scope, hidden.id) == nil
      assert SavedReleases.saved_release_entry(other_scope, release.id) == nil
      assert SavedReleases.saved_release_entry(nil, release.id) == nil
    end

    test "returns none for missing scope", %{scope: scope} do
      release = release_fixture()
      {:ok, :saved} = SavedReleases.save_release(scope, release.id)

      assert SavedReleases.list_saved_releases(nil) == []
      assert SavedReleases.saved_release_ids(nil, [release.id]) == MapSet.new()
    end
  end

  describe "saved_release_ids/2" do
    test "batches membership for the scoped user only", %{scope: scope, other_scope: other_scope} do
      saved = release_fixture()
      saved_other = release_fixture()
      unsaved = release_fixture()
      {:ok, :saved} = SavedReleases.save_release(scope, saved.id)
      {:ok, :saved} = SavedReleases.save_release(other_scope, saved_other.id)

      assert SavedReleases.saved_release_ids(scope, [
               saved.id,
               saved_other.id,
               unsaved.id,
               "bad",
               nil
             ]) == MapSet.new([saved.id])
    end

    test "handles empty lists", %{scope: scope} do
      assert SavedReleases.saved_release_ids(scope, []) == MapSet.new()
    end
  end

  describe "deletion cascades" do
    test "deleting a release removes saved rows", %{scope: scope} do
      release = release_fixture()
      {:ok, :saved} = SavedReleases.save_release(scope, release.id)
      {:ok, _} = Releases.delete_release(release)
      assert Repo.aggregate(SavedRelease, :count) == 0
    end
  end

  describe "validate_release_id/1" do
    test "returns normalized ids only for public releases" do
      release = release_fixture()
      assert {:ok, id} = SavedReleases.validate_release_id(" #{release.id} ")
      assert id == release.id
      assert {:error, :invalid_release} = SavedReleases.validate_release_id("bad")
      assert {:error, :unavailable_release} = SavedReleases.validate_release_id(123_456_789)
    end
  end

  defp set_saved_time(release, time) do
    Repo.update_all(
      from(s in SavedRelease, where: s.release_id == ^release.id),
      set: [inserted_at: time]
    )
  end
end
