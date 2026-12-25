defmodule ListenList.Jobs.WeeklyEmailJobTest do
  use ListenList.DataCase, async: false

  import ListenList.AccountsFixtures
  import ListenList.ReleasesFixtures

  alias ListenList.Accounts
  alias ListenList.Jobs.WeeklyEmailJob
  alias ListenList.Repo
  alias ListenList.Utils.Time

  test "sends only to confirmed opted-in accounts with unsubscribe tokens" do
    included = user_fixture(%{name: "Ada Listener", weekly_email_opt_in: true})
    excluded = user_fixture(%{name: "No Weekly", weekly_email_opt_in: false})

    _unconfirmed =
      unconfirmed_user_fixture(%{email: "unconfirmed-weekly@example.com"})
      |> Ecto.Changeset.change(name: "Unconfirmed", weekly_email_opt_in: true)
      |> Repo.update!()

    week_start =
      DateTime.utc_now()
      |> Time.end_of_release_period(:week)
      |> Timex.shift(weeks: -1)
      |> Timex.shift(hours: 1)

    for i <- 1..4 do
      release_fixture(%{
        reddit_id: "weekly-job-#{i}",
        artist: "Weekly Artist #{i}",
        album: "Weekly Album #{i}",
        score: 100 - i,
        post_created_at: week_start
      })
    end

    WeeklyEmailJob.run()
    email = wait_for_weekly_email()

    recipients = Enum.map(email.to, fn {_name, address} -> address end)
    assert recipients == [included.email]
    refute excluded.email in recipients

    vars = email.provider_options[:recipient_vars]
    assert %{name: "Ada Listener", unsubscribe_token: token} = vars[included.email]

    assert {:ok, unsubscribed} = Accounts.unsubscribe_weekly_email_by_token(token)
    refute unsubscribed.weekly_email_opt_in
  end

  defp wait_for_weekly_email do
    receive do
      {:email, %{subject: "This week's best new music! | Listen List"} = email} ->
        email

      {:email, _other} ->
        wait_for_weekly_email()
    after
      500 -> flunk("expected a weekly email")
    end
  end
end
