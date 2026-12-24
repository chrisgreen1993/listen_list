defmodule ListenListWeb.ReleaseLive.SaveTest do
  use ListenListWeb.ConnCase

  import ListenList.AccountsFixtures
  import ListenList.ReleasesFixtures

  alias ListenList.Accounts.Scope
  alias ListenList.Repo
  alias ListenList.SavedReleases
  alias ListenList.SavedReleases.SavedRelease
  alias ListenList.Utils.Time

  @period_start ~D[2020-01-02]
  @period_end ~D[2020-01-09]

  defp period_path(params \\ []) do
    query = Keyword.merge([period: :week, start: @period_start, end: @period_end], params)
    ~p"/releases?#{query}"
  end

  defp create_period_releases(count, opts \\ []) do
    prefix = Keyword.get(opts, :prefix, "save-test")
    score_offset = Keyword.get(opts, :score_offset, 1_000)

    for i <- 1..count do
      release_fixture(%{
        reddit_id: "#{prefix}-#{i}",
        album: Keyword.get(opts, :album, "Album #{i}"),
        artist: Keyword.get(opts, :artist, "Artist #{i}"),
        score: score_offset - i,
        post_created_at: DateTime.new!(@period_start, ~T[12:00:00], "Etc/UTC")
      })
    end
  end

  defp latest_week_end do
    DateTime.utc_now() |> Time.end_of_release_period(:week) |> DateTime.to_date()
  end

  defp week_end(weeks_ago) do
    latest_week_end() |> Timex.shift(weeks: -weeks_ago)
  end

  defp create_index_week(weeks_ago, count) do
    start_date = week_end(weeks_ago) |> Timex.shift(weeks: -1) |> Date.add(1)

    for i <- 1..count do
      release_fixture(%{
        reddit_id: "save-index-#{weeks_ago}-#{i}",
        album: "Week #{weeks_ago} Album #{i}",
        artist: "Week #{weeks_ago} Artist #{i}",
        score: 1_000 - i,
        post_created_at: DateTime.new!(start_date, ~T[12:00:00], "Etc/UTC")
      })
    end
  end

  describe "signed out" do
    test "shows an accessible Save button separate from the details link and carries the release into sign in",
         %{conn: conn} do
      [release] = create_period_releases(1)

      {:ok, view, _html} = live(conn, period_path())

      selector = "#save-card-#{release.id}"

      assert has_element?(
               view,
               ~s|#{selector}[type="button"][aria-pressed="false"][aria-label="Save Album 1 by Artist 1"]|
             )

      assert has_element?(view, "#{selector}.focus-visible\\:outline-accent")
      refute has_element?(view, "a #{selector}")
      refute has_element?(view, "#release-modal-title")

      view |> element(selector) |> render_click()

      assert has_element?(view, "#account-modal-title", "Sign in or sign up")
      assert has_element?(view, ~s|#account_modal_form[action="/users/log-in"][method="post"]|)

      assert has_element?(
               view,
               ~s|#account_modal_form input[name="release_id"][value="#{release.id}"]|
             )

      assert has_element?(view, "#account-modal-pending-release", release.album)
      assert has_element?(view, ~s|#account_modal_email[required]|)
      refute has_element?(view, "#account_modal_name")
      assert Repo.aggregate(SavedRelease, :count) == 0
    end

    test "replaces the release details modal with the account modal when signed out", %{
      conn: conn
    } do
      [release] = create_period_releases(1)
      {:ok, view, _html} = live(conn, period_path())

      view |> element(~s|a[phx-value-id="#{release.id}"]|) |> render_click()
      assert has_element?(view, "#release-modal-title", release.album)

      view |> element("#save-modal-#{release.id}") |> render_click()

      refute has_element?(view, "#release-modal-title")
      assert has_element?(view, "#account-modal-title", "Sign in or sign up")
      assert has_element?(view, "#account-modal-pending-release", release.album)
    end
  end

  describe "signed in" do
    setup %{conn: conn} do
      user = user_fixture()
      %{conn: log_in_user(conn, user), user: user, scope: Scope.for_user(user)}
    end

    test "saves and unsaves from the card with feedback and stable accessible name", %{
      conn: conn,
      user: user
    } do
      [release] = create_period_releases(1)

      {:ok, view, _html} = live(conn, period_path())
      selector = "#save-card-#{release.id}"

      render_click(view, "toggle_save", %{"id" => "#{release.id}"})

      assert Repo.get_by(SavedRelease, user_id: user.id, release_id: release.id)

      assert has_element?(
               view,
               ~s|#{selector}[aria-pressed="true"][aria-label="Save Album 1 by Artist 1"]|
             )

      assert has_element?(view, "#{selector}", "Saved")
      assert render(view) =~ "Saved for later."
      refute has_element?(view, "#release-modal-title")

      render_click(view, "toggle_save", %{"id" => "#{release.id}"})

      refute Repo.get_by(SavedRelease, user_id: user.id, release_id: release.id)

      assert has_element?(
               view,
               ~s|#{selector}[aria-pressed="false"][aria-label="Save Album 1 by Artist 1"]|
             )

      assert has_element?(view, "#{selector}", "Save")
      assert render(view) =~ "Removed from saved releases."
    end

    test "keeps the card, modal, and store in sync", %{conn: conn, user: user} do
      [release] = create_period_releases(1)

      {:ok, view, _html} = live(conn, period_path())

      view |> element(~s|a[phx-value-id="#{release.id}"]|) |> render_click()
      assert has_element?(view, "#release-modal-title", "Album 1")

      modal_save = "#save-modal-#{release.id}"
      card_save = "#save-card-#{release.id}"

      assert has_element?(view, ~s|#{modal_save}[aria-pressed="false"]|)

      render_click(view, "toggle_save", %{"id" => "#{release.id}"})

      assert Repo.get_by(SavedRelease, user_id: user.id, release_id: release.id)
      assert has_element?(view, ~s|#{modal_save}[aria-pressed="true"]|)
      assert has_element?(view, ~s|#{card_save}[aria-pressed="true"]|)

      view |> element(modal_save) |> render_click()

      refute Repo.get_by(SavedRelease, user_id: user.id, release_id: release.id)
      assert has_element?(view, ~s|#{modal_save}[aria-pressed="false"]|)
      assert has_element?(view, ~s|#{card_save}[aria-pressed="false"]|)
    end

    test "populates saved state for cards streamed in by pagination", %{
      conn: conn,
      user: user
    } do
      releases = create_period_releases(70)
      later_release = Enum.at(releases, 65)
      {:ok, :saved} = SavedReleases.save_release(Scope.for_user(user), later_release.id)

      {:ok, view, _html} = live(conn, period_path())
      refute has_element?(view, "#save-card-#{later_release.id}")

      render_click(view, "next_page")

      assert has_element?(
               view,
               ~s|#save-card-#{later_release.id}[aria-pressed="true"]|
             )
    end

    test "updates a card in place after loading another page without resetting the window", %{
      conn: conn,
      user: user
    } do
      releases = create_period_releases(70)
      target = Enum.at(releases, 60)

      {:ok, view, _html} = live(conn, period_path())
      render_click(view, "next_page")

      # Window is pages 2..4. Saving the card from page 2 must reinsert just
      # that card in place and keep the pagination window and cursor intact.
      assert_patch(view, period_path(page: 2))
      render_click(view, "toggle_save", %{"id" => "#{target.id}"})

      assert Repo.get_by(SavedRelease, user_id: user.id, release_id: target.id)
      assert has_element?(view, ~s|#save-card-#{target.id}[aria-pressed="true"]|)

      # Page 1 is still trimmed from the window and a further page load still
      # continues from page 4 rather than rebuilding the stream.
      refute has_element?(view, "#releases-#{Enum.at(releases, 0).id}")
      assert has_element?(view, "#releases-#{Enum.at(releases, 69).id}")
    end

    test "reinserts only the affected period block on the index without resetting the window", %{
      conn: conn,
      user: user,
      scope: scope
    } do
      weeks = for weeks_ago <- 0..19, do: create_index_week(weeks_ago, 5)
      target = weeks |> Enum.at(8) |> List.first()
      {:ok, :saved} = SavedReleases.save_release(scope, target.id)

      {:ok, view, _html} = live(conn, ~p"/")

      refute has_element?(view, "#save-card-#{target.id}")

      # Loading another window streams in the block holding the already-saved
      # release, which must render with its saved state.
      render_click(view, "next_periods")
      assert_patch(view, ~p"/?period=week")
      assert has_element?(view, "#save-card-#{target.id}[aria-pressed=true]")

      assert List.first(weeks |> Enum.at(0)) |> then(&has_element?(view, period_block_for(&1)))
      period_block = period_block_for(target)

      view |> element("#save-card-#{target.id}") |> render_click()

      refute Repo.get_by(SavedRelease, user_id: user.id, release_id: target.id)
      refute_patched(view)
      assert has_element?(view, "#save-card-#{target.id}[aria-pressed=false]")
      assert has_element?(view, period_block)
      assert has_element?(view, period_block_for(List.first(Enum.at(weeks, 5))))

      # The window and cursor are untouched: further loads continue below the
      # current oldest period rather than rebuilding from the newest.
      render_click(view, "next_periods")
      assert has_element?(view, period_block_for(List.first(Enum.at(weeks, 14))))
      assert has_element?(view, period_block_for(List.first(Enum.at(weeks, 0))))

      render_click(view, "next_periods")
      assert_patch(view, ~p"/?period=week&before=#{Date.to_iso8601(week_end(5))}")
      assert has_element?(view, period_block_for(List.first(Enum.at(weeks, 19))))
      refute has_element?(view, period_block_for(List.first(Enum.at(weeks, 0))))
    end

    test "rejects malformed and non-public ids from toggle events without crashing", %{
      conn: conn
    } do
      hidden = release_fixture(%{import_status: :rejected})
      {:ok, view, _html} = live(conn, period_path())

      render_click(view, "toggle_save", %{"id" => "not-an-id"})
      assert render(view) =~ "That release isn&#39;t available anymore."

      render_click(view, "toggle_save", %{"id" => "#{hidden.id}"})
      assert render(view) =~ "That release isn&#39;t available anymore."
      assert Repo.aggregate(SavedRelease, :count) == 0
    end
  end

  defp period_block_for(release) do
    date =
      release.post_created_at
      |> Time.end_of_release_period(:week)
      |> DateTime.to_date()
      |> Date.to_iso8601()

    "#releases-#{date}"
  end
end
