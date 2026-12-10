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
  Resolves and stores the embed for every release that doesn't have one.

  Reddit stopped providing oEmbed data for Spotify and Bandcamp links in June 2025, so releases
  imported since then have no embed. Embeds are now resolved from the release url.

  Bandcamp embeds need one request per release, so rows are processed in batches with a pause in
  between, and rejected releases are skipped. Unresolvable releases are logged and left alone, so
  this task is safe to run again.

      mix backfill_release_embeds
      mix backfill_release_embeds 25 500
  """

  @impl Mix.Task
  def run(args) do
    {:ok, _} = Application.ensure_all_started(:listen_list)

    batch_size = args |> Enum.at(0) |> maybe_to_integer(@default_batch_size)
    pause_ms = args |> Enum.at(1) |> maybe_to_integer(@default_pause_ms)

    Logger.info("Backfilling release embeds (batch size: #{batch_size}, pause: #{pause_ms}ms)")

    %{updated: updated, unresolved: unresolved} =
      backfill(batch_size, pause_ms, 0, %{
        updated: 0,
        unresolved: 0
      })

    Logger.info(
      "Backfill complete: resolved #{updated} embeds, #{unresolved} releases left without one"
    )
  end

  defp backfill(batch_size, pause_ms, last_id, totals) do
    case releases_without_embed(last_id, batch_size) do
      [] ->
        totals

      releases ->
        totals = update_batch(releases, totals)
        Process.sleep(pause_ms)
        backfill(batch_size, pause_ms, List.last(releases).id, totals)
    end
  end

  defp releases_without_embed(last_id, batch_size) do
    from(r in Release,
      where: is_nil(r.embed),
      where: r.import_status != :rejected,
      where: not is_nil(r.url),
      where: r.id > ^last_id,
      order_by: [asc: r.id],
      limit: ^batch_size
    )
    |> Repo.all()
  end

  defp update_batch(releases, totals) do
    # attach_embeds/1 returns copies of the releases with the embed added. We write the embed
    # through the original struct so the changeset sees it as a change - Ecto skips fields whose
    # value already matches the struct it is casting from.
    releases
    |> Enum.zip(Embed.attach_embeds(releases))
    |> Enum.reduce(totals, fn {release, resolved}, totals ->
      update_release(release, Map.get(resolved, :embed), totals)
    end)
  end

  defp update_release(%Release{} = release, %{} = embed, totals) do
    case Releases.update_release(release, %{embed: embed}) do
      {:ok, _release} ->
        %{totals | updated: totals.updated + 1}

      {:error, changeset} ->
        Logger.error(
          "Failed to update the embed for release #{release.id} (#{release.url}): " <>
            inspect(changeset.errors)
        )

        %{totals | unresolved: totals.unresolved + 1}
    end
  end

  defp update_release(%Release{} = release, _embed, totals) do
    Logger.warning("Could not resolve the embed for release #{release.id} (#{release.url})")
    %{totals | unresolved: totals.unresolved + 1}
  end

  defp maybe_to_integer(nil, default), do: default
  defp maybe_to_integer(string, _default), do: String.to_integer(string)
end
