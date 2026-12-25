defmodule ListenList.Repo.Migrations.AddSubredditIndexToReleases do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    execute "CREATE INDEX CONCURRENTLY IF NOT EXISTS releases_subreddit_index ON releases (subreddit)"
  end

  def down do
    execute "DROP INDEX CONCURRENTLY IF EXISTS releases_subreddit_index"
  end
end
