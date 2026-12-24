defmodule ListenList.Repo.Migrations.CreateSavedReleases do
  use Ecto.Migration

  def change do
    create table(:saved_releases) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :release_id, references(:releases, on_delete: :delete_all), null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:saved_releases, [:user_id, :release_id])
    create index(:saved_releases, [:user_id, :inserted_at, :id])
  end
end
