defmodule Mix.Tasks.BackfillReleaseEmbeds do
  import Ecto.Query

  alias ListenList.Reddit.Embed
  alias ListenList.Releases
  alias ListenList.Releases.Release
  alias ListenList.Repo

  use Mix.Task

  require Logger

  @requirements ["app.config"]

  @default_batch_size 50
  @default_pause_ms 250

  @shortdoc "Resolves the embed for releases that don't have one yet"

  @moduledoc """
  Resolves and stores the embed data for every release that doesn't have any.

  Reddit stopped providing oEmbed data for Spotify and Bandcamp links in June 2025, so releases
  imported since then have no embed. Embeds are resolved from the release url.

  It first converts the oEmbed markup Reddit stored on older releases into a provider and id,
  which needs no requests. Releases from providers we don't play ourselves (YouTube, Apple, ...)
  keep their markup and are rendered as-is.

  Bandcamp embeds then need one request per release, so releases are resolved one at a time with a
  pause between batches, and the task stops if Bandcamp starts throttling us. Releases already
  resolved are skipped, so running it again picks up where it left off.

  Rejected releases are skipped, and so are releases that aren't hosted on Spotify or Bandcamp
  since there is nothing to resolve for them. Unresolvable releases are logged and left alone.

      mix backfill_release_embeds
      mix backfill_release_embeds 25 500
  """

  @impl Mix.Task
  def run(args) do
    # One off task running next to the live app: don't start the scheduler, it could kick off an
    # import or send the weekly email while this is running
    Application.put_env(:listen_list, :enable_jobs, false)
    {:ok, _} = Application.ensure_all_started(:listen_list)

    batch_size = args |> Enum.at(0) |> maybe_to_integer(@default_batch_size)
    pause_ms = args |> Enum.at(1) |> maybe_to_integer(@default_pause_ms)

    Logger.info("Backfilling release embeds (batch size: #{batch_size}, pause: #{pause_ms}ms)")

    %{migrated: migrated, as_markup: as_markup} =
      migrate_markup(batch_size, 0, %{migrated: 0, as_markup: 0})

    Logger.info(
      "Converted #{migrated} releases from oEmbed markup to a provider and id, " <>
        "#{as_markup} left with their markup"
    )

    %{updated: updated, unresolved: unresolved} =
      backfill(batch_size, pause_ms, 0, %{updated: 0, unresolved: 0})

    Logger.info(
      "Backfill complete: resolved #{updated} embeds, #{unresolved} releases left without one"
    )
  end

  # Older releases have the oEmbed markup Reddit provided, which we can turn into a provider and id
  # without any requests. Providers we don't play ourselves keep their markup.
  defp migrate_markup(batch_size, last_id, totals) do
    case releases_with_markup(last_id, batch_size) do
      [] ->
        totals

      releases ->
        totals =
          Enum.reduce(releases, totals, fn release, totals ->
            case Embed.embed_from_markup(release.embed) do
              %{} = embed -> migrate_release(release, embed, totals)
              nil -> %{totals | as_markup: totals.as_markup + 1}
            end
          end)

        migrate_markup(batch_size, List.last(releases).id, totals)
    end
  end

  defp releases_with_markup(last_id, batch_size) do
    from(r in Release,
      select: %{id: r.id, embed: r.embed},
      where: not is_nil(fragment("?->>'html'", r.embed)),
      where: r.id > ^last_id,
      order_by: [asc: r.id],
      limit: ^batch_size
    )
    |> Repo.all()
  end

  defp migrate_release(%{id: id}, embed, totals) do
    case Releases.update_embed(id, embed) do
      {1, _} ->
        %{totals | migrated: totals.migrated + 1}

      other ->
        Logger.error("Failed to convert the embed for release #{id}: #{inspect(other)}")
        %{totals | as_markup: totals.as_markup + 1}
    end
  end

  defp backfill(batch_size, pause_ms, last_id, totals) do
    case releases_without_embed(last_id, batch_size) do
      [] ->
        totals

      releases ->
        case update_batch(releases, totals) do
          {:ok, totals} ->
            Process.sleep(pause_ms)
            backfill(batch_size, pause_ms, List.last(releases).id, totals)

          {:throttled, status, totals} ->
            Logger.warning(
              "Bandcamp responded with #{status}, stopping so we don't get blocked. " <>
                "Run the task again later to continue."
            )

            totals
        end
    end
  end

  # Only id and url are selected so that a release with data the schema can't load anymore
  # (e.g. an import type that isn't in the enum) doesn't break the backfill.
  defp releases_without_embed(last_id, batch_size) do
    from(r in Release,
      select: %{id: r.id, url: r.url},
      where: is_nil(r.embed),
      where: r.import_status != :rejected,
      where: not is_nil(r.url),
      where: like(r.url, "%open.spotify.com%") or like(r.url, "%bandcamp.com%"),
      where: r.id > ^last_id,
      order_by: [asc: r.id],
      limit: ^batch_size
    )
    |> Repo.all()
  end

  # Releases are resolved one at a time so Bandcamp only ever sees a trickle of requests
  defp update_batch(releases, totals) do
    Enum.reduce_while(releases, {:ok, totals}, fn release, {:ok, totals} ->
      case Embed.resolve_embed(release.url) do
        {:ok, %{} = embed} -> {:cont, {:ok, update_release(release, embed, totals)}}
        {:throttled, status} -> {:halt, {:throttled, status, totals}}
        _ -> {:cont, {:ok, log_unresolved(release, totals)}}
      end
    end)
  end

  defp update_release(%{id: id, url: url}, embed, totals) do
    case Releases.update_embed(id, embed) do
      {1, _} ->
        %{totals | updated: totals.updated + 1}

      other ->
        Logger.error("Failed to update the embed for release #{id} (#{url}): #{inspect(other)}")
        %{totals | unresolved: totals.unresolved + 1}
    end
  end

  defp log_unresolved(%{url: url} = release, totals) do
    Logger.warning("Could not resolve the embed for release #{release.id} (#{url})")
    %{totals | unresolved: totals.unresolved + 1}
  end

  defp maybe_to_integer(nil, default), do: default
  defp maybe_to_integer(string, _default), do: String.to_integer(string)
end
