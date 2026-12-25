defmodule ListenList.Repo.Migrations.AddSubredditToReleases do
  use Ecto.Migration

  def up do
    alter table(:releases) do
      add :subreddit, :string
    end
  end

  def down do
    alter table(:releases) do
      remove :subreddit
    end
  end
end
