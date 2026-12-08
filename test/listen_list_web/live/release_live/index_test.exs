defmodule ListenListWeb.ReleaseLive.IndexTest do
  use ListenListWeb.ConnCase

  test "renders the index page when the current period has no releases", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/")

    assert html =~ "Send me new music"
  end
end
