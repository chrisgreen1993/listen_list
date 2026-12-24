defmodule ListenList.SavedReleases.SavedRelease do
  use Ecto.Schema
  import Ecto.Changeset

  schema "saved_releases" do
    belongs_to :user, ListenList.Accounts.User
    belongs_to :release, ListenList.Releases.Release

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  def changeset(saved_release, attrs) do
    saved_release
    |> cast(attrs, [:user_id, :release_id])
    |> validate_required([:user_id, :release_id])
    |> unique_constraint([:user_id, :release_id])
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:release_id)
  end
end
