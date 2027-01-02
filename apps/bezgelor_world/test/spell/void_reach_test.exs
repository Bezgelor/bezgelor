defmodule BezgelorWorld.Spell.VoidReachTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  # The script actions a test asks for.
  @impl true
  def on_signal(:act, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Spell.VoidReachTest do
  @moduledoc """
  GitHub #1039: a player in Void Slip's Void and an ordinary creature share no plane, so what the one does does not
  reach the other (`BezgelorWorld.Planes`): a creature's targeted hit, its area, its script's hit, a hit in flight and
  the ticks of what it had already put on the player; and what the player casts at a creature. Players among themselves,
  what belongs to a player and a boss that is in the Void too (79236 "Add Boss to Void") go on as before.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.EntityId
  alias BezgelorWorld.Planes
  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Zone.PlayerAuras

  @moduletag timeout: 120_000

  # A Yeti (Famished Boreal Snowstalker), here of faction 170, a foe of these players (167; 171 is their friend).
  @yeti 11_441
  @spellslinger 7
  # Void Slip, tier 1 (3.5 s).
  @void_slip 58_428
  # "EverstarGrove - Bee Attack": instant, damage to its target every 500 ms for 6 s.
  @sting 45_211
  # "Spines of Shezka": a 1 s cast; everyone within its 4 m circle is snared and poisoned for 10 s.
  @spines 29_862
  # "[Dungeon] Generic - Add Boss to Void": planes 5 and 5.
  @add_to_void 79_236
  @health 1_000_000

  setup do
    zone = start_zone(scripts: [{:map, :all, BezgelorWorld.Spell.VoidReachTest.Driver, nil}])
    {:ok, zone: zone}
  end

  defp act(zone, actions),
    do: :ok = trigger(zone, "Driver", :on_signal, [:act, List.wrap(actions)])

  # A creature that only does what the test has it do, 2 m from the players.
  defp foe(zone, tag \\ :foe) do
    act(zone, [
      {:spawn, @yeti, {2.0, 0.0, 0.0}, tag: tag, faction: 170, level: 10, keep_height: true},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true}}
    ])

    [creature] = eventually(fn -> creatures_of(zone, @yeti, {2.0, 0.0, 0.0}, 20.0) end, 2_000)
    creature.entity.guid
  end

  defp slinger(zone, n, position \\ {0.0, 0.0, 0.0}) do
    player =
      enter(zone, connection(),
        id: 81_000 + n * 1_000 + System.unique_integer([:positive]),
        position: position,
        health: @health,
        luck: false,
        character: [class: @spellslinger, level: 12]
      )

    # (the zone caps the health of `enter/3` at the character's own)
    :ok = Instance.update_entity(zone, player, &%{&1 | health: @health, max_health: @health})
    player
  end

  defp state({world, instance}),
    do: GenServer.call(Instance.via_tuple(world, instance), :get_state, 10_000)

  defp planes(zone, player), do: PlayerAuras.planes(state(zone).player_info[player])
  defp health(zone, player), do: state(zone).entities[player].health

  # The least health of the player in the 1.5 s after `act`.
  defp lowest(zone, player, act) do
    act.()

    Enum.reduce(1..75, health(zone, player), fn _, lowest ->
      Process.sleep(20)
      min(lowest, health(zone, player))
    end)
  end

  defp held?(zone, player, spell),
    do: Enum.any?(Instance.spell_state(zone, player)[:auras] || [], &(&1.spell4_id == spell))

  defp slip(zone, player) do
    Instance.cast_spell(zone, player, %{
      spell4_id: @void_slip,
      target_id: player,
      user_initiated: false
    })

    assert eventually(fn -> planes(zone, player) == {4, 4} end, 2_000), "not in the Void"
  end

  defp back(zone, player),
    do: assert(eventually(fn -> planes(zone, player) == {1, 1} end, 6_000), "still in the Void")

  describe "the rule" do
    test "two units share a plane when one sees a plane the other is seen in" do
      {world, void, both} = {{1, 1}, {4, 4}, {5, 5}}
      assert Planes.sees?(world, world)
      refute Planes.sees?(void, world)
      refute Planes.sees?(world, void)

      for other <- [world, void],
          do: assert(Planes.sees?(both, other) and Planes.sees?(other, both))
    end

    test "it is asked of a player and a creature only" do
      player = %{type: :player, planes: {4, 4}}
      refute Planes.reaches?(player, %{type: :creature})
      refute Planes.reaches?(%{type: :creature, planes: {1, 1}}, player)
      assert Planes.reaches?(player, %{type: :player, planes: {1, 1}})
      assert Planes.reaches?(%{type: :player}, player)
      assert Planes.reaches?(%{type: :creature}, %{type: :creature, planes: {5, 5}})
    end

    test "what belongs to a player, and what a player stands on, is in every plane" do
      owner = EntityId.player(5)
      creature = EntityId.build(:creature, 5)

      for def <- [
            %{pet: %{owner: owner}},
            %{trap: owner},
            %{summon: owner},
            %{field_unit: owner},
            %{entity_type: 4},
            %{entity_type: 11},
            %{entity_type: 32}
          ] do
        assert Planes.sees?({4, 4}, Planes.of_creature(%{spawn_def: def})), inspect(def)
      end

      for def <- [
            nil,
            %{},
            %{entity_type: 0},
            %{entity_type: 13},
            %{summon: creature},
            %{field_unit: creature}
          ] do
        refute Planes.sees?({4, 4}, Planes.of_creature(%{spawn_def: def})), inspect(def)
      end
    end
  end

  test "a creature's targeted hit does not reach the Void, and does again afterwards", %{
    zone: zone
  } do
    player = slinger(zone, 1)
    # (a health of their own size: they heal half a percent of it every quarter second, of a million more than the sting takes)
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 20_000, max_health: 20_000})
    foe(zone)
    slip(zone, player)

    lowest = lowest(zone, player, fn -> act(zone, {:cast, {:spawned, :foe}, @sting, player}) end)
    assert planes(zone, player) == {4, 4}
    refute held?(zone, player, @sting)
    assert lowest == 20_000

    back(zone, player)
    lowest = lowest(zone, player, fn -> act(zone, {:cast, {:spawned, :foe}, @sting, player}) end)
    assert lowest < 20_000, "the sting does not hurt in the world"

    assert script_errors(zone) == []
  end

  test "an area takes the group mate who stands in it and not the player in the Void", %{
    zone: zone
  } do
    player = slinger(zone, 1)
    mate = slinger(zone, 2, {1.0, 0.0, 0.5})
    foe(zone)
    slip(zone, player)

    act(zone, {:cast, {:spawned, :foe}, @spines, :self})
    assert eventually(fn -> held?(zone, mate, @spines) end, 2_500), "the area took nobody"
    assert planes(zone, player) == {4, 4}
    refute held?(zone, player, @spines)
    assert script_errors(zone) == []
  end

  test "of two players in the Void side by side each has its own time", %{zone: zone} do
    first = slinger(zone, 1)
    second = slinger(zone, 2, {1.0, 0.0, 0.5})
    foe(zone)
    slip(zone, first)
    Process.sleep(1_800)
    slip(zone, second)

    back(zone, first)
    assert planes(zone, second) == {4, 4}
    act(zone, {:hurt, first, 500, {:spawned, :foe}})
    act(zone, {:hurt, second, 500, {:spawned, :foe}})
    assert eventually(fn -> health(zone, first) < @health end, 1_000)
    assert health(zone, second) == @health
  end

  test "a script's hit and a hit in flight do not reach the Void", %{
    zone: {world, instance} = zone
  } do
    player = slinger(zone, 1)
    foe = foe(zone)
    slip(zone, player)

    act(zone, {:hurt, player, 500, foe})
    landed = [{:damage, player, 500, nil}]

    send(
      GenServer.whereis(Instance.via_tuple(world, instance)),
      {:creature_spell_impact, foe, player, landed, nil}
    )

    assert health(zone, player) == @health
    assert planes(zone, player) == {4, 4}

    # A hit nobody deals (a hazard, a fall) still counts.
    act(zone, {:hurt, player, 500, nil})
    assert eventually(fn -> health(zone, player) < @health end, 1_000)
  end

  test "what a creature put on the player before does nothing in the Void and goes on after it",
       %{zone: zone} do
    player = slinger(zone, 1)
    foe(zone)
    act(zone, {:cast, {:spawned, :foe}, @sting, player})
    assert eventually(fn -> health(zone, player) < @health end, 3_000)
    slip(zone, player)

    # Four ticks' time.
    entered = health(zone, player)
    Process.sleep(2_000)
    assert planes(zone, player) == {4, 4}
    assert held?(zone, player, @sting)
    assert health(zone, player) >= entered

    back(zone, player)
    left = health(zone, player)
    assert eventually(fn -> health(zone, player) < left end, 1_500), "the sting does not go on"
  end

  test "the ticks of a creature that is gone do nothing in the Void either", %{zone: zone} do
    player = slinger(zone, 1)
    foe = foe(zone)
    act(zone, {:cast, {:spawned, :foe}, @sting, player})
    assert eventually(fn -> health(zone, player) < @health end, 3_000)
    act(zone, {:despawn, {:spawned, :foe}})
    assert eventually(fn -> not is_map_key(state(zone).zone_creatures.creatures, foe) end, 1_000)
    assert held?(zone, player, @sting)

    slip(zone, player)
    entered = health(zone, player)
    Process.sleep(1_500)
    assert planes(zone, player) == {4, 4}
    assert held?(zone, player, @sting)
    assert health(zone, player) >= entered
  end

  test "a script's pick passes over the player in the Void while someone else is there", %{
    zone: zone
  } do
    player = slinger(zone, 1)
    mate = slinger(zone, 2, {8.0, 0.0, 0.0})
    foe = foe(zone)
    slip(zone, player)
    ctx = %Context{owner: foe, z: state(zone), now: System.monotonic_time(:millisecond)}

    for _ <- 1..20 do
      assert Context.random_player(ctx, 40.0).guid == mate

      for kind <- [:random_player, :random_other, :nearest, :farthest],
          do: assert(Encounter.resolve_target(kind, ctx, 40.0) == mate, inspect(kind))
    end

    # Alone, the player is still the one it picks: what it does does not land.
    assert Context.random_player(ctx, 4.0).guid == player
    assert Encounter.resolve_target(:random_player, ctx, 4.0) == player
    # What would land (it has no caster) is for the others, and for nobody when there are none.
    everyone = Context.players(ctx)
    assert Enum.map(Context.reached(ctx, everyone), & &1.guid) == [mate]
    assert Context.reached(ctx, Enum.filter(everyone, &(&1.guid == player))) == []

    # (a map's script has no creature that picks)
    here = %{ctx | owner: nil}
    picked = for _ <- 1..60, do: Context.random_player(here, 40.0, {0.0, 0.0, 0.0}).guid
    assert Enum.sort(Enum.uniq(picked)) == Enum.sort([player, mate])
  end

  test "what the player casts at a creature does not reach it from the Void", %{zone: zone} do
    player = slinger(zone, 1)
    foe = foe(zone)

    at_foe = fn ->
      Instance.cast_spell(zone, player, %{
        spell4_id: @sting,
        target_id: foe,
        user_initiated: false
      })
    end

    foe_health = fn -> Instance.get_creature(zone, foe).entity.health end
    full = foe_health.()

    slip(zone, player)
    at_foe.()
    Process.sleep(1_200)
    assert planes(zone, player) == {4, 4}
    assert foe_health.() == full

    back(zone, player)
    at_foe.()

    assert eventually(fn -> foe_health.() < full end, 3_000),
           "the sting does not hurt it in the world"
  end

  test "a boss added to the Void still reaches the player there", %{zone: zone} do
    player = slinger(zone, 1)
    foe = foe(zone)
    act(zone, {:apply_aura, {:spawned, :foe}, @add_to_void})

    assert eventually(
             fn -> Planes.of_creature(Instance.get_creature(zone, foe)) == {5, 5} end,
             2_000
           )

    slip(zone, player)

    act(zone, {:cast, {:spawned, :foe}, @sting, player})
    assert eventually(fn -> health(zone, player) < @health end, 2_000)
    assert planes(zone, player) == {4, 4}
  end

  test "a creature that fights both goes on with the group mate alone", %{zone: zone} do
    player = slinger(zone, 1)
    mate = slinger(zone, 2, {1.0, 0.0, 0.5})

    act(
      zone,
      {:spawn, @yeti, {2.0, 0.0, 0.0}, tag: :fighter, faction: 170, level: 10, keep_height: true}
    )

    [creature] = eventually(fn -> creatures_of(zone, @yeti, {2.0, 0.0, 0.0}, 20.0) end, 2_000)
    fighter = creature.entity.guid
    for guid <- [player, mate], do: Instance.creature_enter_combat(zone, fighter, guid)
    threat = fn -> Instance.get_creature(zone, fighter).ai.threat_table end

    assert eventually(
             fn -> Enum.sort(Map.keys(threat.())) == Enum.sort([player, mate]) end,
             2_000
           )

    slip(zone, player)
    # (threat put on it in the Void does not hold either)
    Instance.creature_enter_combat(zone, fighter, player)
    assert eventually(fn -> Map.keys(threat.()) == [mate] end, 1_000)
    entered = health(zone, player)
    Process.sleep(1_500)
    assert planes(zone, player) == {4, 4}
    assert Map.keys(threat.()) == [mate]
    assert health(zone, player) >= entered
    assert BezgelorCore.AI.in_combat?(Instance.get_creature(zone, fighter).ai)
  end
end
