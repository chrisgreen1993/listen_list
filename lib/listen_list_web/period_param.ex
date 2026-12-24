defmodule ListenListWeb.PeriodParam do
  @moduledoc """
  Parses the public `period` query parameter into a known period atom without
  creating atoms from user input.
  """

  @periods %{"week" => :week, "month" => :month, "year" => :year}

  @doc "Parses a period param, returning `:error` for unknown values."
  def parse(period) when is_binary(period) do
    case Map.fetch(@periods, period) do
      {:ok, period} -> {:ok, period}
      :error -> :error
    end
  end

  def parse(_), do: :error

  @doc "Parses a period param, falling back to `:week` for unknown values."
  def parse_or_default(period, default \\ :week) do
    case parse(period) do
      {:ok, period} -> period
      :error -> default
    end
  end
end
