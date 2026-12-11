defmodule ListenList.Repo.Migrations.IndexReleasesPostCreatedAt do
  use Ecto.Migration

  def change do
    create index(:releases, [:post_created_at])
  end
end
