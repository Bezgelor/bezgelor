defmodule BezgelorWorld.Combat.QuickDrawTiersTest do
  @moduledoc """
  Quick Draw's Tier 4 and Tier 8 (`Spell.DesignedLinks`), in a real zone instance. Text 506142: "Each
  hit grants a Swiftness for $(eff=84403.durationMS)s" (Spell4 38940). Text 506143: "On channel end,
  grants an Empower for $(eff=177990.durationMS)s" (70264). No client row of Quick Draw casts either.
  A Spell4's tier index is one more than the displayed tier: 5 is Tier 4, 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Caster, DesignedLinks}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @id 7_702
  @health 50_000_000

  @normal 27_638
  @surged 52_215
  # Impact Right and Impact Left, normal and surged: each phase's damage spell.
  @impacts %{@normal => [27_668, 27_669], @surged => [52_216, 52_217]}

  @swiftness 38_940
  @empower 70_264
  @fluff 43_500
  # "[DEPRECATED] Precision Fire", whose own damage spell (34606) is the one client row's caster of 38940.
  @precision_fire [34_603, 34_606, 41_290]

  @deflect_chance 101

  setup tags do
    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 7, level: 50, position: @pos, health: 1_000_000)
    yaw = if tags[:behind], do: :math.pi(), else: 0.0

    creatures =
      for side <- Enum.take([0.0, 0.5], Map.get(tags, :foes, 1)) do
        {x, y, z} = ahead(@pos, yaw, 4.0)
        faction = Map.get(tags, :creature_faction, 171)

        creature =
          spawn_creature(world_id, {x + side, y, z}, health: @health, level: 50, faction: faction)

        view(creature, zone_state(zone).player_info[player].connection)
        creature
      end

    {:ok, zone: zone, player: player, creatures: creatures}
  end

  for {name, base} <- [{"normal", @normal}, {"surged", @surged}] do
    @base base

    test "#{name}: Tier 4 gives a Swiftness on each of the three hits, Tier 3 none", ctx do
      started = press(ctx, @base, 4)
      assert length(impacts(started, @base, 4)) == 3
      assert hit?(ctx)
      refute @swiftness in started
      refute @empower in started

      started = press(ctx, @base, 5)
      assert length(impacts(started, @base, 5)) == 3
      assert count(started, @swiftness) == 3, "not once a hit: #{inspect(started)}"
      refute @empower in started, "an Empower below Tier 8: #{inspect(started)}"
      assert Enum.all?(@precision_fire, &(&1 not in started))
    end

    test "#{name}: Tier 8 gives one Empower as the cast ends and keeps the Swiftness", ctx do
      started = press(ctx, @base, 8)
      assert count(started, @swiftness) == 3, "not once a hit: #{inspect(started)}"
      refute @empower in started, "an Empower at Tier 7: #{inspect(started)}"

      started = press(ctx, @base, 9)
      assert count(started, @swiftness) == 3, "not once a hit: #{inspect(started)}"
      assert count(started, @empower) == 1, "not once a cast: #{inspect(started)}"
      assert [_, _, _] = impacts(started, @base, 9)
      assert List.last(started) == @empower, "not at the end: #{inspect(started)}"
      assert aura?(ctx, @empower)
    end
  end

  test "Tier 4 and Tier 8 deal the damage of their own three shots and no more", ctx do
    update_player(ctx, fn info ->
      # No critical, no Multi-Hit.
      update_in(info.properties, &Map.merge(&1, %{154 => 0.0, 102 => 0.0, 34 => 0.0}))
    end)

    for tier <- [5, 9] do
      {:ok, %{id: shot}} = Store.get_spell4_for_tier(hd(@impacts[@normal]), tier)
      set_health(ctx)
      clear_auras(ctx)
      cast(ctx.zone, ctx.player, {:spell4, shot}, hd(ctx.creatures), tier)
      eventually(fn -> hit?(ctx) end)
      one = lost(ctx)

      clear_auras(ctx)
      started = press(ctx, @normal, tier)
      assert count(started, @swiftness) == 3, inspect(started)

      # Each hit rolls 95 to 102% of its base (`DamageCalculator`): a fourth hit is out of reach.
      ratio = lost(ctx) / one
      assert ratio > 3 * 0.95 / 1.02 - 0.03 and ratio < 3 * 1.02 / 0.95 + 0.03, "#{ratio} shots"
    end
  end

  @tag foes: 2
  test "a shot that strikes two foes gives one Swiftness", ctx do
    started = press(ctx, @normal, 5)
    assert Enum.all?(ctx.creatures, &(creature(ctx.zone, &1).entity.health < @health))
    assert count(started, @swiftness) == 3, inspect(started)
  end

  @tag behind: true
  test "shots that strike nothing give no Swiftness; the cast's end still gives the Empower",
       ctx do
    started = press(ctx, @normal, 9)
    assert length(impacts(started, @normal, 9)) == 3
    refute hit?(ctx)
    refute @swiftness in started, "a Swiftness without a hit: #{inspect(started)}"
    assert count(started, @empower) == 1
  end

  test "deflected shots give no Swiftness", ctx do
    [creature] = ctx.creatures

    :ok =
      Instance.update_creature(ctx.zone, creature, fn c ->
        put_in(c.entity.properties[@deflect_chance], 10.0)
      end)

    started = press(ctx, @normal, 5)
    assert length(impacts(started, @normal, 5)) == 3
    refute hit?(ctx), "the creature did not deflect"
    refute @swiftness in started, "a Swiftness for a deflected shot: #{inspect(started)}"
  end

  # A single Tier 4 shot (row 115828) reaches players at the model's Hit event. Sentinel's
  # Guard (row 205420) spends its deflect then, after the launch roll has succeeded.
  @shot 49_036
  @guard 58_472

  test "a creature that evades after launch grants nothing and releases the shot", ctx do
    [foe] = ctx.creatures
    {state, id, impacts} = launch(ctx)
    state = put_in(state.zone_creatures.creatures[foe].ai.state, :evade)
    {:noreply, state} = Instance.handle_info(Map.fetch!(impacts, foe), state)
    assert state.zone_creatures.creatures[foe].entity.health == @health
    caster = state.player_info[ctx.player].caster
    refute @swiftness in pending(caster)
    refute Map.has_key?(caster.finishing, id)
  end

  @tag foes: 2
  test "a shield raised in flight leaves the grant for the next accepted impact", ctx do
    [shielded, other] = ctx.creatures
    {state, id, impacts} = launch(ctx)

    state =
      update_in(state.zone_creatures.creatures[shielded], fn creature ->
        Map.put(creature, :script_flags, %{invulnerable: true})
      end)

    {:noreply, state} = Instance.handle_info(Map.fetch!(impacts, shielded), state)
    assert state.zone_creatures.creatures[shielded].entity.health == @health
    refute @swiftness in pending(state.player_info[ctx.player].caster)

    {:noreply, state} = Instance.handle_info(Map.fetch!(impacts, other), state)
    assert state.zone_creatures.creatures[other].entity.health < @health
    caster = state.player_info[ctx.player].caster
    assert pending(caster) == [@swiftness]
    assert %{children: 1, impact_results: 0} = caster.finishing[id]
  end

  # Drive the real shot on a zone snapshot so Finish arrives before either impact.
  defp launch(ctx) do
    state = zone_state(ctx.zone)
    world = Instance.spell_world(state)
    unit = world.unit.(ctx.player)
    now = System.monotonic_time(:millisecond)
    request = %{spell4_id: @shot, target_id: hd(ctx.creatures)}
    {caster, _} = Caster.cast(Caster.new(), request, unit, now, world)
    [id] = Map.keys(caster.pending)
    {caster, actions} = Caster.execute(caster, id, unit, now, world)

    impacts =
      for {:impact, _, target, [{:on_hit, ^id} | _] = landed, blocked} <- actions, into: %{} do
        {target, {:spell_impact, ctx.player, target, landed, blocked}}
      end

    assert map_size(impacts) == length(ctx.creatures)
    state = put_in(state.player_info[ctx.player].caster, caster)
    {:noreply, state} = Instance.handle_info({:spell_finish, ctx.player, id}, state)
    {state, id, impacts}
  end

  @tag foes: 0
  test "Sentinel deflects the only impact and gives no Swiftness", ctx do
    {target, _} = opponents(ctx, guard: true, second: false)
    assert shoot(ctx, target) == []
    assert guard_spent?(ctx, target)
  end

  @tag foes: 0
  test "one deflect and one landed impact give one Swiftness after the hit", ctx do
    {target, other} = opponents(ctx, guard: true, second: true)
    assert shoot(ctx, target) == [other, :swiftness]
    assert guard_spent?(ctx, target)
  end

  @tag foes: 0
  test "two landed player impacts share one Swiftness", ctx do
    {target, other} = opponents(ctx, guard: false, second: true)
    events = shoot(ctx, target)
    assert Enum.sort(events) == Enum.sort([target, other, :swiftness])
    refute hd(events) == :swiftness
  end

  # Faction2Relationship 964 makes faction 391 hostile to the shooter on team 1 (392).
  @tag creature_faction: 391
  test "one creature and one player struck by the same shot share one Swiftness", ctx do
    {target, _} = opponents(ctx, guard: false, second: false)
    world = Instance.spell_world(zone_state(ctx.zone))

    for foe <- [target | ctx.creatures] do
      assert Caster.damageable?(world.unit.(foe), world.unit.(ctx.player))
    end

    assert Enum.sort(shoot(ctx, target)) == [target, :swiftness]
    assert hit?(ctx)
  end

  @tag foes: 0
  test "one Guard covers all three shots of a Tier 8 cast but leaves Empower intact", ctx do
    {target, _} = opponents(ctx, guard: true, second: false)
    started = press(ctx, @normal, 9, target)
    assert length(impacts(started, @normal, 9)) == 3
    assert guard_spent?(ctx, target)
    refute @swiftness in started
    assert count(started, @empower) == 1
  end

  @tag foes: 0
  test "a second foe earns a grant per surged shot even under one grouped attack", ctx do
    {target, other} = opponents(ctx, guard: true, second: true)
    started = press(ctx, @surged, 9, target)
    assert length(impacts(started, @surged, 9)) == 3
    assert guard_spent?(ctx, target)
    victim = player(ctx.zone, other)
    assert victim.health < victim.max_health
    assert count(started, @swiftness) == 3
    assert count(started, @empower) == 1
  end

  defp opponents(%{zone: zone} = ctx, opts) do
    target = enter_player(zone, @id + 1, level: 50, position: ahead(@pos, 0.0, 3.0))
    distance = if opts[:second], do: 5.0, else: -3.0
    warrior = enter_player(zone, @id + 2, level: 50, position: ahead(@pos, 0.0, distance))

    for guid <- [target, warrior] do
      :ok =
        Instance.update_entity(
          zone,
          guid,
          &Map.put(&1, :properties, %{33 => 0.0, @deflect_chance => 0.0})
        )
    end

    if opts[:guard] do
      cast(zone, warrior, {:spell4, @guard}, target)
      eventually(fn -> aura?(%{ctx | player: target}, @guard) end)
    end

    teams = %{@id => 1, (@id + 1) => 0, (@id + 2) => 0}

    Instance.pvp(
      zone,
      {:setup,
       %{
         match_id: 61,
         map_id: 27,
         world_id: 797,
         teams: teams,
         names: Map.new(teams, fn {id, _} -> {id, "Fighter#{id}"} end),
         prep_ms: 1_000,
         match_ms: 60_000,
         wave_ms: 30_000
       }}
    )

    Instance.pvp(zone, {:state, :in_progress})
    eventually(fn -> zone_state(zone).player_info[target][:pvp_active] end)
    {target, warrior}
  end

  defp guard_spent?(ctx, target) do
    Enum.any?(zone_state(ctx.zone).player_info[target].auras, fn
      {_, %{forced_action: {:deflect_attacks, 1, [_]}}} -> true
      _ -> false
    end)
  end

  defp shoot(ctx, target) do
    flush_sent()
    cast(ctx.zone, ctx.player, {:spell4, @shot}, target)
    packets = collect(1_000, @id)

    [cast_id] =
      for {:server_spell_start, data} <- packets,
          start_of(data) == {@shot, ctx.player},
          do: SpellPacketDecode.start(data).server_unique_id

    assert [victims] =
             for(
               {:server_spell_go, <<^cast_id::little-32, _::binary>> = data} <- packets,
               do: SpellPacketDecode.go(data).target_ids
             )

    for foe <- [target | ctx.creatures], do: assert(foe in victims)

    Enum.flat_map(packets, fn
      {:server_spell_effect_result_announce, data} ->
        case SpellPacketDecode.effect_result_announce(data) do
          %{spell4_effect_id: 115_828, target_id: guid} -> [guid]
          _ -> []
        end

      {:server_spell_start, data} ->
        if start_of(data) == {@swiftness, ctx.player}, do: [:swiftness], else: []

      _ ->
        []
    end)
  end

  test "a cast stopped before its end gives no Empower" do
    {:ok, %{id: tier8}} = Store.get_spell4_for_tier(@normal, 9)
    {caster, _} = Caster.cast(Caster.new(), %{spell4_id: tier8, target_id: 2}, unit(), 0)
    [cast_id] = Map.keys(caster.pending)

    caster =
      Enum.reduce([0, 366, 566, 766], caster, fn now, caster ->
        {caster, _} = Caster.execute(caster, cast_id, unit(), now, world())
        refute @empower in pending(caster), "an Empower at #{now} ms"
        caster
      end)

    {stopped, _} = Caster.stop(caster, cast_id, unit(), 800)
    refute @empower in pending(stopped)

    {ended, _} = Caster.execute(caster, cast_id, unit(), 1_000, world())
    assert @empower in pending(ended)
  end

  test "the links by tier index: the damage spells from 5, the cast's end from 9" do
    for {base, impacts} <- @impacts, tier <- 1..9 do
      {:ok, root} = Store.get_spell4_for_tier(base, tier)
      empower = if tier == 9, do: [@empower], else: []
      assert DesignedLinks.on_finish(root) == empower, "#{base} tier #{tier}"
      assert DesignedLinks.on_hit(root) == []

      for impact <- impacts do
        {:ok, spell4} = Store.get_spell4_for_tier(impact, tier)
        swiftness = if tier >= 5, do: [@swiftness], else: []
        assert DesignedLinks.on_hit(spell4) == swiftness, "#{impact} tier #{tier}"
        assert DesignedLinks.on_finish(spell4) == []
        assert DesignedLinks.reachable(spell4) == swiftness
      end
    end

    # Another ability of the class: Flame Burst's ranks.
    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(30_666, tier)
      assert DesignedLinks.on_hit(spell4) == []
    end
  end

  test "the client data: a Swiftness of 1 s and an Empower of 6 s, on the caster, with no damage" do
    assert [%{effectType: 11, targetFlags: 1, durationTime: 1_000}] =
             Store.get_spell4_effects(@swiftness)

    assert [_, _, _] = rows = Store.get_spell4_effects(@empower)
    assert Enum.all?(rows, &match?(%{effectType: 11, targetFlags: 1, durationTime: 6_000}, &1))
  end

  # Cast the tier's Spell4 and return the Spell4 ids the player started until after its end, oldest first.
  defp press(ctx, base, tier, target \\ nil) do
    {:ok, %{id: id}} = Store.get_spell4_for_tier(base, tier)
    update_player(ctx, &Map.put(&1, :caster, Caster.new()))
    Instance.change_vital(ctx.zone, ctx.player, 19, 100)
    set_health(ctx)
    flush_sent()
    cast(ctx.zone, ctx.player, {:spell4, id}, target || hd(ctx.creatures), tier)
    player = ctx.player

    started =
      for {:server_spell_start, d} <- collect(1_600, @id),
          {spell4, ^player} <- [start_of(d)],
          spell4 != @fluff,
          do: spell4

    assert hd(started) == id, "the cast did not start: #{inspect(started)}"
    started
  end

  defp update_player(ctx, fun) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(
      Instance.via_tuple(world_id, instance),
      &update_in(&1.player_info[ctx.player], fun)
    )
  end

  defp clear_auras(ctx), do: update_player(ctx, &Map.put(&1, :auras, %{}))

  defp set_health(ctx) do
    for creature <- ctx.creatures do
      :ok =
        Instance.update_creature(ctx.zone, creature, fn c ->
          %{c | entity: %{c.entity | health: @health}}
        end)
    end
  end

  defp lost(ctx), do: @health - creature(ctx.zone, hd(ctx.creatures)).entity.health

  defp impacts(started, base, tier) do
    ids =
      for impact <- @impacts[base] do
        {:ok, %{id: id}} = Store.get_spell4_for_tier(impact, tier)
        id
      end

    Enum.filter(started, &(&1 in ids))
  end

  defp count(started, spell4_id), do: Enum.count(started, &(&1 == spell4_id))

  defp hit?(ctx),
    do: Enum.any?(ctx.creatures, &(creature(ctx.zone, &1).entity.health < @health))

  defp aura?(ctx, spell4_id) do
    auras = Map.get(zone_state(ctx.zone).player_info[ctx.player], :auras) || %{}
    Enum.any?(Map.values(auras), &(&1.spell4_id == spell4_id))
  end

  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, _id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell4, caster}
  end

  defp pending(caster), do: for({_, %{spell4: %{id: id}}} <- caster.pending, do: id)

  # A world of one creature, the cast's target.
  defp world do
    target = %{unit() | guid: 2, type: :creature, position: ahead(@pos, 0.0, 4.0)}

    %{
      units_near: fn _, _ -> [] end,
      unit: fn id -> if id == 2, do: target end,
      random: fn _, _ -> 1 end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp unit do
    %{
      guid: 1,
      type: :player,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      class: 7,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      alive?: true,
      properties: %{},
      auras: [],
      vitals: %{19 => 100}
    }
  end
end
