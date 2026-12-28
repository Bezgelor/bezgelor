defmodule BezgelorWorld.PublicEvent.RetryTest do
  @moduledoc """
  The definition key `retry`: an objective whose failure time runs out stays active, with nothing counted and its clock
  started again. Jailbreak (425) is the template: 1758 "Overload the Chua Warblimp's Balance Stabilizers", four within 11 s.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @overload 1758

  defp event(extra) do
    definition =
      %{
        "events" => [
          Map.merge(
            %{
              "id" => 425,
              "anchor" => [0.0, 0.0, 0.0],
              "radius" => 60,
              "sequence" => [[208]],
              "may_fail" => [@overload]
            },
            extra
          )
        ]
      }
      |> Definitions.parse()
      |> Map.get(425)

    {e, _} = PublicEvent.new(Data.template(425), definition, 0)
    {e, _} = PublicEvent.activate(e, @overload, 0)
    e
  end

  defp transitions(out), do: for({:transition, t} <- out, do: t)

  test "without the key the objective fails when its time is up" do
    {e, out} = PublicEvent.tick(event(%{}), 11_000)
    assert e.objectives[@overload].status == :failed
    assert {:objective, @overload, :failed, 0} in transitions(out)
  end

  test "with it the clock starts again and what was counted is gone; scripts hear of it" do
    {e, _} = PublicEvent.advance(event(%{"retry" => [@overload]}), @overload, 2, 5_000)
    assert %{status: :active, count: 2} = e.objectives[@overload]

    {e, out} = PublicEvent.tick(e, 10_999)
    assert e.objectives[@overload].count == 2
    refute Enum.any?(transitions(out), &match?({:objective, @overload, _, _}, &1))

    {e, out} = PublicEvent.tick(e, 11_000)
    assert %{status: :active, count: 0, activated_at: 11_000} = e.objectives[@overload]
    assert {:objective, @overload, :retry, 2} in transitions(out)
    assert Enum.any?(out, &match?({:members, %World.ServerPublicEventObjectiveUpdate{}}, &1))

    # the next try has the whole time, and one in which nothing was counted is no news to a script
    {e, out} = PublicEvent.tick(e, 21_999)
    assert e.objectives[@overload].activated_at == 11_000
    assert transitions(out) == []
    {e, out} = PublicEvent.tick(e, 22_000)
    assert e.objectives[@overload].activated_at == 22_000
    assert transitions(out) == []

    {e, _} = PublicEvent.advance(e, @overload, 4, 23_000)
    assert e.objectives[@overload].status == :succeeded
  end
end
