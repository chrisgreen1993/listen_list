defmodule ListenList.SavedReleases do
  @moduledoc """
  Per-account saved releases. Every operation is explicitly scoped to the
  authenticated user's scope.
  """

  import Ecto.Query, warn: false
  alias ListenList.Repo

  alias ListenList.Accounts.Scope
  alias ListenList.Releases
  alias ListenList.Releases.Release
  alias ListenList.SavedReleases.SavedRelease

  @default_per_page 20

  @doc """
  Parses and validates a release id from an event or URL and confirms the
  release exists and is publicly eligible to be saved.

  Accepts only a positive integer or its string form. Never raises for missing,
  malformed, unknown, or non-public releases.
  """
  def validate_release_id(release_id) do
    with {:ok, id} <- parse_release_id(release_id),
         %Release{} <- Releases.get_public_release(id) do
      {:ok, id}
    else
      {:error, :invalid_release} -> {:error, :invalid_release}
      nil -> {:error, :unavailable_release}
    end
  end

  @doc """
  Saves a public release for the scope's user. Idempotent.
  """
  def save_release(%Scope{user: %{id: user_id}}, release_id) when is_integer(user_id) do
    with {:ok, release_id} <- validate_release_id(release_id) do
      now = DateTime.utc_now()

      try do
        Repo.insert_all(
          SavedRelease,
          [
            %{
              user_id: user_id,
              release_id: release_id,
              inserted_at: now
            }
          ],
          on_conflict: :nothing,
          conflict_target: [:user_id, :release_id]
        )

        {:ok, :saved}
      rescue
        error in [Ecto.ConstraintError, Postgrex.Error] ->
          if constraint_violation?(error) do
            {:error, :unavailable_release}
          else
            reraise error, __STACKTRACE__
          end
      end
    end
  end

  def save_release(_scope, _release_id), do: {:error, :unauthenticated}

  @doc """
  Removes a release from the scope's saved list. Idempotent: removing a public
  release that is not saved is a successful no-op. Other users' saves are never
  touched.
  """
  def remove_release(%Scope{user: %{id: user_id}}, release_id) when is_integer(user_id) do
    with {:ok, release_id} <- validate_release_id(release_id) do
      Repo.delete_all(
        from saved in SavedRelease,
          where: saved.user_id == ^user_id and saved.release_id == ^release_id
      )

      :ok
    end
  end

  def remove_release(_scope, _release_id), do: {:error, :unauthenticated}

  @doc """
  Lists eligible saved releases for the scope's user, newest save first with a
  stable id tiebreak. Supports `:limit`, `:offset`, and keyset cursors returned
  by `list_saved_release_entries/2`: `:before` for older rows,
  `:starting_at` to include a row and everything older, and `:newer_than` for
  the nearest newer rows, returned newest first.
  """
  def list_saved_releases(scope, opts \\ [])

  def list_saved_releases(%Scope{user: %{id: user_id}}, opts) when is_integer(user_id) do
    scope = %Scope{user: %{id: user_id}}

    scope
    |> list_saved_release_entries(opts)
    |> Enum.map(& &1.release)
  end

  def list_saved_releases(_scope, _opts), do: []

  @doc """
  Lists saved releases with a keyset cursor for each entry. Use the final
  entry's `:cursor` to page without offsets, so inserts or deletes ahead of the
  cursor cannot skip or duplicate entries: `:before` reads older rows,
  `:starting_at` includes that row and everything older, and `:newer_than`
  returns the nearest newer rows, newest first.
  """
  def list_saved_release_entries(scope, opts \\ [])

  def list_saved_release_entries(%Scope{user: %{id: user_id}}, opts)
      when is_integer(user_id) do
    limit = positive_integer(Keyword.get(opts, :limit, @default_per_page), @default_per_page)
    offset = non_negative_integer(Keyword.get(opts, :offset, 0))

    query =
      from(saved in SavedRelease,
        join: release in Release,
        on: release.id == saved.release_id,
        where: saved.user_id == ^user_id,
        where: release.import_status in ^Releases.public_import_statuses()
      )

    {query, direction} =
      case Keyword.get(opts, :before) do
        {%DateTime{} = inserted_at, saved_id} when is_integer(saved_id) ->
          {where(
             query,
             [saved, _release],
             fragment("(?, ?) < (?, ?)", saved.inserted_at, saved.id, ^inserted_at, ^saved_id)
           ), :older}

        _ ->
          case Keyword.get(opts, :starting_at) do
            {%DateTime{} = inserted_at, saved_id} when is_integer(saved_id) ->
              {where(
                 query,
                 [saved, _release],
                 fragment(
                   "(?, ?) <= (?, ?)",
                   saved.inserted_at,
                   saved.id,
                   ^inserted_at,
                   ^saved_id
                 )
               ), :older}

            _ ->
              case Keyword.get(opts, :newer_than) do
                {%DateTime{} = inserted_at, saved_id} when is_integer(saved_id) ->
                  {where(
                     query,
                     [saved, _release],
                     fragment(
                       "(?, ?) > (?, ?)",
                       saved.inserted_at,
                       saved.id,
                       ^inserted_at,
                       ^saved_id
                     )
                   ), :newer}

                _ ->
                  {query, :older}
              end
          end
      end

    query =
      case direction do
        :older ->
          from([saved, release] in query,
            order_by: [desc: saved.inserted_at, desc: saved.id],
            limit: ^limit,
            offset: ^offset,
            select: {release, saved.inserted_at, saved.id}
          )

        :newer ->
          from([saved, release] in query,
            order_by: [asc: saved.inserted_at, asc: saved.id],
            limit: ^limit,
            select: {release, saved.inserted_at, saved.id}
          )
      end

    entries =
      query
      |> Repo.all()
      |> Enum.map(fn {release, inserted_at, saved_id} ->
        %{release: release, cursor: {inserted_at, saved_id}}
      end)

    case direction do
      :newer -> Enum.reverse(entries)
      :older -> entries
    end
  end

  def list_saved_release_entries(_scope, _opts), do: []

  @doc """
  Returns the saved entry for one public release, including its keyset cursor.
  """
  def saved_release_entry(%Scope{user: %{id: user_id}}, release_id)
      when is_integer(user_id) and is_integer(release_id) do
    from(saved in SavedRelease,
      join: release in Release,
      on: release.id == saved.release_id,
      where: saved.user_id == ^user_id,
      where: saved.release_id == ^release_id,
      where: release.import_status in ^Releases.public_import_statuses(),
      select: {release, saved.inserted_at, saved.id}
    )
    |> Repo.one()
    |> case do
      nil -> nil
      {release, inserted_at, saved_id} -> %{release: release, cursor: {inserted_at, saved_id}}
    end
  end

  def saved_release_entry(_scope, _release_id), do: nil

  @doc """
  Batch membership lookup for a loaded feed page or period window.

  Returns a `MapSet` of the release ids already saved by the scope's user.
  """
  def saved_release_ids(%Scope{user: %{id: user_id}}, release_ids)
      when is_integer(user_id) and is_list(release_ids) do
    ids =
      release_ids
      |> Enum.filter(&(is_integer(&1) and &1 > 0))
      |> Enum.uniq()

    case ids do
      [] ->
        MapSet.new()

      ids ->
        from(saved in SavedRelease,
          where: saved.user_id == ^user_id and saved.release_id in ^ids,
          select: saved.release_id
        )
        |> Repo.all()
        |> MapSet.new()
    end
  end

  def saved_release_ids(_scope, _release_ids), do: MapSet.new()

  defp constraint_violation?(%Postgrex.Error{postgres: %{code: code}})
       when code in [:foreign_key_violation, :unique_violation],
       do: true

  defp constraint_violation?(%Ecto.ConstraintError{}), do: true
  defp constraint_violation?(_), do: false

  defp parse_release_id(id) when is_integer(id) and id > 0, do: {:ok, id}
  defp parse_release_id(nil), do: {:error, :invalid_release}

  defp parse_release_id(id) when is_binary(id) do
    case Integer.parse(String.trim(id)) do
      {parsed, ""} when parsed > 0 -> {:ok, parsed}
      _ -> {:error, :invalid_release}
    end
  end

  defp parse_release_id(_), do: {:error, :invalid_release}

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_, default), do: default
  defp non_negative_integer(value) when is_integer(value) and value >= 0, do: value
  defp non_negative_integer(_), do: 0
end
