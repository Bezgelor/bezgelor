defmodule BezgelorWorld.Quest.NaturesNightlightTest do
  @moduledoc """
  "Nature's Nightlight" (6680, Celestion; GitHub #1451, report 1275): "Collect Fireflies by jumping through
  them" (QuestObjective 10491, count 6) was full as soon as the player reached the area. The step has no
  `data` and no TargetGroup, so it was read as a place, and the first movement inside a marker filled the count.

  In two recordings each swarm of Fireflies (Creature2 30974) the player jumps through counts one,
  gives the 15 s buff of Firefly Flourish (Spell4 35740) and goes (docs/design/designed-values.md,
  "Speed pads").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, PrimalLifeEnergy}
  alias BezgelorWorld.Zone.SpeedPads

  # Celestion is in world 51 (Alizar): its zone loads thousands of spawns.
  @moduletag timeout: 240_000

  @world 51
  @quest 6680
  @objective 10_491
  @fireflies 30_974
  @flourish 35_740
  # Two swarms, each inside one of the step's markers.
  @swarm {819.7559, -905.7407, -2660.461}
  @other {843.8914, -950.7413, -2473.031}
  @jump_height 129
  # Summon spells: the hoverboard Flux (in Spell4Group 638) and the ground mount Equivar.
  @flux 38_544
  @equivar 2823
  # "Chasing Fireflies" and the zone it is played in (its `worldZoneIdRestriction`), Thistlewood Thicket.
  @challenge 493
  @thicket 1557

  describe "the step" do
    test "is its unit's, not a place's" do
      refute ObjectiveRules.location_objective?(objective())
    end

    test "is the only quest step the rule takes from the places" do
      changed =
        for quest <- BezgelorData.Store.list(:quests),
            {:ok, info} <- [Info.get(quest.id)],
            o <- info.objectives,
            o.type == 5 and o.data == 0 and Map.get(o, :target_group, 0) == 0,
            Map.get(o, :locations, []) != [],
            ObjectiveRules.pass_through_text?(o.id),
            not ObjectiveRules.location_objective?(o),
            # (Sylvan Test of Heart 7025 has rules of its own and was no place before.)
            not PrimalLifeEnergy.objective?(o.id),
            do: {quest.id, o.id}

      assert Enum.uniq(changed) == [{@quest, @objective}]
    end

    test "counts a swarm of Fireflies, an on-foot pad that casts Firefly Flourish at it" do
      assert ObjectiveRules.matches?(objective(), {:activate, @fireflies}, [])

      assert %{spell4_id: @flourish, on_foot: true, activates: true, targets_unit: true} =
               SpeedPads.record(@fireflies)
    end
  end

  describe "in the zone" do
    setup do
      id = 74_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: @world,
          instance_id: 840_000 + System.unique_integer([:positive]),
          load_timeout: 180_000
        )

      accept(id)
      {:ok, id: id, zone: zone}
    end

    test "moving about the area counts nothing", %{id: id, zone: zone} do
      {x, y, z} = @swarm
      guid = enter(zone, connection(), id: id, position: {x + 12.0, y, z}, character: [level: 6])

      for step <- 1..8,
          do: Instance.player_moved(zone, guid, {x + 12.0 + step, y, z + step}, nil)

      _ = Instance.spell_state(zone, guid)
      assert progress(id) == 0
      refute has?(zone, guid, @flourish)
    end

    test "each swarm jumped through counts one, gives the buff and goes", %{id: id, zone: zone} do
      guid = enter(zone, connection(), id: id, position: beside(@swarm), character: [level: 6])
      assert [_] = swarms(zone, @swarm)
      jump_through(zone, guid, @swarm)

      assert eventually(fn -> progress(id) == 1 end, 5_000), "not counted: #{progress(id)}"

      assert eventually(fn -> has?(zone, guid, @flourish) end, 4_000),
             "no Firefly Flourish: #{inspect(auras(zone, guid))}"

      assert eventually(fn -> jump_height() == 2.5 * 6.0 end, 5_000), "no JumpHeight x6 sent"

      assert eventually(fn -> swarms(zone, @swarm) == [] end, 4_000), "the swarm stays"

      # The place it stood in counts nothing more; the next swarm does.
      jump_through(zone, guid, @swarm)
      _ = Instance.spell_state(zone, guid)
      assert progress(id) == 1

      Instance.player_moved(zone, guid, beside(@other), nil)
      jump_through(zone, guid, @other)
      assert eventually(fn -> progress(id) == 2 end, 5_000), "not counted: #{progress(id)}"
    end

    # The buff and the Disembark row of the spell ask for a player on no hoverboard (prerequisite 38811).
    test "a hoverboard rider keeps the board and gets no buff; the swarm counts", %{id: id, zone: zone} do
      guid = ride_through(zone, id, @flux)
      assert eventually(fn -> progress(id) == 1 end, 5_000), "not counted: #{progress(id)}"
      assert eventually(fn -> swarms(zone, @swarm) == [] end, 4_000), "the swarm stays"
      assert riding?(zone, guid)
      refute has?(zone, guid, @flourish)
    end

    test "a ground mount is lost and its rider gets the buff", %{id: id, zone: zone} do
      guid = ride_through(zone, id, @equivar)
      assert eventually(fn -> progress(id) == 1 end, 5_000), "not counted: #{progress(id)}"
      assert eventually(fn -> has?(zone, guid, @flourish) end, 4_000)
      assert eventually(fn -> not riding?(zone, guid) end, 4_000), "still mounted"
    end
  end

  describe "Chasing Fireflies (493)" do
    test "counts a swarm, and the first one starts it" do
      assert %{labelled: [@fireflies], tiers: [6 | _]} = Challenge.info(@challenge)
    end

    test "starts at 1 with the first swarm the player jumps through" do
      zone =
        start_zone(
          world_id: @world,
          instance_id: 840_000 + System.unique_integer([:positive]),
          load_timeout: 180_000
        )

      id = 74_000 + System.unique_integer([:positive])

      guid =
        enter(zone, connection(),
          id: id,
          position: beside(@swarm),
          character: [level: 6, world_zone_id: @thicket]
        )

      activity(zone, {:challenge, guid, :unlock, @challenge, 0})
      assert counted(zone, guid) == :none
      jump_through(zone, guid, @swarm)

      assert eventually(fn -> counted(zone, guid) == 1 end, 5_000),
             "not started: #{inspect(counted(zone, guid))}"
    end
  end

  # -- helpers --------------------------------------------------------------------------------

  defp objective do
    {:ok, info} = Info.get(@quest)
    Enum.find(info.objectives, &(&1.id == @objective))
  end

  defp beside({x, y, z}), do: {x - 6.0, y, z}

  defp jump_through(zone, guid, {x, y, z}) do
    Instance.player_moved(zone, guid, {x - 6.0, y, z}, nil)
    Instance.player_moved(zone, guid, {x + 6.0, y + 0.5, z}, nil)
  end

  defp ride_through(zone, id, summon) do
    guid = enter(zone, connection(), id: id, position: beside(@swarm), character: [level: 10])
    Instance.cast_spell(zone, guid, %{spell4_id: summon})
    assert eventually(fn -> riding?(zone, guid) end, 8_000), "not mounted by #{summon}"
    jump_through(zone, guid, @swarm)
    guid
  end

  defp riding?({world, instance}, guid) do
    state = :sys.get_state(Instance.via_tuple(world, instance))
    match?(%{mount: %{}}, state.player_info[guid])
  end

  defp swarms(zone, position) do
    for c <- creatures_of(zone, @fireflies, position, 2.0),
        not Map.get(c, :despawned, false),
        do: c
  end

  defp counted(zone, guid) do
    case activity(zone, {:player_challenges, guid}) do
      %{challenges: %{active: %{@challenge => %{count: n}}}} -> n
      _ -> :none
    end
  end

  defp accept(id),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [0],
        reset: nil
      })

  defp progress(id) do
    %{objectives: [count | _]} = Enum.find(MemoryStore.load(id), &(&1.id == @quest))
    count
  end

  # The JumpHeight of the packets that came since the last call.
  defp jump_height, do: property_values(collect_packets(50))[@jump_height]

  defp auras(zone, guid), do: Instance.spell_state(zone, guid)[:auras] || []
  defp has?(zone, guid, spell), do: Enum.any?(auras(zone, guid), &(&1.spell4_id == spell))

  # The last value sent for each property: unit uint32, count 8 bits, then property 8 bits,
  # base float32, value float32.
  defp property_values(packets) do
    for {:server_entity_properties_update, packet} <- packets,
        <<_unit::little-32, count, rest::binary>> = packet,
        {property, value} <- properties(count, rest),
        into: %{},
        do: {property, value}
  end

  defp properties(0, _rest), do: []

  defp properties(
         count,
         <<property, _base::little-float-32, value::little-float-32, rest::binary>>
       ),
       do: [{property, value} | properties(count - 1, rest)]

  defp properties(_count, _rest), do: []
end
