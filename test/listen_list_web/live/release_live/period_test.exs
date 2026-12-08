defmodule ListenListWeb.ReleaseLive.PeriodTest do
  use ListenListWeb.ConnCase

  test "renders a period with no releases", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/releases?period=month&start=1990-01-01&end=1990-02-01")

    assert html =~ "Top releases"
  end
end
