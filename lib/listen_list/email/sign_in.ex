defmodule ListenList.Email.SignIn do
  use MjmlEEx, mjml_template: "sign_in.mjml.eex"
  use ListenListWeb, :html
  import Swoosh.Email

  def create(user, sign_in_url) do
    new()
    |> to(user.email)
    |> from({"Listen List", "notifications@mail.listenlist.app"})
    |> subject("Sign in to Listen List")
    |> html_body(render(user: user, sign_in_url: sign_in_url))
    |> text_body("""
    Sign in to Listen List

    Use this link to sign in or confirm your account:

    #{sign_in_url}

    This link expires in 15 minutes and can only be used once.
    If you didn't request this link, you can ignore this email.
    """)
  end
end
