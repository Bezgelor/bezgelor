defmodule BezgelorWorld.Challenges.QuestAbilityChallengesTest.Field do
  @moduledoc false
  use BezgelorWorld.Script

  # The units the binding names, where it says.
  @impl true
  def on_add_to_map(%{type: :player}, ctx), do: for({id, at} <- args(ctx), do: {:spawn, id, at})
  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Challenges.QuestAbilityChallengesTest do
  @moduledoc """
  Ability challenges whose ability is a quest step's as well (GitHub #2422, reports 2902 and 3998):

    * Breakneck Bouncing (701, Thermock Hold): the Knockout Punch (Spell4 29093) of Last Man Standing (5026);
    * Reverse Engineering (545, Whitevale): the Reverter (31748) of quest 5825;
    * Cooling Down (154, Tempest Refuge): the Fire Extinguisher (26731) of Fire Brigade (4757).

  The challenge tracker has a button of its own for the ability, and a recording of the live game shows 701 played without
  the quest (https://www.youtube.com/watch?v=q0332-JFCUM) and after the quest's tenth punch
  (https://www.youtube.com/watch?v=dW2jEQ4te-E&t=1614). The ability was refused unless the quest's step was open.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Quest.{MemoryStore, ZoneAbilities}

  @moduletag timeout: 120_000

  @bouncing 701
  @quest 5026
  @punch 29_093
  @hooligan 20_444
  @other_hooligan 20_445
  @patron 20_054

  @reverse 545
  @reverter 31_748
  @augmentor 25_997

  @cooling 154
  @extinguisher 26_731

  # SpellCastResult SpellPrerequisites, as the client's own refusals of a target.
  @prerequisites 0x11
  # (the punch's cooldown is 4 s)
  @cooldown_ms 4_200

  # Round a player at the origin: three Bar Hooligans, one of them out of reach, and a Drunk Patron.
  @bar [
    {@hooligan, {2.0, 0.0, 0.0}},
    {@other_hooligan, {-2.0, 0.0, 0.0}},
    {@hooligan, {12.0, 0.0, 0.0}},
    {@patron, {0.0, 0.0, 2.0}}
  ]

  setup context do
    # (the augmentor attacks the player: he is there only where a test asks for him)
    units = Map.get(context, :units, @bar)
    {:ok, zone: start_zone(scripts: [{:map, :all, __MODULE__.Field, units}])}
  end

  test "the three are the ability challenges with a quest step's ability, beside the horn's own rule (480)" do
    shared =
      for %{id: id} <- BezgelorData.Store.list(:challenges),
          spell = Challenge.ability_spell(id),
          ZoneAbilities.objectives_of(spell) != [],
          do: {id, spell}

    assert Enum.sort(shared) ==
             [
               {@cooling, @extinguisher},
               {480, 34_573},
               {@reverse, @reverter},
               {@bouncing, @punch}
             ]
  end

  describe "without the quest" do
    test "Breakneck Bouncing counts a punch at each Bar Hooligan", %{zone: zone} do
      guid = join(zone, @bouncing)
      cast(zone, guid, @punch, near(zone, @hooligan), 1)
      assert eventually(fn -> count(zone, guid, @bouncing) == 1 end, 3_000), refusal()
      Process.sleep(@cooldown_ms)
      cast(zone, guid, @punch, near(zone, @other_hooligan), 2)
      assert eventually(fn -> count(zone, guid, @bouncing) == 2 end, 3_000), refusal()
    end

    @tag units: [{@augmentor, {0.0, 0.0, -4.0}}]
    test "Reverse Engineering counts the Reverter used on a Reprogrammed Augmentor", %{zone: zone} do
      guid = join(zone, @reverse)
      cast(zone, guid, @reverter, near(zone, @augmentor), 1)
      assert eventually(fn -> count(zone, guid, @reverse) == 1 end, 5_000), refusal()
    end

    test "Cooling Down counts the Fire Extinguisher, which is aimed at no unit", %{zone: zone} do
      guid = join(zone, @cooling)
      cast(zone, guid, @extinguisher, 0, 1)
      assert eventually(fn -> count(zone, guid, @cooling) == 1 end, 5_000), refusal()
    end
  end

  describe "with the quest" do
    test "one punch counts for both, and the challenge goes on after the quest's last", %{
      zone: zone
    } do
      id = with_quest(8)
      guid = join(zone, @bouncing, id: id)

      cast(zone, guid, @punch, near(zone, @hooligan), 1)

      assert eventually(fn -> {punched(id), count(zone, guid, @bouncing)} == {9, 1} end, 3_000),
             refusal()

      Process.sleep(@cooldown_ms)
      cast(zone, guid, @punch, near(zone, @other_hooligan), 2)

      assert eventually(fn -> {punched(id), count(zone, guid, @bouncing)} == {10, 2} end, 3_000),
             refusal()

      Process.sleep(@cooldown_ms)

      far =
        Enum.max_by(creatures_of(zone, @hooligan, {0.0, 0.0, 0.0}), &elem(&1.entity.position, 0))

      Instance.player_moved(zone, guid, {11.0, 0.0, 0.0}, nil)
      cast(zone, guid, @punch, far.entity.guid, 3)
      assert eventually(fn -> count(zone, guid, @bouncing) == 3 end, 3_000), refusal()
      assert punched(id) == 10
    end

    test "alone, without the challenge, the punch counts for the quest", %{zone: zone} do
      id = with_quest(8)
      guid = join(zone, nil, id: id)
      cast(zone, guid, @punch, near(zone, @hooligan), 1)
      assert @punch in started(collect_packets_for(800))
      assert eventually(fn -> punched(id) == 9 end, 3_000), refusal()
    end
  end

  describe "stays refused" do
    @tag units: [{@hooligan, {2.0, 0.0, 0.0}}, {@augmentor, {0.0, 0.0, -4.0}}]
    test "without the quest and without the challenge", %{zone: zone} do
      guid = join(zone, nil)

      for {spell, target} <- [
            {@punch, near(zone, @hooligan)},
            {@reverter, near(zone, @augmentor)},
            {@extinguisher, 0}
          ] do
        refute_cast(zone, guid, spell, target)
      end
    end

    test "at a unit the challenge does not count, and at none", %{zone: zone} do
      guid = join(zone, @bouncing)

      for {target, cast_id} <- [{near(zone, @patron), 1}, {guid, 2}, {0, 3}] do
        collect_packets(100)
        cast(zone, guid, @punch, target, cast_id)
        packets = collect_packets_for(800)
        assert {cast_id, @punch, @prerequisites} in cast_results(packets)
        refute @punch in started(packets)
      end

      assert count(zone, guid, @bouncing) == 0
    end

    test "at a hooligan out of the ability's reach, for the challenge as for the quest", %{
      zone: zone
    } do
      assert ZoneAbilities.radius(@punch) == 5.0

      for {challenge, id} <- [{@bouncing, new_id()}, {nil, with_quest(8)}] do
        guid = join(zone, challenge, id: id)
        near(zone, @hooligan)

        far =
          Enum.max_by(
            creatures_of(zone, @hooligan, {0.0, 0.0, 0.0}),
            &elem(&1.entity.position, 0)
          )

        # (the nearer hooligans are far as well)
        Instance.player_moved(zone, guid, {18.0, 0.0, 0.0}, nil)
        collect_packets(100)
        cast(zone, guid, @punch, far.entity.guid, 1)
        packets = collect_packets_for(800)

        assert [{1, @punch, @prerequisites}] = cast_results(packets),
               "challenge #{inspect(challenge)}"

        refute @punch in started(packets)
        Instance.remove_entity(zone, guid)
      end
    end

    test "during its cooldown", %{zone: zone} do
      guid = join(zone, @bouncing)
      cast(zone, guid, @punch, near(zone, @hooligan), 1)
      assert eventually(fn -> count(zone, guid, @bouncing) == 1 end, 3_000), refusal()
      collect_packets(300)
      cast(zone, guid, @punch, near(zone, @other_hooligan), 2)
      packets = collect_packets_for(1_000)
      assert [{2, @punch, _cooldown}] = cast_results(packets)
      refute @punch in started(packets)
      assert count(zone, guid, @bouncing) == 1
    end

    test "once the challenge has failed, and once it is done", %{zone: zone} do
      for op <- [:abandon, :advance] do
        guid = join(zone, @bouncing)
        near(zone, @hooligan)
        assert activity(zone, {:challenge, guid, op, @bouncing, 14}) == :ok

        assert eventually(fn -> count(zone, guid, @bouncing) == nil end, 2_000),
               "#{op} did not end it"

        refute_cast(zone, guid, @punch, near(zone, @hooligan))
        Instance.remove_entity(zone, guid)
      end
    end
  end

  # -- helpers ----------------------------------------------------------------------------------

  defp new_id, do: 81_000 + System.unique_integer([:positive])

  # A character on Last Man Standing with `n` of its ten punches done.
  defp with_quest(n) do
    id = new_id()
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [n], reset: nil})
    id
  end

  # A player in the challenge's area, the challenge running (nil: in 701's area without it).
  defp join(zone, challenge, opts \\ []) do
    area = Challenge.info(challenge || @bouncing).restriction_zone

    guid =
      enter(zone, connection(),
        id: opts[:id] || new_id(),
        health: 100_000,
        character: [level: 24, faction_id: 167, world_zone_id: area]
      )

    _ = Instance.info(zone)

    if challenge do
      assert activity(zone, {:challenge, guid, :unlock, challenge, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, challenge, 1}) == :ok
      assert count(zone, guid, challenge) == 0
    end

    guid
  end

  defp count(zone, guid, challenge) do
    case activity(zone, {:player_challenges, guid}).challenges.active[challenge] do
      %{count: n} -> n
      nil -> nil
    end
  end

  defp punched(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> hd()

  # The nearest living unit of the creature to the origin.
  defp near(zone, creature_id) do
    all = fn -> creatures_of(zone, creature_id, {0.0, 0.0, 0.0}) end
    assert eventually(fn -> all.() != [] end, 3_000)
    Enum.min_by(all.(), fn %{entity: %{position: {x, _, z}}} -> x * x + z * z end).entity.guid
  end

  defp cast(zone, guid, spell, target, cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: spell,
      target_id: target,
      client_cast_id: cast_id
    })
  end

  defp refute_cast(zone, guid, spell, target) do
    collect_packets(100)
    cast(zone, guid, spell, target, 9)
    refute spell in started(collect_packets_for(800)), "spell #{spell} was cast"
  end

  # The spells of the casts that began: a player's or any unit's.
  defp started(packets) do
    for {:server_spell_start, data} <- packets do
      {:ok, _cast, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell, _} = PacketReader.read_bits(r, 18)
      spell
    end
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {cast_id, spell, result}
    end
  end

  # What the client was told of a cast that did not count.
  defp refusal, do: "not counted; cast results #{inspect(cast_results(collect_packets(200)))}"
end
