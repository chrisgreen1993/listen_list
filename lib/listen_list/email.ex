defmodule ListenList.Email do
  defdelegate weekly_releases(recipients, releases),
    to: ListenList.Email.WeeklyReleases,
    as: :create

  defdelegate sign_in(user, sign_in_url),
    to: ListenList.Email.SignIn,
    as: :create
end
