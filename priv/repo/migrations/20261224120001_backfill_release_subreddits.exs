defmodule ListenList.Repo.Migrations.BackfillReleaseSubreddits do
  use Ecto.Migration

  # Keep this separate from the ALTER TABLE migration so the short table lock
  # isn't held while the data backfill runs.
  @disable_ddl_transaction true

  def up do
    execute """
    UPDATE releases
    SET subreddit = COALESCE(
      post_raw->>'subreddit',
      substring(post_url from '/r/([^/]+)/')
    )
    WHERE subreddit IS NULL
      AND COALESCE(
        post_raw->>'subreddit',
        substring(post_url from '/r/([^/]+)/')
      ) IS NOT NULL
    """
  end

  def down do
    :ok
  end
end
