defmodule ListenList.Accounts.UserNotifier do
  alias ListenList.Email
  alias ListenList.Mailer
  alias ListenList.Accounts.User

  defp deliver(email) do
    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end

  @doc """
  Delivers sign-in / account confirmation instructions using the app's Swoosh mailer.
  """
  def deliver_login_instructions(%User{} = user, url) do
    deliver(Email.sign_in(user, url))
  end
end
