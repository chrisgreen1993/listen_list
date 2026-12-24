defmodule ListenList.Accounts.WeeklyEmailToken do
  @moduledoc """
  Stateless unsubscribe tokens embedded in weekly release emails.
  """
  alias Phoenix.Token

  @namespace "user.weekly_email"

  def sign_unsubscribe_token(id) do
    Token.sign(ListenListWeb.Endpoint, "#{@namespace}.unsubscribe", id)
  end

  def verify_unsubscribe_token(token) do
    # No expiration so a listener can always opt out from any email.
    Token.verify(ListenListWeb.Endpoint, "#{@namespace}.unsubscribe", token, max_age: :infinity)
  end
end
