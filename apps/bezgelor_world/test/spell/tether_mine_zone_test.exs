defmodule BezgelorWorld.Spell.TetherMineZoneTest do
  @moduledoc """
  The Stalker's Tether Mine (Spell4 38860, level 12) through a running zone: the player places it on
  the ground (ClientMoveToCast's point), the cast is aimed at its field unit there
  (`Spell.FieldUnit`, Creature2 16623), and its SummonTrap row (Spell4Effects 84108) places the
  mine, Creature2 26850, at the field unit for 30 s (`Spell.Traps`, `Zone.Traps`). The first foe
  within 5.2 m sets it off: the player casts 38861 at it, whose Tether (CCStateSet 20, 7.5 s)
  takes one unit within 5 m of the mine (Spell4AoeTargetConstraints 108, `Spell.AoeTargets`). The
  Tether holds that unit within 3 m of the mine (CCStateAdditionalData 193, `Spell.Tether`); the
  spent mine stays while it lasts, its anchor.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.Traps
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  @character_id 4377
  @exile 167
  @tether_mine 38_860
  @tether 38_861
  @mine 26_850
  @cc_tether 20
  # A Moodie (Moodoo Voodoo's), a creature in no pet group.
  @moodie 30_233

  @pos {100.0, 0.0, 100.0}
  # 12 m east of the player: within the mine's 20 m range.
  @point {112.0, 0.0, 100.0}

  setup do
    world_id = 962_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}}
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          _other -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 12,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 900,
      max_health: 900
    }

    character = %BezgelorDb.Schema.Character{
      id: @character_id,
      name: "Tester",
      class: 5,
      race: 1,
      level: 12,
      total_xp: 20_000,
      faction_id: @exile
    }

    :ok = Instance.enter(zone, player, character, fake_connection())
    EntityId.player(@character_id)
  end

  # A creature hostile to the Exile player (faction 170), that doesn't start fights.
  defp spawn_foe(zone, position) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity =
          %{c.entity | health: 1000, max_health: 1000, position: position}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 170, faction2: 170, entity_type: 0})
        |> Map.put(:script_flags, %{passive: true})
      end)

    guid
  end

  defp collect(acc \\ [], wait \\ 1_000) do
    receive do
      {:sent, op, data} -> collect([{op, data} | acc], wait)
    after
      wait -> Enum.reverse(acc)
    end
  end

  # A fixed time, however much is sent meanwhile (`collect/2` waits for `wait` ms of quiet).
  defp collect_for(ms) do
    marker = make_ref()
    Process.send_after(self(), marker, ms)
    drain(marker)
  end

  defp drain(marker) do
    receive do
      {:sent, _op, _data} -> drain(marker)
      ^marker -> :ok
    end
  end

  defp place(zone, guid) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: @tether_mine,
      client_cast_id: 3,
      ground_position: @point
    })

    collect()
  end

  test "the data: Tether Mine's SummonTrap places the mine at the primary target; its spell is the Tether" do
    [row] =
      for e <- BezgelorData.Store.get_spell4_effects(@tether_mine),
          e.effectType == Traps.type(),
          do: e

    assert row.targetFlags == 2

    assert %{
             creature_id: @mine,
             spell4_id: @tether,
             arm_ms: 0,
             duration_ms: 30_000,
             radius: radius
           } =
             Traps.trap(row, %{position: @point}, %{guid: 1}, %{id: @tether_mine})

    assert_in_delta radius, 5.2, 0.001

    # dataBits05: who may set it off. 29445: in none of the class pets' TargetGroups (Prerequisite
    # type 44, NotEqual): an Esper's Geist (32944, group 9023) or a Stalker's clone (35141, 9019)
    # does not; another creature, or a player, does.
    assert %{prerequisite: 29_445} =
             Traps.trap(row, %{position: @point}, %{guid: 1}, %{id: @tether_mine})

    for pet <- [32_944, 35_141, 28_514],
        do:
          refute(
            BezgelorWorld.Spell.Prerequisite.met?(29_445, %{type: :creature, creature_id: pet})
          )

    assert BezgelorWorld.Spell.Prerequisite.met?(29_445, %{type: :creature, creature_id: @moodie})
    assert BezgelorWorld.Spell.Prerequisite.met?(29_445, %{type: :player})

    constraints = BezgelorData.Store.spell4_aoe_target_constraints(@tether)

    assert {constraints.angle, constraints.targetCount, constraints.minRange,
            constraints.maxRange} == {360.0, 1, 0.0, 5.0}
  end

  test "placed at a point: the field unit, then the start aimed at it, then the mine at the point",
       %{zone: zone} do
    guid = enter(zone)
    _ = collect()

    burst = place(zone, guid)
    ops = Enum.map(burst, &elem(&1, 0))

    # The first unit created: the field unit, a Simple entity (10) of Creature2 16623.
    [%{guid: field, entity_type: 10, creature_id: 16_623} | _] =
      for {:server_entity_create, bin} <- burst, do: Decode.entity_create(bin)

    # The unit is in the world before the start names it.
    assert Enum.find_index(ops, &(&1 == :server_entity_create)) <
             Enum.find_index(ops, &(&1 == :server_spell_start))

    [start] =
      for {:server_spell_start, bin} <- burst,
          s = Decode.start(bin),
          s.spell4_id == @tether_mine,
          do: s

    assert start.primary_target_id == field
    assert start.field_position == @point

    # The mine: a second unit, at the point, on the player's faction, for 30 s.
    [mine] =
      for {:server_entity_create, bin} <- burst,
          %{guid: g, creature_id: @mine} <- [Decode.entity_create(bin)],
          do: g

    assert %{entity: %{creature_id: @mine, position: position}, spawn_def: %{trap: ^guid}} =
             Instance.get_creature(zone, mine)

    assert position == @point

    assert %{^mine => %{owner: ^guid, spell4_id: @tether, expires_at: expires}} =
             :sys.get_state(via(zone)).traps

    assert is_integer(expires)

    if ClientOracle.available?() do
      for {op, bin} <- burst,
          op in [:server_entity_create, :server_spell_start, :server_spell_go],
          do: assert({^op, :ok} = {op, ClientOracle.accepts?(op, bin)})
    end

    # The cast ends (instant: its Finish follows the Go), and the field unit with it; the mine stays.
    all =
      Enum.map(burst ++ collect([], 1_000), fn
        {:server_entity_destroy, <<g::little-32, _::bits>>} -> {:destroy, g}
        {op, _} -> op
      end)

    finish = Enum.find_index(all, &(&1 == :server_spell_finish))
    assert finish != nil and finish < Enum.find_index(all, &(&1 == {:destroy, field}))
    assert Instance.get_creature(zone, field) == nil
    assert %{entity: %{creature_id: @mine}} = Instance.get_creature(zone, mine)
  end

  @tag timeout: 60_000
  test "a foe that walks into the mine is tethered to it; one out of reach is not; the mine goes with the tether",
       %{zone: zone} do
    guid = enter(zone)
    far = spawn_foe(zone, {130.0, 0.0, 100.0})
    _ = collect()

    burst = place(zone, guid)

    [mine] =
      for {:server_entity_create, bin} <- burst,
          %{guid: g, creature_id: @mine} <- [Decode.entity_create(bin)],
          do: g

    # Nobody near: it waits.
    _ = collect([], 600)
    assert Instance.get_creature(zone, mine)

    # A foe walks in, 2 m from the mine.
    foe = spawn_foe(zone, {114.0, 0.0, 100.0})
    burst = collect([], 1_500)

    [start] =
      for {:server_spell_start, bin} <- burst,
          s = Decode.start(bin),
          s.spell4_id == @tether,
          do: s

    assert start.caster_id == guid
    assert start.field_position == @point

    # The mine is spent, not gone: the tether is measured from it.
    refute List.keyfind(burst, :server_entity_destroy, 0)
    assert Instance.get_creature(zone, mine)
    assert %{^mine => %{spent: true}} = :sys.get_state(via(zone)).traps

    tethered = Instance.get_creature(zone, foe)

    assert [%{tether: tether}] =
             for(
               a <- Map.values(tethered.auras),
               a.cc_state == @cc_tether and a.spell4_id == @tether,
               do: a
             )

    assert %{anchor_id: ^mine, anchor_position: @point, length: 3.0} = tether

    assert Map.get(Instance.get_creature(zone, far), :auras, %{})
           |> Map.values()
           |> Enum.all?(&(&1.cc_state != @cc_tether))

    if ClientOracle.available?() do
      for {op, bin} <- burst,
          op in [:server_spell_start, :server_spell_go, :server_entity_cc_state_set],
          do: assert({^op, :ok} = {op, ClientOracle.accepts?(op, bin)})
    end

    # It goes after the player, 14 m west of it: no farther than 3 m from the mine while tethered.
    # (Looked at after 2 s, well before the Tether's 7.5 s are up.)
    # By the zone's own function: it stops a creature that is on a stroll where it is (a stroll's end is
    # its position from the start, so a fight set by hand would leave it there, out of the hold).
    :sys.replace_state(via(zone), fn state ->
      now = System.monotonic_time(:millisecond)
      %{state | zone_creatures: Creatures.enter_combat(state.zone_creatures, foe, guid, now)}
    end)

    assert %{ai: %{state: :combat}} = Instance.get_creature(zone, foe)
    collect_for(2_000)
    {x, _, _} = position = Instance.get_creature(zone, foe).entity.position
    assert distance(position, @point) <= 3.0 + 0.01
    assert x < 113.0

    # The Tether's 7.5 s run out: the mine goes, and the foe is free to close in.
    assert_receive {:sent, :server_entity_destroy, <<^mine::little-32, _::bits>>}, 7_000
    assert Instance.get_creature(zone, mine) == nil
    _ = collect([], 2_000)
    assert distance(Instance.get_creature(zone, foe).entity.position, @point) > 3.5
  end

  defp distance({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))

  test "a foe on a stroll that the mine catches before a fight stops there", %{zone: zone} do
    guid = enter(zone)
    _ = collect()
    _ = place(zone, guid)
    foe = spawn_foe(zone, {114.0, 0.0, 100.0})
    goal = {104.5, 0.0, 100.0}

    # It walks past the mine to 7.5 m beyond it, 2 m a second (a stroll's end is its position from the start).
    :ok =
      Instance.update_creature(zone, foe, fn c ->
        now = System.monotonic_time(:millisecond)
        path = [{114.0, 0.0, 100.0}, goal]
        ai = AI.start_wander(%{c.ai | wander_enabled: false}, path, 4_750, now)
        %{c | ai: ai, entity: %{c.entity | position: goal}}
      end)

    collect_for(5_500)
    c = Instance.get_creature(zone, foe)
    assert Enum.any?(c.auras, fn {_, aura} -> aura.cc_state == @cc_tether end)
    assert c.ai.state != :combat
    assert distance(c.entity.position, @point) <= 3.0 + 0.01
  end

  test "the mine goes when its 30 s are up" do
    cs = Creatures.new(1)
    state = %{zone_creatures: cs, traps: %{}}

    trap = %{
      creature_id: @mine,
      spell4_id: @tether,
      source_spell4_id: @tether_mine,
      position: @point,
      yaw: 0.0,
      arm_ms: 0,
      radius: 5.2,
      duration_ms: 30_000
    }

    {state, mine} =
      BezgelorWorld.Zone.Traps.summon(state, 7, trap, now: 0, faction: @exile, level: 12)

    assert mine
    no_foe = fn _owner, _pos, _radius, _prerequisite -> nil end

    {state, []} = BezgelorWorld.Zone.Traps.tick(state, 29_999, no_foe)
    assert Map.has_key?(state.zone_creatures.creatures, mine)

    {state, []} = BezgelorWorld.Zone.Traps.tick(state, 30_000, no_foe)
    refute Map.has_key?(state.zone_creatures.creatures, mine)
    assert state.traps == %{}
  end

  defp via({zone_id, instance_id}), do: Instance.via_tuple(zone_id, instance_id)
end
