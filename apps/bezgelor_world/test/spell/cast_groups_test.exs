defmodule BezgelorWorld.Spell.CastGroupsTest do
  @moduledoc """
  A player's own press of a spell the client has for certain units only goes at those units
  (`Spell.CastGroups`, Spell4Base `targetGroupIdCastGroup`), and the health one player takes from another
  (SapVital) is asked for like Damage.
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, view: 2, creature: 2, player: 2]

  import BezgelorWorld.ScriptCase,
    only: [start_zone: 0, connection: 0, enter: 3, collect_packets: 1, collect_packets_for: 1]

  alias BezgelorData.{Paths, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Spell.{CastGroups, Caster}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @exile 167
  @dominion 166
  @position {2783.8, -986.4, -1663.6}
  # SpellCastResult SpellPrerequisites
  @prerequisites 0x11
  # A Fuelfuze Sentry, of the group of 27648 alone.
  @elsewhere 22_273

  @moduletag timeout: 120_000

  describe "the list" do
    test "every spell is aimed at one unit and its group names creatures, which it is for; no other unit or player is" do
      for {spell, group} <- CastGroups.groups() do
        {:ok, spell4} = Store.get(:spells, spell)
        assert Store.spell4_target_type(spell4) == 1, "#{spell}"
        units = Paths.target_group_creatures(group)
        assert units != [], "#{spell}: group #{group}"
        for unit <- units, do: assert(CastGroups.allows?(spell, unit), "#{spell} at #{unit}")
        outsider = if @elsewhere in units, do: 20_404, else: @elsewhere
        refute CastGroups.allows?(spell, outsider), "#{spell} at another unit"
        refute CastGroups.allows?(spell, nil), "#{spell} at a player"
      end
    end

    test "every unit a quest step counts for one of them is one the spell is for" do
      steps =
        for %{type: 11, data: spell} = row <- Store.list(:quest_objectives),
            is_map_key(CastGroups.groups(), spell),
            unit <- Paths.target_group_creatures(Map.get(row, :targetGroupIdRewardPane, 0)),
            do: {spell, unit}

      assert length(steps) > 20
      for {spell, unit} <- steps, do: assert(CastGroups.allows?(spell, unit), "#{spell} at #{unit}")
    end

    test "a spell that is not listed asks nothing" do
      for unit <- [@elsewhere, nil], do: assert(CastGroups.allows?(38_017, unit))
    end
  end

  # Quest, spell, a unit of its cast group, that unit's faction, the player's.
  for {quest, spell, unit, faction, side} <- [
        {6925, 36_050, 32_668, 437, 166},
        {5624, 30_840, 24_268, 193, 166},
        {6647, 35_436, 31_474, 340, 166},
        {7945, 40_999, 40_001, 1115, 167},
        {6625, 34_684, 31_054, 219, 167},
        {8892, 47_442, 49_484, 219, 167},
        {6710, 34_626, 30_303, 692, 166},
        {7081, 38_083, 34_020, 219, 166},
        {8000, 41_780, 38_113, 1221, 166},
        {7927, 40_934, 38_594, 219, 167}
      ] do
    @quest quest
    @spell spell
    @unit unit
    @faction faction
    @side side

    test "#{quest}: a press of #{spell} is for its own units, not for another unit or a player" do
      ctx = field(@quest, @side, {@unit, @faction})

      for {target, cast_id} <- [{ctx.other, 6}, {ctx.friend, 7}] do
        packets = press(ctx, @spell, target, cast_id)
        assert {cast_id, @spell, @prerequisites} in cast_results(packets), "unit #{target}"
      end

      assert %{despawned: false, health: 50_000} = state_of(ctx.zone, ctx.other)
      assert player(ctx.zone, ctx.friend).health == ctx.friend_health

      packets = press(ctx, @spell, ctx.own, 8)
      assert for({8, _, result} <- cast_results(packets), result != 0, do: result) == []

      assert [_] =
               for(
                 {:server_spell_confirm_cast, data} <- packets,
                 %{client_cast_id: 8} = confirm <- [SpellPacketDecode.confirm(data)],
                 do: confirm
               )
    end
  end

  test "a unit's own spell, and one another spell sets off, ask nothing" do
    {me, sentry} = {unit(1, :player, @exile), unit(2, :creature, 171)}
    press = %{spell4_id: 36_050, target_id: sentry.guid}

    assert refusals(cast(press, me, [me, sentry])) == [@prerequisites]
    assert refusals(cast(Map.put(press, :user_initiated, false), me, [me, sentry])) == []
    assert refusals(cast(Map.put(press, :activate_unit, sentry.guid), me, [me, sentry])) == []
  end

  describe "health taken from another player" do
    # (the Concussive Shell takes half of the maximum; here another spell sets it off, so its cast group is not asked)
    setup do
      {:ok, me: unit(1, :player, @exile), request: %{spell4_id: 36_050, user_initiated: false}}
    end

    test "is taken only between two who may fight", %{me: me, request: request} do
      friend = unit(3, :player, @exile)
      assert saps(cast(Map.put(request, :target_id, friend.guid), me, [me, friend])) == []

      rival = Map.put(friend, :duel_opponent, me.guid)
      assert saps(cast(Map.put(request, :target_id, rival.guid), me, [me, rival])) == [{rival.guid, 1, -0.5}]
    end

    test "a creature loses it, and what a spell gives its own caster comes, as before", %{me: me, request: request} do
      foe = unit(2, :creature, 171)
      assert saps(cast(Map.put(request, :target_id, foe.guid), me, [me, foe])) == [{foe.guid, 1, -0.5}]
      assert saps(cast(%{spell4_id: 410, user_initiated: false, target_id: me.guid}, me, [me])) |> Enum.sort() ==
               [{me.guid, 1, 1.0}, {me.guid, 5, 1.0}]
    end
  end

  test "the record of a press names the creature it was aimed at" do
    ctx = field(6925, @dominion, {32_668, 437})
    Bezgelor.Events.TestHelpers.subscribe([:quest_ability_cast])

    for {target, creature} <- [{ctx.own, 32_668}, {ctx.other, 20_404}, {ctx.friend, nil}, {0, nil}] do
      press(ctx, 36_050, target, 9)
      assert_receive {:event, :quest_ability_cast, %{spell4_id: 36_050, target_creature_id: ^creature}}, 1_000
    end
  end

  # The player on `quest`, a unit of its spell, a friendly citizen and another player of the same side.
  defp field(quest, side, {creature, faction}) do
    character = System.unique_integer([:positive])
    MemoryStore.reset(character)
    on_exit(fn -> MemoryStore.reset(character) end)
    {:ok, info} = Info.get(quest)

    MemoryStore.save_quest(character, %{
      id: quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: Enum.map(info.objectives, fn _ -> 0 end),
      reset: nil
    })

    {world, 1} = zone = start_zone()
    {x, y, z} = @position
    row = [class: 3, level: 50, faction_id: side]
    own = spawn_creature(world, {x, y, z - 7.0}, creature_id: creature, faction: faction, level: 50, health: 100_000)
    other = spawn_creature(world, {x + 3.0, y, z - 3.0}, creature_id: 20_404, faction: 219, level: 50, health: 50_000)

    # (the quest's own unit may be a foe: it stands and does nothing)
    :ok = Instance.update_creature(zone, own, &Map.put(&1, :script_flags, %{passive: true}))

    friend =
      enter(zone, connection(),
        id: character + 1_000_000,
        position: {x - 3.0, y, z - 3.0},
        health: 80_000,
        character: row
      )

    conn = connection()
    player = enter(zone, conn, id: character, position: @position, health: 80_000, character: row)
    for unit <- [own, other], do: view(unit, conn)
    collect_packets(300)
    friend_health = player(zone, friend).health
    %{zone: zone, player: player, own: own, other: other, friend: friend, friend_health: friend_health}
  end

  defp press(ctx, spell, target, cast_id) do
    Instance.cast_objective_ability(ctx.zone, ctx.player, %{
      spell4_id: spell,
      target_id: target,
      client_cast_id: cast_id,
      confirm_cast: true,
      position: @position
    })

    collect_packets_for(1_500)
  end

  defp state_of(zone, guid) do
    c = creature(zone, guid)
    %{despawned: Map.get(c, :despawned, false), health: c.entity.health}
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {cast_id, spell, result}
    end
  end

  # -- the caster alone ---------------------------------------------------------------------

  defp unit(n, type, faction) do
    %{
      guid: 0x2000_0000 + n,
      type: type,
      entity_type: if(type == :player, do: 20, else: 0),
      creature_id: if(type == :creature, do: @elsewhere),
      position: {93.0 + 7.0 * n, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: faction,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{},
      auras: []
    }
  end

  # The cast and all it schedules: its actions, in order.
  defp cast(request, unit, units) do
    counter = :counters.new(1, [])

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn _a, b -> b end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }

    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0, world)
    run(caster, actions, unit, world, [])
  end

  defp run(_caster, [], _unit, _world, done), do: Enum.reverse(done)

  defp run(caster, [{:schedule, delay, id} | rest], unit, world, done) do
    {caster, more} = Caster.execute(caster, id, unit, delay, world)
    run(caster, rest ++ more, unit, world, done)
  end

  defp run(caster, [action | rest], unit, world, done), do: run(caster, rest, unit, world, [action | done])

  defp refusals(actions) do
    packets = for {_, :server_spell_cast_result, data} <- actions, do: {:server_spell_cast_result, data}
    for {_, 36_050, result} <- cast_results(packets), do: result
  end

  defp saps(actions), do: for({:sap_vital, guid, vital, share} <- actions, do: {guid, vital, share})
end
