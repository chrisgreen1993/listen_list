defmodule ListenList.Repo.Migrations.AddSubredditToReleases do
  use Ecto.Migration

  def up do
    alter table(:releases) do
      add :subreddit, :string
    end

    execute """
    UPDATE releases
    SET subreddit = COALESCE(
      post_raw->>'subreddit',
      substring(post_url from '/r/([^/]+)/')
    )
    WHERE subreddit IS NULL
    """

    create index(:releases, [:subreddit])
  end

  def down do
    drop index(:releases, [:subreddit])

    alter table(:releases) do
      remove :subreddit
    end
  end
end
