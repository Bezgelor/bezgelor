defmodule BezgelorWorld.Spell.PortableBlackHoleTest do
  @moduledoc """
  Where Portable Black Hole pulls foes, and how far off it reaches (issue 2911, M03).

  By text 767162 the hole does the pulling. The press opens it (88034 at tier 0) at the closest foe it takes, and the
  hole casts its Large Pull (88035, a ForcedMove of kind 9, Spell4AoeTargetConstraints 431: 10 units, 15 m) at that
  foe.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, except: [cast: 3, creature: 2, player: 2]

  alias BezgelorWorld.CombatCase
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}
  alias BezgelorWorld.Zone.Instance

  @pos {1_000.0, 10.0, 1_000.0}
  @press 88_033
  # Tiers 0 to 8.
  @presses [@press | Enum.to_list(88_135..88_142)]
  # The foe the hole opens on, metres in front of the Engineer.
  @hole 10.0

  describe "the pull" do
    test "brings foes to the hole, not to the Engineer, at every tier" do
      center = foe(1, @hole)
      far = foe(2, @hole + 12.0)
      behind = foe(3, -2.0)

      for press <- @presses do
        timed = run(press, [center, far, behind])

        for foe <- [far, behind] do
          assert [to] = moves(timed, foe.guid)

          assert_in_delta flat(to, center.position),
                          1.5,
                          0.01,
                          "Spell4 #{press} did not pull to the hole"

          assert_in_delta flat(to, foe.position), 10.5, 0.01
        end
      end
    end

    test "leaves the foe the hole opened on where it is" do
      center = foe(1, @hole)
      timed = run(@press, [center, foe(2, @hole + 5.0)])
      assert moves(timed, center.guid) == []
    end

    test "does not move a foe immune to crowd control" do
      immune = foe(2, @hole + 5.0, %{cc_immune?: true})
      assert moves(run(@press, [foe(1, @hole), immune]), immune.guid) == []
    end

    test "another pull of the same kind still brings its target to the caster" do
      # Grapple's 36297, a ForcedMove of kind 9 at its target.
      foe = foe(1, @hole)
      assert [to] = moves(run(36_297, [foe], foe.guid), foe.guid)
      assert_in_delta flat(to, @pos), 1.5, 0.01
    end
  end

  test "it reaches 15 m from the hole and the foe's hit radius, on every side" do
    for radius <- [0.0, 1.0, 2.0], side <- [1, -1] do
      reach = 15.0 + radius
      inside = foe(2, @hole + side * (reach - 0.05), %{hit_radius: radius})
      outside = foe(3, @hole + side * (reach + 0.05), %{hit_radius: radius})
      timed = run(@press, [foe(1, @hole), inside, outside])

      assert moves(timed, inside.guid) != [],
             "hit radius #{radius}: #{reach - 0.05} m is in reach"

      assert moves(timed, outside.guid) == [],
             "hit radius #{radius}: #{reach + 0.05} m is out of reach"
    end
  end

  test "it takes ten foes: the one it opened on and the nine nearest to the hole" do
    foes = for n <- 1..12, do: foe(n, @hole + n - 1.0)
    timed = run(@press, foes)
    # The second foe stands within the 1.5 m the pull stops at, but is taken all the same.
    pulled = for f <- foes, moves(timed, f.guid) != [], do: f.guid - 0x4000_0000
    assert pulled == Enum.to_list(2..10)
  end

  test "in a zone, a foe behind the Engineer lands at the hole; the one it opened on and one out of reach stay" do
    {zone, world} = start_zone()
    player = enter_player(zone, 13_412, class: 2, level: 50, position: @pos, health: 1_000_000)

    # The creature's hit radius is 2 m, so the pull takes it up to 17 m from the hole. They do not walk: a foe that
    # closes in during the cast takes the hole with it.
    [center, behind, out] =
      for d <- [@hole, -5.0, @hole + 18.0] do
        guid = spawn_creature(world, ahead(@pos, 0.0, d), level: 50, health: 50_000_000)

        :ok =
          Instance.update_creature(
            zone,
            guid,
            &Map.merge(&1, %{auto_attack: false, script_flags: %{stationary: true}})
          )

        guid
      end

    hole = ahead(@pos, 0.0, @hole)
    CombatCase.cast(zone, player, {:spell4, @press}, center)

    eventually(
      fn -> flat(position(zone, behind), ahead(@pos, 0.0, -5.0)) > 1.0 end,
      5_000,
      "the foe behind the Engineer was not pulled"
    )

    assert_in_delta flat(position(zone, behind), hole),
                    1.5,
                    0.01,
                    "the foe was not pulled to the hole"

    assert flat(position(zone, center), hole) < 0.01
    assert_in_delta flat(position(zone, out), hole), 18.0, 0.01
  end

  defp position(zone, guid), do: CombatCase.creature(zone, guid).entity.position

  defp moves(timed, guid), do: for({_t, {:forced_move, ^guid, to}} <- timed, do: to)

  defp flat({x, _, z}, {px, _, pz}), do: :math.sqrt((x - px) ** 2 + (z - pz) ** 2)

  defp foe(n, distance, extra \\ %{}) do
    Map.merge(
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: ahead(@pos, 0.0, distance),
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 50,
        health: 100_000,
        max_health: 100_000,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true,
        vitals: %{}
      },
      extra
    )
  end

  defp engineer do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 100_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(2, 50),
      alive?: true,
      class: 2,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  # The cast and everything it schedules, in time order: [{time, action}].
  defp run(spell4_id, units, target \\ 0) do
    counter = :counters.new(1, [])

    world = %{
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

    {caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, target_id: target}, engineer(), 0)

    drain(caster, Enum.map(actions, &{0, &1}), [], world)
  end

  defp drain(_caster, [], done, _world), do: Enum.reverse(done)

  defp drain(caster, [{t, action} | rest], done, world) do
    {caster, at, more} =
      case action do
        {:schedule, delay, id} ->
          {caster, more} = Caster.execute(caster, id, engineer(), t + delay, world)
          {caster, t + delay, more}

        {:delayed_cast, delay, request} ->
          {caster, more} = Caster.cast(caster, request, engineer(), t + delay)
          {caster, t + delay, more}

        {:impact, delay, _target, landed, _blocked} ->
          {caster, t + delay, landed}

        _ ->
          {caster, t, []}
      end

    queue = Enum.sort_by(rest ++ Enum.map(more, &{at, &1}), &elem(&1, 0))
    drain(caster, queue, [{t, action} | done], world)
  end
end
