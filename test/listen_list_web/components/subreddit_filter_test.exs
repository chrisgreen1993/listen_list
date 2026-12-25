defmodule ListenListWeb.Components.SubredditFilterTest do
  use ExUnit.Case, async: true

  alias ListenListWeb.Components.SubredditFilter

  test "falls back to all subreddits for malformed params" do
    all = SubredditFilter.all()

    assert SubredditFilter.parse(["hiphopheads"]) == all
    assert SubredditFilter.parse(%{"hiphopheads" => "true"}) == all
    assert SubredditFilter.parse("none") == all
    assert SubredditFilter.parse("unknown") == all
    assert SubredditFilter.to_param([]) == nil
  end

  test "keeps at least one subreddit selected" do
    assert SubredditFilter.toggle(["indieheads"], "indieheads") == ["indieheads"]
    assert SubredditFilter.toggle(["indieheads", "popheads"], "popheads") == ["indieheads"]
    assert SubredditFilter.toggle([], "popheads") == ["popheads"]
  end
end
