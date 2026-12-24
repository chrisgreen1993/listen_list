defmodule ListenList.Repo.Migrations.MergeSubscribersIntoUsers do
  use Ecto.Migration

  def up do
    alter table(:users) do
      add :name, :string
      add :weekly_emails, :boolean, null: false, default: false
    end

    alter table(:users_tokens) do
      add :pending_name, :string
      add :pending_weekly_emails, :boolean
    end

    execute("""
    INSERT INTO users (email, name, weekly_emails, confirmed_at, inserted_at, updated_at)
    SELECT s.email, s.name, TRUE, s.confirmed_at, s.inserted_at, s.updated_at
    FROM (
      SELECT DISTINCT ON (lower(email))
        email, name, confirmed_at, inserted_at, updated_at, id
      FROM subscribers
      ORDER BY lower(email), confirmed_at DESC NULLS LAST, updated_at DESC NULLS LAST, id DESC
    ) AS s
    ON CONFLICT (email) DO UPDATE SET
      name = COALESCE(users.name, EXCLUDED.name),
      weekly_emails = TRUE,
      confirmed_at = COALESCE(users.confirmed_at, EXCLUDED.confirmed_at),
      updated_at = GREATEST(users.updated_at, EXCLUDED.updated_at)
    """)

    drop table(:subscribers)
  end

  def down do
    alter table(:users_tokens) do
      remove :pending_name
      remove :pending_weekly_emails
    end

    alter table(:users) do
      remove :name
      remove :weekly_emails
    end

    create table(:subscribers) do
      add :name, :string
      add :email, :string
      add :confirmed_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:subscribers, [:email])
  end
end
