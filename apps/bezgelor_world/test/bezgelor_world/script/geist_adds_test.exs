defmodule BezgelorWorld.Script.GeistAddsTest do
  @moduledoc """
  Whom the adds of a creature attack while it fights a pet, a Tier 8 Geist (55895), which takes 75% of its Esper's
  threat as it appears: the creature's tank (`Zone.Creatures.tank/3`), so they fight on when the Geist goes. Both ways
  an add comes: a script's `aggro: true` spawn and a creature's own SummonCreature rows.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.CombatCase
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.{Creatures, Pets}

  @moduletag :capture_log

  @boss 62_742
  # The Shadow Master's "Summon Minions In Combat" (five rows of one minion each round its caster, for 70 s).
  @summon 2230
  @minion 4181
  @at {1000.0, 10.0, 1000.0}
  @geist 55_895

  defmodule Boss do
    @moduledoc false
    use BezgelorWorld.Script, name: "GeistAddsBoss"

    @impl true
    def on_signal(:add, {creature, at}, _ctx),
      do: [{:spawn, creature, at, tag: :add, aggro: true, level: 50}]
  end

  defmodule Caller do
    @moduledoc false
    use BezgelorWorld.Script, name: "GeistAddsCaller"

    @impl true
    def on_load(%{args: {creature, at}}),
      do: {[{:spawn, creature, at, tag: :boss, level: 50}], nil}

    @impl true
    def on_signal(:summon, spell, ctx),
      do: [{:cast, hd(Context.spawned(ctx, :boss)), spell, :self}]
  end

  # A creature that fights the Esper (the most threat), a warrior (some) and not the bystander, who stands nearest to
  # where the adds come.
  defp fight(scripts) do
    zone = start_zone(scripts: [{:map, :all, Caller, {@boss, @at}} | scripts])

    [esper, warrior, bystander] =
      for {class, dx, i} <- [{3, 8.0, 1}, {1, -8.0, 2}, {1, 14.0, 3}] do
        {x, y, z} = @at
        health = 50_000_000

        p =
          enter(zone, connection(),
            id: 7_970 + i,
            position: {x + dx, y, z},
            login: false,
            health: health,
            character: [level: 50, class: class]
          )

        :ok = Instance.update_entity(zone, p, &%{&1 | health: health, max_health: health})
        p
      end

    assert eventually(fn -> length(creatures_of(zone, @boss, @at, 30.0)) == 1 end, 3_000)
    [%{entity: %{guid: boss}}] = creatures_of(zone, @boss, @at, 30.0)

    :ok =
      Instance.update_creature(
        zone,
        boss,
        &put_in(&1.entity, %{&1.entity | health: 1_000_000_000, max_health: 1_000_000_000})
      )

    {:ok, :damaged, _} = damage(zone, boss, warrior, 1_000)
    {:ok, :damaged, _} = damage(zone, boss, esper, 200_000)
    assert eventually(fn -> target(zone, boss) == esper end, 3_000), "it does not fight the Esper"
    %{zone: zone, boss: boss, esper: esper, warrior: warrior, bystander: bystander}
  end

  defp geist(%{zone: zone, boss: boss, esper: esper}) do
    :ok = CombatCase.cast(zone, esper, {:spell4, @geist})

    assert eventually(fn -> target(zone, boss) not in [nil, esper] end, 3_000),
           "it does not turn to the Geist"

    geist = target(zone, boss)
    assert %{spawn_def: %{pet: _}} = Instance.get_creature(zone, geist)
    geist
  end

  defp adds(zone, count) do
    there = fn -> creatures_of(zone, @minion, @at, 60.0) end
    # (the summon comes at the end of its spell's own cast bar, 4 s)
    assert eventually(fn -> length(there.()) == count end, 8_000),
           "#{length(there.())} of #{count} adds came"

    Enum.map(there.(), & &1.entity.guid)
  end

  # The Geist goes while the adds stand: the creature is back on the Esper, and each add still fights them.
  defp geist_goes(%{zone: {world, instance} = zone, boss: boss, esper: esper}, geist, adds) do
    assert target(zone, boss) == geist
    :sys.replace_state(Instance.via_tuple(world, instance), &Pets.dismiss_all(&1, esper))

    assert eventually(fn -> target(zone, boss) == esper end, 3_000),
           "it does not go back to the Esper"

    Process.sleep(700)

    for add <- adds do
      assert %{state: :combat, target_guid: ^esper} = Instance.get_creature(zone, add).ai
    end
  end

  defp target(zone, guid), do: Instance.get_creature(zone, guid).ai.target_guid

  test "a script's aggro spawn attacks the tank, not the Geist its owner fights, and fights on when the Geist goes" do
    %{zone: zone, esper: esper} = ctx = fight([{:creature, [@boss], Boss, nil}])
    geist = geist(ctx)
    :ok = trigger(zone, "GeistAddsBoss", :on_signal, [:add, {@minion, {1014.0, 10.0, 1002.0}}])
    [add] = adds(zone, 1)

    assert target(zone, add) == esper,
           "the add attacks #{inspect(target(zone, add))}, the Geist is #{geist}"

    refute Map.has_key?(Instance.get_creature(zone, add).ai.threat_table, geist)
    geist_goes(ctx, geist, [add])
  end

  test "the creatures a creature summons attack its tank, not the Geist it fights, and fight on when the Geist goes" do
    %{zone: zone, esper: esper} = ctx = fight([])
    geist = geist(ctx)
    :ok = trigger(zone, "GeistAddsCaller", :on_signal, [:summon, @summon])
    adds = adds(zone, 5)

    for add <- adds do
      assert target(zone, add) == esper,
             "an add attacks #{inspect(target(zone, add))}, the Geist is #{geist}"

      refute Map.has_key?(Instance.get_creature(zone, add).ai.threat_table, geist)
    end

    geist_goes(ctx, geist, adds)
  end

  test "with no pet about the add attacks what its owner fights, though others stand nearer" do
    %{zone: zone, esper: esper} = fight([{:creature, [@boss], Boss, nil}])
    :ok = trigger(zone, "GeistAddsBoss", :on_signal, [:add, {@minion, {1014.0, 10.0, 1002.0}}])
    [add] = adds(zone, 1)
    assert target(zone, add) == esper
  end

  test "the tank: the target, or for a pet or a unit that is gone the player with the highest threat" do
    creature = fn target, threat -> %{ai: %{target_guid: target, threat_table: threat}} end
    pet = %{spawn_def: %{pet: %{owner: 1}}, ai: %{target_guid: nil, threat_table: %{}}}
    players = %{1 => %{}, 2 => %{}}

    tank = fn target, threat ->
      Creatures.tank(
        %Creatures{
          creatures: %{10 => creature.(target, threat), 20 => pet, 30 => creature.(nil, %{})}
        },
        10,
        players
      )
    end

    assert tank.(20, %{20 => 750, 1 => 250, 2 => 400}) == 2
    assert tank.(20, %{20 => 750, 1 => 250}) == 1
    assert tank.(99, %{99 => 750, 1 => 250}) == 1
    assert tank.(20, %{20 => 750}) == nil

    # A player it fights stays the tank whatever the threat (a Taunt, a fixate); another creature it fights too.
    assert tank.(1, %{1 => 5, 2 => 400}) == 1
    assert tank.(30, %{30 => 5, 2 => 400}) == 30
    assert tank.(nil, %{1 => 5}) == nil
    assert Creatures.tank(%Creatures{creatures: %{}}, nil, players) == nil
  end
end
