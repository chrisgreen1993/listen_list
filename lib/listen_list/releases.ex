defmodule ListenList.Releases do
  @moduledoc """
  The Releases context.
  """

  import Ecto.Query, warn: false
  alias ListenList.Repo

  alias ListenList.Releases.Release
  alias ListenList.Reddit.Embed
  alias ListenList.Utils.Time
  alias ListenList.Releases.Macros

  require ListenList.Releases.Macros
  require Logger

  @public_import_statuses [:manual, :auto]

  @doc """
  Import statuses that are eligible to appear in public browse, saved lists,
  and saved-release operations.
  """
  def public_import_statuses, do: @public_import_statuses

  @doc """
  Returns the list of releases.

  ## Examples

      iex> list_releases()
      [%Release{}, ...]

  """
  def list_releases do
    Repo.all(Release)
  end

  def list_releases_for_import_status(import_status, limit) do
    query =
      from r in Release,
        select: [:id, :artist, :album, :post_url, :post_raw, :score, :import_status, :import_type],
        where: r.import_status == ^import_status,
        order_by: [desc: r.score],
        limit: ^limit

    Repo.all(query)
  end

  def list_releases_for_period(start_date, end_date, limit, opts \\ [])

  def list_releases_for_period(start_date, end_date, limit, offset) when is_integer(offset) do
    list_releases_for_period(start_date, end_date, limit, offset: offset)
  end

  def list_releases_for_period(start_date, end_date, limit, opts) when is_list(opts) do
    offset = Keyword.get(opts, :offset, 0)
    subreddits = Keyword.get(opts, :subreddits)

    # A release can be posted to more than one subreddit. Keep the highest scoring post
    # per artist/album, then apply the feed ordering and pagination to the deduplicated rows.
    deduped_query =
      from(r in Release,
        select: [
          :id,
          :thumbnail_url,
          :artist,
          :album,
          :subreddit,
          :score,
          :post_url,
          :url,
          :post_created_at
        ],
        where: r.import_status in ^@public_import_statuses,
        where: r.post_created_at >= ^start_date,
        where: r.post_created_at < ^end_date,
        distinct: [asc: Macros.release_dedupe_key(r)],
        order_by: [
          asc: Macros.release_dedupe_key(r),
          desc: r.score,
          asc: r.post_created_at,
          asc: r.id
        ]
      )
      |> filter_by_subreddits(subreddits)

    from(r in subquery(deduped_query),
      order_by: [desc: r.score, asc: r.id],
      limit: ^limit,
      offset: ^offset
    )
    |> Repo.all()
  end

  @doc """
  Returns the previous week's top releases for the weekly email, or `nil`.

  `nil` means last week did not have enough releases to qualify, which is what
  the email job treats as "nothing to send".
  """
  def list_top_releases_for_weekly_email() do
    DateTime.utc_now()
    |> Time.end_of_release_period(:week)
    |> list_top_releases_grouped_by_period(:week,
      min_per_period: 4,
      max_per_period: 4,
      max_periods: 1
    )
    |> Enum.at(0)
  end

  @doc """
  Returns the top qualifying periods around `start_date`, newest period first.

  Each period is a map with its bounds and its best releases:

      [
        %{
          period_type: :week | :month | :year,
          period_start: ~D[2020-01-02],
          period_end: ~D[2020-01-09],
          releases: [%Release{}, ...]
        },
        ...
      ]

  `period_end` identifies a period: the feed uses it as the stream `dom_id` and
  as its paging cursor.

  Only periods with at least `:min_per_period` releases are returned, so the
  list is empty when releases exist but no single period has enough of them.
  It holds at most `max_periods` periods, newest first; the newest one ends at
  `start_date`.

  ## Options

    * `:max_per_period` (required) — how many releases to keep per period, best
      by score first
    * `:max_periods` (required) — how many periods to return at most
    * `:min_per_period` — releases a period needs to be returned, defaults to 4
    * `:scan_windows` — how many extra windows to scan through when periods do
      not qualify, defaults to 0. The feed passes 2 so a few quiet weeks do not
      end the list while older releases exist; the weekly email keeps the
      strict default so it only ever looks at its own week.
    * `:subreddits` — list of subreddit names to include, defaults to `nil`
      (all subreddits); an empty list returns no releases

  ## Examples

      # The current week's best five releases, or [] if fewer than four qualify.
      Releases.list_top_releases_grouped_by_period(
        ListenList.Utils.Time.end_of_release_period(DateTime.utc_now(), :week),
        :week,
        max_per_period: 5,
        max_periods: 1
      )

  """
  def list_top_releases_grouped_by_period(start_date, period, opts) do
    opts = Keyword.merge([min_per_period: 4, scan_windows: 0], opts)

    # Read the options by key: a keyword-list pattern would depend on the
    # order `Keyword.merge/2` happens to produce for the keys a caller passes,
    # which is how a caller that omits one could stop matching at all.
    min_per_period = Keyword.fetch!(opts, :min_per_period)
    max_per_period = Keyword.fetch!(opts, :max_per_period)
    max_periods = Keyword.fetch!(opts, :max_periods)
    scan_windows = Keyword.fetch!(opts, :scan_windows)
    subreddits = Keyword.get(opts, :subreddits)

    if min_per_period > max_per_period do
      raise ArgumentError, "min_per_period must not be greater than max_per_period"
    end

    intervals =
      start_date
      |> Time.past_intervals_for_period(period, max_periods * (scan_windows + 1))
      |> Enum.with_index()
      |> Enum.map(fn {%{start_date: start_date, end_date: end_date}, index} ->
        %{index: index, start_date: start_date, end_date: end_date}
      end)

    # Fetch in window-sized batches. Dense feeds need just one query; sparse
    # feeds use at most scan_windows + 1 queries, rather than one per period.
    intervals
    |> Enum.chunk_every(max_periods)
    |> Enum.reduce_while([], fn batch, periods ->
      releases_by_index = fetch_releases_for_intervals(batch, max_per_period, subreddits)

      periods =
        Enum.reduce_while(batch, periods, fn interval, periods ->
          releases = Map.get(releases_by_index, interval.index, [])

          if length(releases) >= min_per_period do
            periods = [
              %{
                period_type: period,
                period_start: DateTime.to_date(interval.start_date),
                period_end: DateTime.to_date(interval.end_date),
                releases: releases
              }
              | periods
            ]

            if length(periods) >= max_periods, do: {:halt, periods}, else: {:cont, periods}
          else
            {:cont, periods}
          end
        end)

      if length(periods) >= max_periods, do: {:halt, periods}, else: {:cont, periods}
    end)
    |> Enum.reverse()
  end

  # One round trip per batch. The lateral subquery applies the score/id
  # ordering and limit separately to each interval, so a sparse scan never
  # transfers every release from those weeks to the application.
  defp fetch_releases_for_intervals(intervals, max_per_period, subreddits) do
    # Deduplicate cross-subreddit posts per interval before limiting, so duplicates
    # don't take up slots in a period.
    deduped_releases =
      from(r in Release,
        select: [
          :id,
          :thumbnail_url,
          :artist,
          :album,
          :subreddit,
          :score,
          :post_url,
          :url,
          :post_created_at
        ],
        where: r.import_status in ^@public_import_statuses,
        where: r.post_created_at >= parent_as(:interval).start_date,
        where: r.post_created_at < parent_as(:interval).end_date,
        distinct: [asc: Macros.release_dedupe_key(r)],
        order_by: [
          asc: Macros.release_dedupe_key(r),
          desc: r.score,
          asc: r.post_created_at,
          asc: r.id
        ]
      )
      |> filter_by_subreddits(subreddits)

    releases =
      from r in subquery(deduped_releases),
        order_by: [desc: r.score, asc: r.id],
        limit: ^max_per_period

    from(
      i in values(intervals, %{
        index: :integer,
        start_date: :utc_datetime_usec,
        end_date: :utc_datetime_usec
      }),
      as: :interval,
      inner_lateral_join: r in subquery(releases),
      on: true,
      select: {i.index, r},
      order_by: [asc: i.index, desc: r.score, asc: r.id]
    )
    |> Repo.all()
    |> Enum.group_by(fn {index, _release} -> index end, fn {_index, release} -> release end)
  end

  defp filter_by_subreddits(query, nil), do: query
  defp filter_by_subreddits(query, []), do: where(query, [r], false)

  defp filter_by_subreddits(query, subreddits),
    do: where(query, [r], r.subreddit in ^subreddits)

  @doc """
  Fetches the window of periods ending at `end_date` and classifies the result
  against the periods already on screen (`window`, newest first).

  Returns a map with:

  * `:periods` — the fetched period blocks, newest first
  * `:ends` — the period end dates of those blocks
  * `:new_ends` — the subset that `window` does not hold. Empty means the fetch
    found nothing new in that direction: the feed has reached its end there,
    and re-streaming would only duplicate what is already on screen.

  Options are passed to `list_top_releases_grouped_by_period/3`; the required
  ones (`:max_per_period`, `:max_periods`) default to a feed-sized window here.
  The feed browsing window defaults to `:min_per_period` of 1 so low-volume
  subreddits still show periods and their "View all" links.
  """
  def fetch_period_window(end_date, period, window, opts) do
    opts =
      Keyword.merge([min_per_period: 1, max_per_period: 5, scan_windows: 0], opts)

    periods = list_top_releases_grouped_by_period(to_datetime(end_date), period, opts)

    ends = Enum.map(periods, & &1.period_end)

    %{periods: periods, ends: ends, new_ends: Enum.reject(ends, &(&1 in window))}
  end

  # Window boundaries travel as period end dates; the release queries compare
  # against a :utc_datetime_usec column, so they need a DateTime.
  defp to_datetime(%DateTime{} = date_time), do: date_time

  defp to_datetime(%Date{} = date), do: DateTime.new!(date, ~T[00:00:00], "Etc/UTC")

  @doc """
  Gets a single release.

  Raises `Ecto.NoResultsError` if the Release does not exist.

  ## Examples

      iex> get_release!(123)
      %Release{}

      iex> get_release!(456)
      ** (Ecto.NoResultsError)

  """
  def get_release!(id), do: Repo.get!(Release, id)

  @doc """
  Gets a single publicly eligible release, or nil when it is missing or not
  public.
  """
  def get_public_release(id) when is_integer(id) and id > 0 do
    Repo.one(
      from release in Release,
        where: release.id == ^id and release.import_status in ^@public_import_statuses
    )
  end

  def get_public_release(_id), do: nil

  @doc """
  Creates a release.

  ## Examples

      iex> create_release(%{field: value})
      {:ok, %Release{}}

      iex> create_release(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_release(attrs \\ %{}) do
    %Release{}
    |> Release.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a release.

  ## Examples

      iex> update_release(release, %{field: new_value})
      {:ok, %Release{}}

      iex> update_release(release, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_release(%Release{} = release, attrs) do
    release
    |> Release.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Updates just the embed data for a release.

  Used by the embed backfill, which works from a release id and url so it doesn't have to load
  and validate the whole record.
  """
  def update_embed(id, embed) when is_integer(id) do
    Release
    |> where([r], r.id == ^id)
    |> Repo.update_all(set: [embed: embed])
  end

  @doc """
  Deletes a release.

  ## Examples

      iex> delete_release(release)
      {:ok, %Release{}}

      iex> delete_release(release)
      {:error, %Ecto.Changeset{}}

  """
  def delete_release(%Release{} = release) do
    Repo.delete(release)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking release changes.

  ## Examples

      iex> change_release(release)
      %Ecto.Changeset{data: %Release{}}

  """
  def change_release(%Release{} = release, attrs \\ %{}) do
    Release.changeset(release, attrs)
  end

  @doc """
  Reuses a stored embed when a reimport sees the same release URL.

  An empty or unplayable embed is left for the resolver to retry.
  """
  def reuse_existing_embeds(releases) do
    ids = Enum.map(releases, & &1.reddit_id)

    existing =
      from(r in Release,
        where: r.reddit_id in ^ids,
        select: {r.reddit_id, r.url, r.embed}
      )
      |> Repo.all()
      |> Map.new(fn {id, url, embed} -> {id, {url, embed}} end)

    Enum.map(releases, fn release ->
      case Map.get(existing, release.reddit_id) do
        {url, embed} when url == release.url ->
          if Embed.has_embed?(embed), do: Map.put(release, :embed, embed), else: release

        _ ->
          release
      end
    end)
  end

  # Create or update releases
  # insert_all only takes maps so we need to validate changesets manually
  def create_or_update_releases(releases) do
    valid_releases =
      Enum.map(releases, fn release ->
        release = Map.update(release, :embed, nil, &Embed.normalize_embed/1)

        %Release{}
        |> Release.changeset(release)
        |> Ecto.Changeset.apply_action(:insert)
        |> case do
          {:ok, record} ->
            release_to_map_for_insert(record)

          {:error, changeset} ->
            Logger.error(
              "Invalid release: #{inspect(release)}, changeset: #{inspect(changeset.errors)}"
            )

            nil
        end
      end)
      |> Enum.reject(&is_nil/1)

    Repo.insert_all(Release, valid_releases,
      on_conflict: Macros.create_or_update_conflict_action(),
      conflict_target: :reddit_id
    )
  end

  # Convert a release to a bare map with timestamps for insert_all
  defp release_to_map_for_insert(%Release{} = release) do
    current_time = DateTime.utc_now()

    release
    |> Release.to_storable_map()
    # Drop id otherwise we'll get not null violations
    |> Map.drop([:id])
    |> Map.merge(%{inserted_at: current_time, updated_at: current_time})
  end
end
