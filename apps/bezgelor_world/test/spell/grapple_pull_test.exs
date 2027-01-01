defmodule BezgelorWorld.Spell.GrapplePullTest do
  @moduledoc """
  The Warrior's Grapple pulls its target (issue 1235: "Grapple does not pull enemies; it only
  roots them").

  Client data: Grapple (Spell4Base 18363; Spell4 32132, tiers 2-9 49507-49514) has, on its
  target, a Damage row (500 ms), a CCStateSet row of state 18 (Pull, instant, 266 ms) whose
  `dataBits07` names CCStateAdditionalData 72, and a CCStateSet row of state 2 (Root, 1.2 s at
  532 ms). It has no ForcedMove row of its own. CCStateAdditionalData 72 (`ccStatesId` 18) names
  in `dataInt00` Spell4 36297 "[TEST] Generic 20 meter Pull", whose one row is a ForcedMove of
  kind 9 (to the caster) on its target, 266 ms. The client's CC apply (WildStar64.exe 1.7.8,
  0x14045de60) has no case for Knockback, Pushback or Pull, so the move is the server's.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Unit}
  alias BezgelorWorld.Zone.Creatures

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @grapple 18_363
  @warrior 1
  @root 2

  defp player do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 7,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(@warrior, 7) |> Map.put(36, 100.0) |> Map.put(35, 100.0),
      alive?: true,
      class: @warrior,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, distance)

  defp creature(position, extra \\ %{}) do
    Map.merge(
      %{
        guid: 0x4000_0001,
        type: :creature,
        entity_type: 0,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 7,
        health: 5_000,
        max_health: 5_000,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true,
        vitals: %{}
      },
      extra
    )
  end

  defp world(units) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        0, _total -> 0
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  # Cast, then run every scheduled execution and delayed proxy in time order (as
  # stalker_pounce_test does). Returns [{time, action}].
  defp run(request, unit, units) do
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    drain(caster, unit, Enum.map(actions, &{0, &1}), [], world(units))
  end

  defp drain(_caster, _unit, [], done, _world), do: Enum.reverse(done)

  defp drain(caster, unit, [{t, action} | rest], done, world) do
    case action do
      {:schedule, delay, id} ->
        {caster, more} = Caster.execute(caster, id, unit, t + delay, world)
        queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world)

      {:delayed_cast, delay, request} ->
        {caster, more} = Caster.cast(caster, request, unit, t + delay)
        queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world)

      {:impact, delay, _target, landed, _blocked} ->
        queue = Enum.sort_by(rest ++ Enum.map(landed, &{t + delay, &1}), &elem(&1, 0))
        drain(caster, unit, queue, [{t, action} | done], world)

      _ ->
        drain(caster, unit, rest, [{t, action} | done], world)
    end
  end

  defp moves(timed, guid), do: for({_t, {:forced_move, ^guid, to}} <- timed, do: to)

  defp cc_states(timed, guid),
    do: for({_t, {:apply_aura, ^guid, %{cc_state: cc}}} <- timed, do: cc)

  defp flat({x, _, z}, {px, _, pz}), do: :math.sqrt((x - px) ** 2 + (z - pz) ** 2)

  test "Grapple pulls a creature 15 m away to the Warrior, then roots it (issue 1235)" do
    unit = player()
    target = creature(ahead(15.0))

    timed = run(%{spell4_base_id: @grapple, target_id: target.guid}, unit, [target])

    # Moved toward the caster: it ends next to the Warrior, not where it stood.
    assert [to] = moves(timed, target.guid)
    assert flat(to, @pos) < 3.0
    assert flat(to, target.position) > 12.0
    # The Root still lands after the pull.
    assert @root in cc_states(timed, target.guid)
  end

  test "the Root lands at its own 532 ms, after the pull (266 ms), for 1200 ms" do
    unit = player()
    target = creature(ahead(15.0))

    timed = run(%{spell4_base_id: @grapple, target_id: target.guid}, unit, [target])

    assert [{532, 1_200}] =
             for(
               {t, {:apply_aura, g, %{cc_state: @root, duration: d}}} <- timed,
               g == target.guid,
               do: {t, d}
             )
  end

  test "Grapple pulls nothing when the target's interrupt armor blocks the Pull" do
    unit = player()
    target = creature(ahead(15.0), %{interrupt_armor: 2})

    timed = run(%{spell4_base_id: @grapple, target_id: target.guid}, unit, [target])

    assert moves(timed, target.guid) == []
  end

  # Issue 2577 (report 3113): Grapple on a Whimlarch Tree (Creature2 29503, CreationTypeEnum 5,
  # "Galeras Tree - Harvesting - Woodcutting - Tier 2") pulled the tree to the Warrior. Hitting a
  # gathering node is how it is gathered (`Zone.Harvest`), but a HarvestUnit is a fixed object
  # (Creature2 has no movement for it), so no push or pull moves it.
  test "Grapple does not move a gathering node (issue 2577)" do
    unit = player()
    tree = creature(ahead(5.0), %{entity_type: 5, creature_id: 29_503, faction: 995})

    timed = run(%{spell4_base_id: @grapple, target_id: tree.guid}, unit, [tree])

    assert moves(timed, tree.guid) == []
  end

  # GitHub #1298: a city's Holo-Target never walks, so one that was pushed stayed where it landed, in the ground.
  test "a Holo-Target and a training dummy keep their place, one a script runs does not" do
    spawned = fn extra ->
      {{:ok, guid}, cs} =
        Creatures.spawn_dynamic(
          Creatures.new(51),
          Map.merge(
            %{
              creature_id: 65_806,
              position: Tuple.to_list(ahead(15.0)),
              faction1: 171,
              faction2: 171
            },
            extra
          )
        )

      cs.creatures[guid]
    end

    pulled? = fn c ->
      target = %{Unit.from_creature(c) | interrupt_armor: 0}
      timed = run(%{spell4_base_id: @grapple, target_id: target.guid}, player(), [target])
      moves(timed, target.guid) != []
    end

    refute pulled?.(spawned.(%{}))
    refute pulled?.(spawned.(%{creature_id: 50_715, training_dummy: true}))
    assert pulled?.(Map.put(spawned.(%{}), :script_flags, %{}))
  end
end
