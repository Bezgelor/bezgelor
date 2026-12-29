defmodule BezgelorWorld.PublicEvent.TakesPartTest do
  @moduledoc """
  The definition key `takes_part: "by_deed"` (the Assault on Kel Voreth): a member who only stands in the event's area is
  neither somebody to wait for nor somebody to pay. The Last Resistance (142) is the template: its first step (773) asks
  for Megatech Contractors.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.Packets.World.ServerPublicEventEnd
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Zone.PublicEvents

  @contractor 31_895
  @other 24_352
  @fighter 0x2000_0001
  @healer 0x2000_0002
  @passer_by 0x2000_0003

  defp event(extra \\ %{"takes_part" => "by_deed"}) do
    %{142 => definition} =
      Definitions.parse(%{
        "events" => [
          Map.merge(
            %{
              "id" => 142,
              "anchor" => [0.0, 0.0, 0.0],
              "radius" => 60,
              "sequence" => [[773], [774], [308]]
            },
            extra
          )
        ]
      })

    {e, _} = PublicEvent.new(Data.template(142), definition, 0)
    {e, _} = PublicEvent.add_unit(e, 1, 773, %{creature_id: @contractor, spawned: true})

    for {guid, id} <- [{@fighter, 1}, {@healer, 2}, {@passer_by, 3}], reduce: e do
      e ->
        player = %{guid: guid, character_id: id, name: "P#{id}", class: 1, path: 0, level: 3}
        elem(PublicEvent.join(e, player, 0), 0)
    end
  end

  defp paid(e, result \\ :success) do
    {_e, out} = PublicEvent.finish(e, result, 1_000)
    Enum.sort(for {:reward, guid, _cid, _tier, _contribution} <- out, do: guid)
  end

  # The tier the end window of each member shows.
  defp medals(e) do
    {_e, out} = PublicEvent.finish(e, :success, 1_000)

    for {:send, guid, %ServerPublicEventEnd{reward_tier: tier}} <- out,
        into: %{},
        do: {guid, tier}
  end

  test "without the key nothing changes" do
    e = event(%{})
    assert PublicEvent.attended?(e)
    assert PublicEvent.took_part?(e, @passer_by)
    refute PublicEvent.took_part?(e, 99)
    assert paid(e) == [@fighter, @healer, @passer_by]
  end

  test "standing there is no deed: nobody is waited for, nobody is paid" do
    e = event()
    refute PublicEvent.attended?(e)
    refute Enum.any?([@fighter, @healer, @passer_by], &PublicEvent.took_part?(e, &1))
    assert paid(e) == []
  end

  test "a hit on a unit the event asks for is one, a hit on anything else is not" do
    e = event()
    refute e |> PublicEvent.fought(@fighter, 2, @other, []) |> PublicEvent.took_part?(@fighter)

    e = PublicEvent.fought(e, @fighter, 1, @contractor, [])
    assert PublicEvent.took_part?(e, @fighter)
    assert PublicEvent.attended?(e)
    assert paid(e) == [@fighter]
    # (a lost event pays nobody)
    assert paid(e, :failure) == []
  end

  test "who fights on when the count is full, or before the step is open, takes part" do
    for status <- [:succeeded, :inactive] do
      e = event()
      e = put_in(e.objectives[773].status, status)

      assert e
             |> PublicEvent.fought(@fighter, 1, @contractor, [])
             |> PublicEvent.took_part?(@fighter)
    end
  end

  test "a deed its script names is one, for a member" do
    e = event()
    assert e |> PublicEvent.deed(@fighter) |> paid() == [@fighter]
    assert e |> PublicEvent.deed(99) |> paid() == []
  end

  test "whoever helps one who takes part takes part; helping a passer-by, or oneself, is nothing" do
    e = event()
    refute e |> PublicEvent.helped(@healer, @passer_by) |> PublicEvent.took_part?(@healer)

    e = PublicEvent.fought(e, @fighter, 1, @contractor, [])
    refute e |> PublicEvent.helped(@passer_by, @passer_by) |> PublicEvent.took_part?(@passer_by)
    assert paid(PublicEvent.helped(e, @healer, @fighter)) == [@fighter, @healer]

    # As the zone passes it on (`Zone.HealThreat`).
    zone =
      PublicEvents.fighter_healed(
        %{public_events: %PublicEvents{events: %{142 => e}}},
        @healer,
        @fighter
      )

    assert paid(PublicEvents.get(zone).events[142]) == [@fighter, @healer]
  end

  test "who began it is waited for, but paid only for a deed; gone, he keeps nothing going" do
    e = PublicEvent.began(event(), @fighter)
    assert PublicEvent.attended?(e)
    assert paid(e) == []

    {e, _} = PublicEvent.leave(e, @fighter, :logout)
    refute PublicEvent.attended?(e)
  end

  test "with a bronze of 0 every doer has it, points or none, and who did nothing sees no medal" do
    e = event(%{"takes_part" => "by_deed", "thresholds" => [0, 50, 100]})

    e =
      e
      |> PublicEvent.fought(@fighter, 1, @contractor, [])
      |> PublicEvent.helped(@healer, @fighter)

    assert medals(e) == %{@fighter => 1, @healer => 1, @passer_by => 0}

    {_e, out} = PublicEvent.finish(e, :success, 1_000)

    assert Enum.sort(for {:reward, guid, _cid, tier, 0} <- out, do: {guid, tier}) == [
             {@fighter, 1},
             {@healer, 1}
           ]

    {ended, _} = PublicEvent.finish(e, :success, 1_000)
    assert PublicEvent.summary(ended, 1_000).medals == %{1 => 1, 2 => 1, 3 => 0}
  end

  test "a kill counts as a deed of the killer" do
    {e, _} = PublicEvent.unit_killed(event(), 1, @contractor, [], @fighter, 0)
    assert paid(e) == [@fighter]
  end
end
