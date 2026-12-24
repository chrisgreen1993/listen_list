defmodule ListenList.Jobs.WeeklyEmailJob do
  alias ListenList.Accounts
  alias ListenList.Accounts.WeeklyEmailToken
  alias ListenList.Email
  alias ListenList.Mailer
  alias ListenList.Releases
  require Logger

  def run do
    recipients =
      Accounts.list_confirmed_weekly_email_users()
      |> Enum.map(fn user ->
        %{
          email: user.email,
          name: user.name || "there",
          token: WeeklyEmailToken.sign_unsubscribe_token(user.id)
        }
      end)

    Logger.info("Sending weekly email to #{length(recipients)} accounts")
    releases = Releases.list_top_releases_for_weekly_email()

    if releases do
      Email.weekly_releases(recipients, releases) |> Mailer.deliver!()

      Logger.info("Weekly email sent")
    else
      Logger.warning("No releases: Cannot send weekly email")
    end
  end
end
