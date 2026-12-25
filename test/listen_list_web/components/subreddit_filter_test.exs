defmodule ListenListWeb.Components.SubredditFilterTest do
  use ExUnit.Case, async: true

  alias ListenListWeb.Components.SubredditFilter

  test "falls back to all subreddits for malformed params" do
    all = SubredditFilter.all()

    assert SubredditFilter.parse(["hiphopheads"]) == all
    assert SubredditFilter.parse(%{"hiphopheads" => "true"}) == all
  end
end
