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

  # SpellCastResult SpellPrerequisites, as the client's own refusals of a target, and SpellCooldown.
  @prerequisites 0x11
  @on_cooldown 0x0F

  # How long a test waits for what must come. It ends as soon as that is there; on a busy machine the zone, and the
  # client's parser between it and the test, can be seconds behind.
  @patience 20_000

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
      press(zone, guid, @punch, near(zone, @hooligan), 1)
      assert_count(zone, guid, @bouncing, 1)
      cooled(zone, guid)
      press(zone, guid, @punch, near(zone, @other_hooligan), 2)
      assert_count(zone, guid, @bouncing, 2)
    end

    @tag units: [{@augmentor, {0.0, 0.0, -4.0}}]
    test "Reverse Engineering counts the Reverter used on a Reprogrammed Augmentor", %{zone: zone} do
      guid = join(zone, @reverse)
      press(zone, guid, @reverter, near(zone, @augmentor), 1)
      assert_count(zone, guid, @reverse, 1)
    end

    test "Cooling Down counts the Fire Extinguisher, which is aimed at no unit", %{zone: zone} do
      guid = join(zone, @cooling)
      press(zone, guid, @extinguisher, 0, 1)
      assert_count(zone, guid, @cooling, 1)
    end
  end

  describe "with the quest" do
    test "one punch counts for both, and the challenge goes on after the quest's last", %{
      zone: zone
    } do
      id = with_quest(8)
      guid = join(zone, @bouncing, id: id)

      press(zone, guid, @punch, near(zone, @hooligan), 1)
      assert_punched(id, 9)
      assert_count(zone, guid, @bouncing, 1)

      cooled(zone, guid)
      press(zone, guid, @punch, near(zone, @other_hooligan), 2)
      assert_punched(id, 10)
      assert_count(zone, guid, @bouncing, 2)

      cooled(zone, guid)
      Instance.player_moved(zone, guid, {11.0, 0.0, 0.0}, nil)
      press(zone, guid, @punch, far(zone), 3)
      assert_count(zone, guid, @bouncing, 3)
      assert punched(id) == 10
    end

    test "alone, without the challenge, the punch counts for the quest", %{zone: zone} do
      id = with_quest(8)
      guid = join(zone, nil, id: id)
      packets = press(zone, guid, @punch, near(zone, @hooligan), 1)
      assert @punch in started(packets), "refused: #{inspect(cast_results(packets))}"
      assert_punched(id, 9)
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
        refute spell in started(press(zone, guid, spell, target, 9)), "spell #{spell} was cast"
      end
    end

    test "at a unit the challenge does not count, and at none", %{zone: zone} do
      guid = join(zone, @bouncing)

      for {target, cast_id} <- [{near(zone, @patron), 1}, {guid, 2}, {0, 3}] do
        packets = press(zone, guid, @punch, target, cast_id)
        assert cast_results(packets) == [{cast_id, @punch, @prerequisites}]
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

        # (the nearer hooligans are far as well)
        Instance.player_moved(zone, guid, {18.0, 0.0, 0.0}, nil)
        packets = press(zone, guid, @punch, far(zone), 1)

        assert cast_results(packets) == [{1, @punch, @prerequisites}],
               "challenge #{inspect(challenge)}"

        refute @punch in started(packets)
        Instance.remove_entity(zone, guid)
      end
    end

    test "a nearby quest unit does not put the selected hooligan in challenge reach", %{zone: zone} do
      id = with_quest(8)
      guid = join(zone, @bouncing, id: id)
      packets = press(zone, guid, @punch, far(zone), 1)

      assert cast_results(packets) == [{1, @punch, @prerequisites}]
      refute @punch in started(packets)
      assert count(zone, guid, @bouncing) == 0
      assert punched(id) == 8
    end

    @tag units: [{@augmentor, {0.0, 0.0, -30.0}}]
    test "the challenge Reverter needs its target in reach even without the quest", %{zone: zone} do
      assert ZoneAbilities.radius(@reverter) == 8.0
      guid = join(zone, @reverse)
      packets = press(zone, guid, @reverter, near(zone, @augmentor), 1)

      assert cast_results(packets) == [{1, @reverter, @prerequisites}]
      refute @reverter in started(packets)
      assert count(zone, guid, @reverse) == 0
    end

    test "during its cooldown", %{zone: zone} do
      guid = join(zone, @bouncing)
      press(zone, guid, @punch, near(zone, @hooligan), 1)
      assert_count(zone, guid, @bouncing, 1)

      # (4 s, which a busy machine can take between two lines of a test: held on)
      assert is_integer(cooldown(zone, guid)), "the punch left no cooldown"
      set_cooldown(zone, guid, System.monotonic_time(:millisecond) + 600_000)

      packets = press(zone, guid, @punch, near(zone, @other_hooligan), 2)
      assert cast_results(packets) == [{2, @punch, @on_cooldown}]
      refute @punch in started(packets)
      assert count(zone, guid, @bouncing) == 1
    end

    test "once the challenge has failed, and once it is done", %{zone: zone} do
      for op <- [:abandon, :advance] do
        guid = join(zone, @bouncing)
        assert activity(zone, {:challenge, guid, op, @bouncing, 14}) == :ok

        assert eventually(fn -> count(zone, guid, @bouncing) == nil end, @patience),
               "#{op} did not end it"

        packets = press(zone, guid, @punch, near(zone, @hooligan), 9)
        refute @punch in started(packets), "the punch was cast after #{op}"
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

    # (the zone reads the log as the player enters: `Zone.PlayerQuests.load/1`)
    open? = match?(%{quests: %{@quest => _}}, player(zone, guid).quests)
    assert open? == is_map_key(MemoryStore.dump(opts[:id]).quests, @quest)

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

  defp assert_count(zone, guid, challenge, n) do
    assert eventually(fn -> count(zone, guid, challenge) == n end, @patience),
           "#{inspect(count(zone, guid, challenge))} counted of #{n}"
  end

  defp punched(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> hd()

  defp assert_punched(id, n) do
    assert eventually(fn -> punched(id) == n end, @patience), "#{punched(id)} punched of #{n}"
  end

  # The nearest living unit of the creature to the origin.
  defp near(zone, creature_id) do
    Enum.min_by(units(zone, creature_id), fn %{entity: %{position: {x, _, z}}} ->
      x * x + z * z
    end).entity.guid
  end

  # The hooligan 12 m off.
  defp far(zone),
    do: Enum.max_by(units(zone, @hooligan), &elem(&1.entity.position, 0)).entity.guid

  defp units(zone, creature_id) do
    all = fn -> creatures_of(zone, creature_id, {0.0, 0.0, 0.0}) end
    assert eventually(fn -> all.() != [] end, @patience), "no #{creature_id}"
    all.()
  end

  # The client's press of the ability, and all the zone sends the player until it has handled it: the start of the cast
  # or its refusal is among it, however long that takes.
  defp press(zone, guid, spell, target, cast_id) do
    packets_so_far(zone, guid)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: spell,
      target_id: target,
      client_cast_id: cast_id
    })

    packets_so_far(zone, guid)
  end

  # The punch's cooldown: when it ends, nil for none.
  defp cooldown(zone, guid), do: player(zone, guid).caster.cooldowns[@punch]

  defp cooled(zone, guid) do
    over? = fn ->
      ends_at = cooldown(zone, guid)
      ends_at == nil or ends_at <= System.monotonic_time(:millisecond)
    end

    assert eventually(over?, @patience), "the punch does not cool down"
  end

  defp set_cooldown({world, instance}, guid, ends_at) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      put_in(state.player_info[guid].caster.cooldowns[@punch], ends_at)
    end)
  end

  defp player({world, instance}, guid),
    do: :sys.get_state(Instance.via_tuple(world, instance), @patience).player_info[guid]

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
end
