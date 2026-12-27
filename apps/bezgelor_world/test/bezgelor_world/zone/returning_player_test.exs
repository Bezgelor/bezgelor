defmodule BezgelorWorld.Zone.ReturningPlayerTest do
  @moduledoc """
  A change of world gives a player their other unit id, a reload of the same instance too (the wake at a
  Holo-Crypt). What the zone keeps for the player while they are away is theirs again under the new id
  (`BezgelorWorld.Zone.ReturningPlayer`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{AI, EntityId}
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.Zone.{Creatures, Loot, ReturningPlayer, Scripts}

  defmodule Keeper do
    @moduledoc "Keeps a visit per player over their absence, and a timer that names them."
    use BezgelorWorld.Script, map: 999_983

    alias BezgelorWorld.Script.Context

    @impl true
    def on_add_to_map(%{type: :player, guid: guid}, ctx) do
      state = Context.state(ctx) || %{}
      visits = Map.get(state, :visits, %{})

      first =
        if is_map_key(visits, guid),
          do: [],
          else: [{:timer, {:late, guid}, 1_200, %{player: guid}}]

      {first, Map.put(state, :visits, Map.update(visits, guid, 1, &(&1 + 1)))}
    end

    def on_add_to_map(_unit, _ctx), do: :ok

    @impl true
    def on_timer({:late, name}, %{player: data}, ctx),
      do: {[], Map.put(Context.state(ctx), :fired, {name, data})}
  end

  describe "rename/3" do
    test "whole ids in every kind of term, and nothing else" do
      {old, new} = {EntityId.player(5), EntityId.player(6)}

      assert ReturningPlayer.rename({:skug, old}, old, new) == {:skug, new}
      assert ReturningPlayer.rename([1, old, [old]], old, new) == [1, new, [new]]
      assert ReturningPlayer.rename(%{old => %{by: old}}, old, new) == %{new => %{by: new}}
      assert ReturningPlayer.rename(MapSet.new([old, 3]), old, new) == MapSet.new([new, 3])

      event = %PublicEvent{id: 444, members: %{old => 5}}

      assert ReturningPlayer.rename(event, old, new) == %PublicEvent{
               id: 444,
               members: %{new => 5}
             }

      for other <- [old + 1, old * 2, old / 1, "#{old}", {old * 16}],
          do: assert(ReturningPlayer.rename(other, old, new) === other)
    end

    test "an id a function closed over is not reached (a script must not keep one over an absence)" do
      {old, new} = {EntityId.player(5), EntityId.player(6)}
      renamed = ReturningPlayer.rename(%{who: fn -> old end}, old, new)
      assert renamed.who.() == old
    end
  end

  test "a matching counter, group id or run seed stays unchanged on return" do
    old = EntityId.player(79)
    new = EntityId.other(old)
    friend = EntityId.player(80)
    aura = %{caster_guid: old, cast_key: {old, old}, cast_id: old, effect_unique_id: old}
    event = %PublicEvent{id: 1, members: %{old => 79}, definition: %{seed: old}}
    drop = %{owner: old, members: [old], group_id: old}

    state = %{
      player_info: %{friend => %{auras: %{old => aura}}},
      public_events: %{events: %{1 => event}, runs: %{1 => %{seed: old}}},
      loot: %Loot{drops: %{1 => drop}, round_robin: %{old => 1}}
    }

    result = state |> ReturningPlayer.left(old) |> ReturningPlayer.returned(new)
    updated = %{aura | caster_guid: new, cast_key: {new, old}}
    assert result.player_info[friend].auras == %{old => updated}
    assert result.public_events.events[1] == %{event | members: %{new => 79}}
    assert result.public_events.runs == state.public_events.runs
    assert result.loot.drops[1] == %{drop | owner: new, members: [new]}
    assert result.loot.round_robin == state.loot.round_robin
  end

  describe "a zone" do
    setup do
      id = 900_000 + System.unique_integer([:positive])
      zone = start_zone(scripts: [{:map, :all, Keeper, nil}])
      guid = enter(zone, connection(), id: id, position: {0.0, 0.0, 0.0})
      {:ok, id: id, zone: zone, guid: guid}
    end

    # The player's world change into the instance they are in (`BezgelorProtocol.Teleport`).
    defp reload(zone, id, guid) do
      {:ok, _entity, _spells} = Instance.transfer_out(zone, guid, true)
      new = EntityId.next_player(id)
      assert enter(zone, connection(), id: id, position: {0.0, 0.0, 0.0}) == new
      new
    end

    defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

    test "keeps a script's visit and the timer on its way for a player who reloads it", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      new = reload(zone, id, guid)
      assert new != guid
      assert %{visits: %{^new => 2} = visits} = script_state(zone, "Keeper")
      assert map_size(visits) == 1
      assert eventually(fn -> script_state(zone, "Keeper")[:fired] == {new, new} end, 4_000)
    end

    test "keeps the fight with a creature: the credit for it, its threat and its target", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      {:ok, creature} = Instance.spawn_creature(zone, 1, {10.0, 0.0, 10.0})
      damage(zone, creature, guid, 1)
      ai = & &1.zone_creatures.creatures[creature].ai

      # One picture of the zone: the one in which the player is in the fight.
      picture =
        eventually(
          fn ->
            state = state(zone)
            fight = ai.(state)
            if guid in AI.get_combat_participants(fight) and fight.target_guid == guid, do: state
          end,
          3_000
        )

      assert picture, "the creature did not fight the player"
      assert is_map_key(ai.(picture).threat_table, guid)

      {state, new} = returned(picture, id, guid)
      assert AI.get_combat_participants(ai.(state)) |> Enum.to_list() == [new]
      assert Map.keys(ai.(state).threat_table) == [new]
      assert ai.(state).target_guid == new
    end

    defp returned(state, id, guid) do
      new = change_unit_id(id)
      {state |> ReturningPlayer.left(guid) |> ReturningPlayer.returned(new), new}
    end

    defp marked(state, unit, marks),
      do:
        update_in(
          state.zone_creatures,
          &Creatures.update(&1, unit, fn c -> Map.merge(c, marks) end)
        )

    test "keeps the units that are the player's alone, and what they uncovered, used and may loot",
         %{
           id: id,
           zone: zone,
           guid: guid
         } do
      other = EntityId.player(id + 1)

      [stash, wurm, probe, theirs] =
        for n <- 0..3, do: spawned(zone, {200.0 + 10 * n, 0.0, 200.0})

      expires = System.monotonic_time(:millisecond) + 600_000
      drop = %{id: 1, members: [guid, other], can_loot: MapSet.new([guid])}

      {state, new} =
        state(zone)
        |> marked(stash, %{spawn_def: %{only_for: guid}})
        |> marked(wurm, %{spawn_def: %{ore_wurm: %{tunnel_world: 1, dug_up_by: guid}}})
        |> marked(probe, %{spawn_def: %{relic_probe: %{tier: 1, gatherer: guid}}})
        |> marked(theirs, %{spawn_def: %{only_for: other}})
        |> Map.put(:loot, %{Loot.new() | drops: %{1 => drop}})
        |> Map.put(:discovery_stashes, %{stash => %{owner: guid, tier: 1}})
        |> Map.put(:uncovered_discoveries, %{guid => %{77 => expires}})
        |> Map.put(:event_units, %{guid => [{4431, 77, expires}], other => []})
        |> returned(id, guid)

      spawn_def = &state.zone_creatures.creatures[&1].spawn_def
      assert spawn_def.(stash).only_for == new
      assert spawn_def.(wurm).ore_wurm.dug_up_by == new
      assert spawn_def.(probe).relic_probe.gatherer == new
      assert spawn_def.(theirs).only_for == other

      assert state.loot.drops == %{
               1 => %{id: 1, members: [new, other], can_loot: MapSet.new([new])}
             }

      assert state.discovery_stashes == %{stash => %{owner: new, tier: 1}}
      assert state.uncovered_discoveries == %{new => %{77 => expires}}
      assert state.event_units == %{new => [{4431, 77, expires}], other => []}
    end

    test "keeps the player's effects on others, a unit busy with them and an add fixed on them",
         %{
           id: id,
           zone: zone,
           guid: guid
         } do
      friend = enter(zone, connection(), id: id + 1, position: {5.0, 0.0, 0.0})
      [held, busy, fixed] = for n <- 0..2, do: spawned(zone, {200.0 + 10 * n, 0.0, 200.0})
      auras = %{1 => %{caster_guid: guid}}

      {state, new} =
        state(zone)
        |> marked(held, %{auras: auras})
        |> update_in([:zone_creatures], &%{&1 | aura_holders: MapSet.new([held])})
        |> marked(busy, %{busy: true, busy_by: guid})
        |> marked(fixed, %{fixate: {guid, 99}})
        |> put_in([:player_info, friend, :auras], auras)
        |> returned(id, guid)

      assert state.zone_creatures.creatures[held].auras == %{1 => %{caster_guid: new}}
      assert state.player_info[friend].auras == %{1 => %{caster_guid: new}}
      refute Creatures.busy?(state.zone_creatures, busy, new)
      assert Creatures.busy?(state.zone_creatures, busy, guid)
      assert state.zone_creatures.creatures[fixed].fixate == {new, 99}
    end

    defp spawned(zone, position) do
      {:ok, unit} = Instance.spawn_creature(zone, 1, position)
      unit
    end

    # A connection that is lost and not timed out yet, or a second client: the character that enters on another
    # one after a change of world has the other id.
    test "has one unit of a character, whichever connection it came on", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      first = connection()
      id = id + 2
      old = enter(zone, first, id: id, position: {3.0, 0.0, 0.0})

      # (The test's connection hands on its packets one by one, each checked by the client oracle when there is
      # one: read up to the unit's create, so that its destroy is not looked for behind older packets.)
      assert_receive {:sent, :server_entity_create, <<^old::little-32, _::bitstring>>, _}, 3_000
      new = change_unit_id(id)
      assert enter(zone, connection(), id: id, position: {3.0, 0.0, 0.0}) == new

      assert Instance.get_entity(zone, old) == :error
      assert {:ok, _} = Instance.get_entity(zone, new)
      assert Enum.sort(Map.keys(state(zone).player_info)) == Enum.sort([guid, new])
      # The other players' clients let the first unit go.
      assert_receive {:sent, :server_entity_destroy, <<^old::little-32, _::bitstring>>, _}, 1_000
      # And the first connection's end takes nobody out.
      assert Instance.leave_status(zone, old, first) == :error
    end

    test "a timer names two players who both came back by the ids they have now" do
      {a, b} = {EntityId.player(5), EntityId.player(6)}
      {a2, b2} = {EntityId.other(a), EntityId.other(b)}
      scripts = Scripts.new() |> Scripts.rename_player(a, a2) |> Scripts.rename_player(b, b2)

      assert Scripts.current(scripts, {{:late, a}, %{from: b, to: [a, 3]}}) ==
               {{:late, a2}, %{from: b2, to: [a2, 3]}}
    end

    test "leaves a round trip alone: out and back is the same id", %{
      id: id,
      zone: zone,
      guid: guid
    } do
      {:ok, _entity, _spells} = Instance.transfer_out(zone, guid)
      EntityId.next_player(id)
      assert EntityId.next_player(id) == guid
      assert enter(zone, connection(), id: id, position: {0.0, 0.0, 0.0}) == guid
      assert %{visits: %{^guid => 2}} = script_state(zone, "Keeper")
      assert state(zone).scripts.renamed == %{}
    end

    test "two characters separated by bit 27 keep their own visits through reloads", %{
      id: id,
      zone: zone,
      guid: first
    } do
      high = id + 0x0800_0000
      second = enter(zone, connection(), id: high)
      refute first == second
      other = reload(zone, id, first)
      assert %{visits: visits} = script_state(zone, "Keeper")
      assert visits == %{other => 2, second => 1}

      next = reload(zone, high, second)
      assert reload(zone, id, other) == first
      assert %{visits: visits} = script_state(zone, "Keeper")
      assert visits == %{first => 3, next => 2}
      assert state(zone).player_info[first].character.id == id
      assert state(zone).player_info[next].character.id == high
      assert reload(zone, high, next) == second
      assert %{visits: visits} = script_state(zone, "Keeper")
      assert visits == %{first => 3, second => 3}
    end

    test "a second reload renames back", %{id: id, zone: zone, guid: guid} do
      new = reload(zone, id, guid)
      assert reload(zone, id, new) == guid
      assert %{visits: visits} = script_state(zone, "Keeper")
      assert visits == %{guid => 3}
      assert state(zone).scripts.renamed == %{new => guid}
    end
  end

  describe "the Wishing Well" do
    @skug_tag :skug

    test "what a wish brought stays with a player who reloads the residence, and goes when they leave it" do
      id = 920_000 + System.unique_integer([:positive])
      zone = start_zone(scripts: [{:map, :all, BezgelorWorld.Scripts.Housing.WishingWell, nil}])
      guid = enter(zone, connection(), id: id, position: {0.0, 0.0, 0.0})
      [%{name: name}] = script_list(zone)
      trigger(zone, name, :on_signal, [:wish, %{player: guid, wish: :love, roll: 0.1}])
      assert eventually(fn -> brought(zone, guid) != [] end, 3_000)
      [skug] = brought(zone, guid)

      new = reload(zone, id, guid)
      assert brought(zone, guid) == []
      assert brought(zone, new) == [skug]

      assert {:ok, _entity, _spells} = Instance.transfer_out(zone, new)

      assert eventually(
               fn -> brought(zone, new) == [] and Instance.get_creature(zone, skug) == nil end,
               3_000
             )

      assert script_errors(zone) == []
    end

    defp brought(zone, guid) do
      [instance] = Map.values(state(zone).scripts.instances)
      Map.get(instance.spawned, {@skug_tag, guid}, [])
    end
  end

  test "a timer's message is read with the ids the players have now" do
    {old, new} = {EntityId.player(5), EntityId.player(6)}
    scripts = Scripts.rename_player(Scripts.new(), old, new)

    assert Scripts.current(scripts, {{:late, old}, %{player: old}}) ==
             {{:late, new}, %{player: new}}
  end
end
