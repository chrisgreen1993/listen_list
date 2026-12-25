defmodule Mix.Tasks.BackfillReleaseThumbnails do
  import Ecto.Query

  alias ListenList.Reddit.API
  alias ListenList.Reddit.Post
  alias ListenList.Releases.Release
  alias ListenList.Repo

  use Mix.Task

  require Logger

  @requirements ["app.config"]

  @default_batch_size 100

  @shortdoc "Backfills missing release artwork from Reddit post previews"

  @moduledoc """
  Fetches artwork for releases that don't have a thumbnail yet.

  Reddit search results for some subreddits omit thumbnail and preview data, so
  the importer fetches post details for posts missing artwork. This task
  backfills releases imported before that fallback existed (or whose details
  lookup failed at import time).

  Rejected releases are skipped, and releases that still have no artwork are
  logged and left alone. Releases that already have a thumbnail are not touched,
  so running the task again picks up where it left off.

      mix backfill_release_thumbnails
      mix backfill_release_thumbnails 50
  """

  @impl Mix.Task
  def run(args), do: run(args, [])

  def run(args, opts) do
    # One off task running next to the live app: don't start the scheduler, it could kick off an
    # import or send the weekly email while this is running
    Application.put_env(:listen_list, :enable_jobs, false)
    {:ok, _} = Application.ensure_all_started(:listen_list)

    batch_size = args |> Enum.at(0) |> maybe_to_integer(@default_batch_size)

    details_fetcher =
      Keyword.get_lazy(opts, :details_fetcher, fn ->
        access_token = API.fetch_access_token()
        fn ids -> API.fetch_post_details(access_token, ids) end
      end)

    Logger.info("Backfilling release thumbnails (batch size: #{batch_size})")

    %{updated: updated, missing: missing} =
      totals = backfill(batch_size, 0, %{updated: 0, missing: 0}, details_fetcher)

    Logger.info(
      "Thumbnail backfill complete: updated #{updated} releases, #{missing} still missing artwork"
    )

    totals
  end

  defp backfill(batch_size, last_id, totals, details_fetcher) do
    case releases_missing_thumbnail(last_id, batch_size) do
      [] ->
        totals

      releases ->
        details = details_fetcher.(Enum.map(releases, & &1.reddit_id))

        totals =
          Enum.reduce(releases, totals, fn release, totals ->
            url = details |> Map.get(release.reddit_id) |> Post.thumbnail_url()

            if url do
              update_release(release, url, totals)
            else
              Logger.warning(
                "Could not find artwork for release #{release.id} (#{release.reddit_id})"
              )

              %{totals | missing: totals.missing + 1}
            end
          end)

        backfill(batch_size, List.last(releases).id, totals, details_fetcher)
    end
  end

  defp releases_missing_thumbnail(last_id, batch_size) do
    from(r in Release,
      select: %{id: r.id, reddit_id: r.reddit_id},
      where: is_nil(r.thumbnail_url),
      where: r.import_status != :rejected,
      where: not is_nil(r.reddit_id),
      where: r.id > ^last_id,
      order_by: [asc: r.id],
      limit: ^batch_size
    )
    |> Repo.all()
  end

  defp update_release(%{id: id, reddit_id: reddit_id}, url, totals) do
    {updated, _} =
      from(r in Release, where: r.id == ^id and is_nil(r.thumbnail_url))
      |> Repo.update_all(set: [thumbnail_url: url])

    case updated do
      1 ->
        %{totals | updated: totals.updated + 1}

      _ ->
        Logger.error("Failed to update the thumbnail for release #{id} (#{reddit_id})")
        %{totals | missing: totals.missing + 1}
    end
  end

  defp maybe_to_integer(nil, default), do: default
  defp maybe_to_integer(string, _default), do: String.to_integer(string)
end
