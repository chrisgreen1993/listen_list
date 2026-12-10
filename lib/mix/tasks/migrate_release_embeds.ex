defmodule Mix.Tasks.MigrateReleaseEmbeds do
  import Ecto.Query

  alias ListenList.Reddit.Embed
  alias ListenList.Releases
  alias ListenList.Releases.Release
  alias ListenList.Repo

  use Mix.Task

  require Logger

  @requirements ["app.config"]

  @default_batch_size 50

  @shortdoc "Converts the oEmbed markup Reddit stored into a provider and id"

  @moduledoc """
  Converts the oEmbed markup Reddit stored on releases into the provider and id we play them from.

  Reddit used to include oEmbed markup for Spotify and Bandcamp links, and that markup was stored
  on the release. It contains the player url, so it can be turned into a provider and id without
  any requests. Releases from providers we don't play ourselves (YouTube, Apple, ...) keep their
  markup and are rendered as-is.

  Releases already converted are skipped, so this is safe to run again. It doesn't need the app to
  be restarted, it only writes the embed column, and it makes no requests to Reddit, Spotify or
  Bandcamp.

      mix migrate_release_embeds
      mix migrate_release_embeds 100
  """

  @impl Mix.Task
  def run(args) do
    # One off task running next to the live app: don't start the scheduler, it could kick off an
    # import or send the weekly email while this is running
    Application.put_env(:listen_list, :enable_jobs, false)
    {:ok, _} = Application.ensure_all_started(:listen_list)

    batch_size = args |> Enum.at(0) |> maybe_to_integer(@default_batch_size)

    Logger.info("Converting release embed markup (batch size: #{batch_size})")

    %{converted: converted, as_markup: as_markup} =
      totals =
      migrate(batch_size, 0, %{converted: 0, as_markup: 0})

    Logger.info(
      "Migrated #{converted} releases from oEmbed markup to a provider and id, " <>
        "#{as_markup} left with their markup"
    )

    totals
  end

  defp migrate(batch_size, last_id, totals) do
    case releases_with_markup(last_id, batch_size) do
      [] ->
        totals

      releases ->
        totals =
          Enum.reduce(releases, totals, fn release, totals ->
            case Embed.embed_from_markup(release.embed) do
              %{} = embed -> convert_release(release, embed, totals)
              nil -> %{totals | as_markup: totals.as_markup + 1}
            end
          end)

        migrate(batch_size, List.last(releases).id, totals)
    end
  end

  # Only the columns we need are selected so that a release with data the schema can't load
  # anymore doesn't break the migration.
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

  defp convert_release(%{id: id}, embed, totals) do
    case Releases.update_embed(id, embed) do
      {1, _} ->
        %{totals | converted: totals.converted + 1}

      other ->
        Logger.error("Failed to convert the embed for release #{id}: #{inspect(other)}")
        %{totals | as_markup: totals.as_markup + 1}
    end
  end

  defp maybe_to_integer(nil, default), do: default
  defp maybe_to_integer(string, _default), do: String.to_integer(string)
end
