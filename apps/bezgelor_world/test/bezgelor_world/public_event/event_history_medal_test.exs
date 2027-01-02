defmodule BezgelorWorld.PublicEvent.EventHistoryMedalTest do
  @moduledoc """
  The history of a finished event (`public_event_participations`, the medals of a character's page) keeps the medal
  each participant was given. An expedition's and a dungeon's medal is the group's: Rage Logic's first event (213) gives
  bronze for finishing, and was kept without one because its share of the work is 10 points.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Zone.PublicEvents

  @member 0x2000_0001

  defp finished(id, definition, result) do
    {e, _} = PublicEvent.new(Data.template(id), definition, 0)
    player = %{guid: @member, character_id: 1, name: "P1", class: 1, path: 0, level: 3}
    {e, _} = PublicEvent.join(e, player, 0)
    {e, out} = PublicEvent.finish(e, result, 1_000)
    {e, for({:reward, _guid, cid, tier, _} <- out, into: %{}, do: {cid, tier})}
  end

  test "an expedition's medal is kept as it was given" do
    {e, given} = finished(213, Definitions.get(213), :success)
    assert given == %{1 => 1}

    assert [%{character_id: 1, tier: 1, result: "success"}] =
             PublicEvents.participations(e, "success", 1_000)
  end

  test "a lost event keeps none" do
    {e, given} = finished(213, Definitions.get(213), :failure)
    assert given == %{}
    assert [%{tier: 0, result: "failure"}] = PublicEvents.participations(e, "failure", 1_000)
  end

  test "who left before the end was given none, and none is kept" do
    {e, _} = PublicEvent.new(Data.template(213), Definitions.get(213), 0)

    e =
      for n <- 1..2, reduce: e do
        e ->
          player = %{
            guid: @member + n,
            character_id: n,
            name: "P#{n}",
            class: 1,
            path: 0,
            level: 3
          }

          e |> PublicEvent.join(player, 0) |> elem(0)
      end

    {e, _} = PublicEvent.leave(e, @member + 2, :left_area)
    {e, out} = PublicEvent.finish(e, :success, 1_000)

    assert for({:reward, _guid, cid, tier, _} <- out, do: {cid, tier}) == [{1, 1}]

    assert %{1 => 1, 2 => 0} ==
             e
             |> PublicEvents.participations("success", 1_000)
             |> Map.new(&{&1.character_id, &1.tier})
  end

  test "an event with medals by the share of the work is kept as before" do
    definition = %{Definitions.get(213) | medal: :contribution, thresholds: [0, 50, 100]}
    {e, given} = finished(213, definition, :success)
    assert given == %{1 => 1}
    assert [%{tier: 1, contribution: 0}] = PublicEvents.participations(e, "success", 1_000)
  end
end
