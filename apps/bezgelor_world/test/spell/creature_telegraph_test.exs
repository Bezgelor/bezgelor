defmodule BezgelorWorld.Spell.CreatureTelegraphTest do
  @moduledoc """
  A creature's telegraphs are placed when its cast starts (NF `Spell.Cast`:
  non-player casters' telegraphs at cast start, sent in ServerSpellStart) and
  hit whoever is inside them when the cast executes, so a player who steps
  out of a boss's telegraph during the cast isn't hit. Uses Kraggar's
  Pulverize (Spell4 64925: a 140 degree, 20 m cone and a circle; cast 2.5 s).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.Caster

  @pulverize 64_925
  @pos {0.0, 0.0, 0.0}
  @boss %{
    guid: 0x4000_0100,
    type: :creature,
    entity_type: 0,
    position: @pos,
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 3.0,
    faction: 1264,
    level: 50,
    health: 1_000_000,
    max_health: 1_000_000,
    shield: 0,
    max_shield: 0,
    # Assault and support power, so the damage effect does damage.
    properties: %{35 => 1_000.0, 36 => 1_000.0},
    alive?: true,
    abilities: [],
    action_set: [],
    vitals: %{},
    auras: [],
    class: nil
  }

  defp player(guid, position) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      health: 50_000,
      max_health: 50_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true
    }
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
      end
    }
  end

  # In front of the boss (yaw 0), `distance` away.
  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2, distance)

  test "the telegraphs are placed at cast start and sent in ServerSpellStart" do
    target = player(0x2000_0001, ahead(8.0))

    {caster, actions} =
      Caster.cast(
        Caster.new(),
        %{spell4_id: @pulverize, target_id: target.guid, user_initiated: false},
        @boss,
        0
      )

    assert [%{telegraphs: [_ | _] = telegraphs}] = Map.values(caster.pending)
    assert length(telegraphs) == 2

    [{:to_all, :server_spell_start, with_telegraphs}] =
      for {:to_all, :server_spell_start, _} = a <- actions, do: a

    # A player's cast of the same spell carries none at start.
    {_, player_actions} =
      Caster.cast(
        Caster.new(),
        %{spell4_id: @pulverize, user_initiated: false},
        Map.put(@boss, :type, :player),
        0
      )

    [{:to_all, :server_spell_start, without}] =
      for {:to_all, :server_spell_start, _} = a <- player_actions, do: a

    assert byte_size(with_telegraphs) > byte_size(without)

    if ClientOracle.available?(),
      do: assert(:ok == ClientOracle.accepts?(:server_spell_start, with_telegraphs))
  end

  test "execution hits a player still inside the cone, not one who stepped out" do
    inside = player(0x2000_0001, ahead(8.0))

    {caster, _} =
      Caster.cast(
        Caster.new(),
        %{spell4_id: @pulverize, target_id: inside.guid, user_initiated: false},
        @boss,
        0
      )

    # The boss turned meanwhile; the telegraphs stay where they were placed.
    turned = %{@boss | rotation: {:math.pi(), 0.0, 0.0}}
    actions = execute_all(caster, turned, world([turned, inside]))
    assert Enum.any?(actions, &match?({:damage, 0x2000_0001, _, _}, &1))

    # The same cast, but the player walked 30 m behind the boss.
    {caster, _} =
      Caster.cast(
        Caster.new(),
        %{spell4_id: @pulverize, target_id: inside.guid, user_initiated: false},
        @boss,
        0
      )

    behind = %{inside | position: Telegraph.point_for_telegraph(@pos, -:math.pi() / 2, 30.0)}
    actions = execute_all(caster, @boss, world([@boss, behind]))
    refute Enum.any?(actions, &match?({:damage, 0x2000_0001, _, _}, &1))
  end

  # Girrok's Hurl Boulder: 45260 warns on the target, then proxies 58752 (same area, the damage).
  test "a thrown boulder lands where its warning was drawn, so stepping out of it works" do
    target = player(0x2000_0001, ahead(12.0))
    cast = %{spell4_id: 45_260, target_id: target.guid, target_position: target.position, user_initiated: false}

    {caster, _} = Caster.cast(Caster.new(), cast, @boss, 0)
    stayed = drain(caster, @boss, world([@boss, target]))
    assert Enum.any?(stayed, &match?({:damage, 0x2000_0001, _, _}, &1))

    {caster, _} = Caster.cast(Caster.new(), cast, @boss, 0)
    moved = %{target | position: Telegraph.point_for_telegraph(@pos, 0.0, 12.0)}
    actions = drain(caster, @boss, world([@boss, moved]))
    refute Enum.any?(actions, &match?({:damage, 0x2000_0001, _, _}, &1))
  end

  # Issue 1964 (Gildgrass Manor, Auroria): the XT-9 Probe's Laser Barrage (Spell4 41187, a 4 s
  # cast) places a 2 m circle on its target (TelegraphDamage 2777, targetTypeFlags 2), and every
  # damage row aims at the primary target and the telegraph (targetFlags 0x6). The target was
  # taken as the primary target wherever it stood, so it was hit after leaving the circle.
  @laser_barrage 41_187

  test "a circle cast on a player misses the player who left it" do
    target = player(0x2000_0001, ahead(10.0))
    # As the zone casts it (Zone.CreatureCombat): the circle is placed where the target stands.
    cast = %{
      spell4_id: @laser_barrage,
      target_id: target.guid,
      target_position: target.position,
      user_initiated: false
    }

    {caster, _} = Caster.cast(Caster.new(), cast, @boss, 0)
    stayed = execute_all(caster, @boss, world([@boss, target]))
    assert hits(stayed, target.guid) > 0

    {caster, _} = Caster.cast(Caster.new(), cast, @boss, 0)
    # 6 m to the side of where the circle was drawn: still in range and in sight.
    moved = %{target | position: Telegraph.point_for_telegraph(ahead(10.0), 0.0, 6.0)}
    actions = execute_all(caster, @boss, world([@boss, moved]))
    assert hits(actions, target.guid) == 0
  end

  # GitHub #2911: the target that stands in the circle is listed for each role, and took such a row twice.
  test "a creature's row aimed at the target and the circle hits the target as often as who stands beside them" do
    {target, beside} = {player(0x2000_0001, ahead(10.0)), player(0x2000_0002, ahead(10.5))}
    actions = laser_barrage(@boss, target, beside)

    assert hits(actions, beside.guid) > 0
    assert hits(actions, target.guid) == hits(actions, beside.guid)
  end

  test "such a row of a pet a player owns keeps its two landings on the target" do
    pet = %{@boss | faction: 167} |> Map.put(:owner_guid, 0x2000_0009)
    target = %{@boss | guid: 0x4000_0101, position: ahead(10.0)}
    beside = %{@boss | guid: 0x4000_0102, position: ahead(10.5)}
    actions = laser_barrage(pet, target, beside)

    assert hits(actions, beside.guid) > 0
    assert hits(actions, target.guid) == 2 * hits(actions, beside.guid)
  end

  defp laser_barrage(caster_unit, target, beside) do
    cast = %{
      spell4_id: @laser_barrage,
      target_id: target.guid,
      target_position: target.position,
      user_initiated: false
    }

    {caster, _} = Caster.cast(Caster.new(), cast, caster_unit, 0)
    execute_all(caster, caster_unit, world([caster_unit, target, beside]))
  end

  # Damage to `guid`, landed now or held for the client's timing (`{:impact, ...}`).
  defp hits(actions, guid) do
    Enum.sum(
      for action <- actions do
        case action do
          {:damage, ^guid, _, _} -> 1
          {:impact, _ms, ^guid, landed, _} -> hits(landed, guid)
          _ -> 0
        end
      end
    )
  end

  # Run every pending execution, the proxied casts' included.
  defp drain(caster, unit, world, now \\ 2_100, left \\ 10) do
    case Map.keys(caster.pending) do
      [id | _] when left > 0 ->
        {caster, actions} = Caster.execute(caster, id, unit, now, world)
        actions ++ drain(caster, unit, world, now + 500, left - 1)

      _ ->
        []
    end
  end

  # Pulverize is multiphase (SpellPhase rows): its damage lands in the second
  # execution, 2450 ms in. Run every execution and collect the actions.
  defp execute_all(caster, unit, world, now \\ 0) do
    [id] = Map.keys(caster.pending)
    {caster, actions} = Caster.execute(caster, id, unit, now, world)

    case for({:schedule, delay, ^id} <- actions, do: delay) do
      [delay | _] -> actions ++ execute_all(caster, unit, world, now + delay)
      [] -> actions
    end
  end
end
