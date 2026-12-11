defmodule ListenList.Utils.Time do
  # We start the week on Thursday as most music is released on Fridays
  @release_day :thursday

  def end_of_release_period(date_time, period) do
    case period do
      :week -> Timex.beginning_of_week(date_time, @release_day)
      :month -> Timex.beginning_of_month(date_time)
      :year -> Timex.beginning_of_year(date_time)
    end
    |> Timex.shift([{String.to_atom("#{period}s"), 1}])
  end

  # Formats a date-like value as an ISO date, which is what the release URLs
  # and the pagination cursor params use.
  def iso_date(%Date{} = date), do: Date.to_iso8601(date)

  def iso_date(%DateTime{} = date_time),
    do: date_time |> DateTime.to_date() |> Date.to_iso8601()

  def iso_date(%NaiveDateTime{} = naive_date_time),
    do: naive_date_time |> NaiveDateTime.to_date() |> Date.to_iso8601()

  # The shift unit for a period, for date arithmetic like
  # `Timex.shift(date, [{period_unit(:week), -5}])`.
  def period_unit(period), do: String.to_atom("#{period}s")

  # Generate a list of past intervals for a period (:week, :month, :year)
  # starting from the given start_date_time.
  def past_intervals_for_period(start_date_time, period, num_periods) do
    shift_unit = String.to_atom("#{period}s")

    Enum.map(0..(num_periods - 1), fn i ->
      end_date = Timex.shift(start_date_time, [{shift_unit, -i}])

      start_date = Timex.shift(end_date, [{shift_unit, -1}])
      %{start_date: start_date, end_date: end_date}
    end)
  end
end
