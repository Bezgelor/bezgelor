defmodule BezgelorWorld.PublicEvent.SameClockTest do
  @moduledoc """
  The definition key `same_clock`: an objective whose time runs from the moment another one became active. All Aboard (432) is the
  template: 190 "Plant Explosives inside the Transport" and then 1887 "Wait for Ayita Sinnatus to spring the trap", 180 s each.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  defp planted_after(ms, extra) do
    event = Map.merge(%{"id" => 432, "anchor" => [0.0, 0.0, 0.0], "radius" => 60, "sequence" => [[190], [1887], [2165]], "counts" => %{"190" => 1}}, extra)
    {e, _} = PublicEvent.new(Data.template(432), Definitions.parse(%{"events" => [event]})[432], 0)
    {e, _} = PublicEvent.advance(e, 190, 1, ms)
    assert e.objectives[190].status == :succeeded and e.objectives[1887].status == :active
    e
  end

  test "without the key the second wait has its whole time" do
    {e, _} = PublicEvent.tick(planted_after(150_000, %{}), 180_000)
    assert e.objectives[1887].status == :active
  end

  test "with it both end together, and the client is told the time that has passed" do
    e = planted_after(150_000, %{"same_clock" => %{"1887" => 190}})
    assert PublicEvent.objective_view(e, e.objectives[1887], 150_000).elapsed_ms == 150_000
    {e, _} = PublicEvent.tick(e, 179_999)
    assert e.objectives[1887].status == :active
    {e, _} = PublicEvent.tick(e, 180_000)
    assert e.objectives[1887].status == :succeeded
  end
end
