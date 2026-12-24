defmodule ListenList.Repo.Migrations.RenameWeeklyEmailOptInAndDropPendingProfileFields do
  use Ecto.Migration

  def change do
    rename table(:users), :weekly_emails, to: :weekly_email_opt_in

    alter table(:users_tokens) do
      remove :pending_name
      remove :pending_weekly_emails
    end
  end
end
