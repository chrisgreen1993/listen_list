defmodule ListenList.EmailTest do
  use ExUnit.Case, async: true

  alias ListenList.Email

  @release %{
    album: "Blue Rev",
    artist: "Alvvays",
    thumbnail_url: "https://example.com/blue-rev.jpg",
    post_created_at: ~U[2026-12-18 15:00:00Z]
  }

  @recipient %{name: "Chris", email: "chris@example.com", token: "tok-123"}

  describe "weekly_releases/2" do
    test "renders the record shop design with the release details" do
      email = Email.weekly_releases([@recipient], %{releases: [@release]})
      html = email.html_body

      assert html =~ "Blue Rev"
      assert html =~ "Alvvays"
      assert html =~ "Fri, 18 Dec 2026"
      assert html =~ "https://example.com/blue-rev.jpg"
      assert html =~ "%recipient.name%"
      assert html =~ "%recipient.unsubscribe_token%"
      # Record shop palette and type
      assert html =~ "#f2e7cf"
      assert html =~ "#fff9ec"
      assert html =~ "#17130f"
      assert html =~ "#e0562a"
      assert html =~ "Anton"
      refute html =~ "rgb(59, 130, 246)"
    end

    test "omits the artwork when a release has no thumbnail" do
      email =
        Email.weekly_releases([@recipient], %{
          releases: [%{@release | thumbnail_url: nil}]
        })

      assert email.html_body =~ "Blue Rev"
      refute email.html_body =~ "<img"
    end

    test "sets mailgun recipient variables for each recipient" do
      email = Email.weekly_releases([@recipient], %{releases: [@release]})

      assert email.provider_options.recipient_vars == %{
               "chris@example.com" => %{name: "Chris", unsubscribe_token: "tok-123"}
             }
    end
  end
end
