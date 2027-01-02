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

  # The hole's damage row (230481 at tier 0) ticks every second for its 6 s on the foes in its 6 m circle.
  describe "the damage" do
    test "takes the foes the pull brings into the hole, at every tier" do
      center = foe(1, @hole)
      near = foe(2, @hole + 4.0)
      pulled = foe(3, @hole + 13.0)
      # (behind the Engineer: the press's lane begins 1 m ahead of them, so it touches a foe who stands on them)
      behind = foe(4, @hole - 12.0)
      out = foe(5, @hole + 17.0)

      for press <- @presses do
        timed = run(press, [center, near, pulled, behind, out])

        for foe <- [center, near],
            do: assert(ticks(timed, foe) == Enum.to_list(1_000..6_000//1_000))

        for foe <- [pulled, behind] do
          # The pull lands after the hole's first look (250 ms), so the second one finds them.
          assert ticks(timed, foe) == Enum.to_list(1_500..5_500//1_000),
                 "Spell4 #{press}: a foe pulled into the hole took ticks at #{inspect(ticks(timed, foe))}"
        end

        assert ticks(timed, out) == [], "Spell4 #{press} damaged a foe out of its reach"
      end
    end

    test "is where the closest foe stands whom the press's lane touches, one against the Engineer too" do
      close = foe(1, 0.2)
      center = foe(2, @hole)
      timed = run(@press, [close, center])

      assert ticks(timed, close) == Enum.to_list(1_000..6_000//1_000)
      assert [to] = moves(timed, center.guid)
      assert_in_delta flat(to, close.position), 1.5, 0.01
    end

    test "ends for a foe who leaves, and begins again when they come back" do
      center = foe(1, @hole)

      leaves = fn t ->
        [center, foe(2, if(t in 2_600..4_099, do: @hole + 20.0, else: @hole + 3.0))]
      end

      timed = run_from_opening(leaves)
      assert ticks(timed, center) == Enum.to_list(1_000..6_000//1_000)
      assert ticks(timed, foe(2, 0.0)) == [1_000, 2_000, 5_250]
    end

    test "stays where the hole opened when the foe it opened on walks off" do
      walks = fn t ->
        [
          foe(1, if(t >= 1_600, do: @hole + 30.0, else: @hole)),
          foe(2, @hole + 31.0),
          foe(3, @hole + 2.0)
        ]
      end

      timed = run_from_opening(walks)
      assert ticks(timed, foe(1, 0.0)) == [1_000]
      assert ticks(timed, foe(2, 0.0)) == [], "the hole followed the foe it opened on"
      assert ticks(timed, foe(3, 0.0)) == Enum.to_list(1_000..6_000//1_000)
    end

    # Spell4AoeTargetConstraints 665: 4 units, the closest.
    test "takes four foes at a time, who keep their places; a dead foe's place goes to another" do
      foes = fn t ->
        for n <- 1..6 do
          foe(
            n,
            @hole + n - 1.0,
            if(n == 3 and t >= 2_100, do: %{health: 0, alive?: false}, else: %{})
          )
        end
      end

      timed = run_from_opening(foes)

      for n <- [1, 2, 4],
          do: assert(ticks(timed, foe(n, 0.0)) == Enum.to_list(1_000..6_000//1_000))

      assert ticks(timed, foe(3, 0.0)) == [1_000, 2_000]

      assert [ticks(timed, foe(5, 0.0)), ticks(timed, foe(6, 0.0))] |> Enum.sort() ==
               [[], [3_250, 4_250, 5_250]]
    end

    test "is not dealt to a friendly unit who walks in, nor to a foe who comes when the hole is gone" do
      units = fn t ->
        inside = if t >= 1_000, do: @hole + 1.0, else: @hole + 30.0

        [
          foe(1, @hole),
          foe(2, inside, %{faction: 166}),
          foe(3, if(t >= 6_000, do: @hole, else: @hole + 30.0))
        ]
      end

      timed = run_from_opening(units)
      assert ticks(timed, foe(1, 0.0)) != []
      assert ticks(timed, foe(2, 0.0)) == []
      assert ticks(timed, foe(3, 0.0)) == []
    end

    # From tier 4 the foes in the hole are marked too (Proc rows 231493 to 231497). Tier 4's row has 6 s of its own.
    test "comes with the tier 4 mark, which ends with the hole for a foe pulled in" do
      pulled = foe(2, @hole + 13.0)

      for press <- 88_138..88_142 do
        timed = run(press, [foe(1, @hole), pulled])
        opened = opened_at(timed)

        assert [{at, aura}] =
                 for(
                   {t, {:apply_aura, guid, %{type: 14} = aura}} <- timed,
                   guid == pulled.guid,
                   do: {t, aura}
                 )

        assert at + aura.duration == opened + 6_000, "Spell4 #{press}: the mark outlasts the hole"
      end
    end
  end

  test "in a zone, a foe pulled into the hole loses health each second; one who is out of reach loses none" do
    {zone, world} = start_zone()
    player = enter_player(zone, 13_413, class: 2, level: 50, position: @pos, health: 1_000_000)
    full = 50_000_000

    foes =
      for d <- [@hole, @hole + 13.0, @hole + 19.0] do
        guid = spawn_creature(world, ahead(@pos, 0.0, d), level: 50, health: full)

        :ok =
          Instance.update_creature(
            zone,
            guid,
            &Map.merge(&1, %{auto_attack: false, script_flags: %{stationary: true}})
          )

        guid
      end

    CombatCase.cast(zone, player, {:spell4, @press}, hd(foes))

    # Each foe's health, looked at every 50 ms until well after the hole is gone.
    seen =
      for _ <- 1..150 do
        Process.sleep(50)
        for guid <- foes, do: CombatCase.creature(zone, guid).entity.health
      end

    [center, pulled, out] =
      for n <- 0..2,
          do: [full | Enum.map(seen, &Enum.at(&1, n))] |> Enum.dedup() |> length() |> Kernel.-(1)

    assert center == 6
    assert pulled == 5, "the foe pulled into the hole took #{pulled} ticks"
    assert out == 0

    eventually(fn -> zone_state(zone).player_info[player].caster.finishing == %{} end)
  end

  defp position(zone, guid), do: CombatCase.creature(zone, guid).entity.position

  # The press with `units` given by the time since the hole opened (its flight comes first).
  defp run_from_opening(units) do
    opened = opened_at(run(@press, units.(0)))
    run(@press, fn t -> units.(t - opened) end)
  end

  # When the hole opened: its first damage aura.
  defp opened_at(timed),
    do: Enum.find_value(timed, fn {t, action} -> damage_aura?(action) && t end)

  defp damage_aura?({:apply_aura, _guid, %{type: 8, periodic: _}}), do: true
  defp damage_aura?(_action), do: false

  # When `foe` takes the hole's damage, in ms after the hole opened: each aura's ticks up to its end or its removal.
  defp ticks(timed, %{guid: guid}) do
    opened = opened_at(timed)

    for {t, {:apply_aura, ^guid, aura} = action} <- timed,
        damage_aura?(action),
        gone = for({at, {:remove_auras, ^guid, _, _, _}} <- timed, at > t, do: at),
        at <- (t + aura.periodic.tick_ms)..(t + aura.duration)//aura.periodic.tick_ms,
        Enum.all?(gone, &(at < &1)),
        do: at - opened
  end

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

  # The cast and everything it schedules, in time order: [{time, action}]. `units` are the units there, or a function of
  # the time that gives them; a unit the pull moved stands where it landed.
  defp run(spell4_id, units, target \\ 0) do
    counter = :counters.new(1, [])

    world = %{
      units: if(is_function(units), do: units, else: fn _t -> units end),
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

  # The units at `t`: one the pull moved is where it landed, unless it has walked since.
  defp world_at(world, t, done) do
    units =
      for unit <- world.units.(t) do
        with {at, {_, _, to}} <-
               Enum.find(
                 done,
                 &match?({_t, {:forced_move, guid, _to}} when guid == unit.guid, &1)
               ),
             true <-
               Enum.any?(
                 world.units.(at),
                 &(&1.guid == unit.guid and &1.position == unit.position)
               ) do
          %{unit | position: to}
        else
          _ -> unit
        end
      end

    Map.merge(world, %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end
    })
  end

  defp drain(_caster, [], done, _world), do: Enum.reverse(done)

  defp drain(caster, [{t, action} | rest], done, world) do
    {caster, at, more} =
      case action do
        {:schedule, delay, id} ->
          {caster, more} =
            Caster.execute(caster, id, engineer(), t + delay, world_at(world, t + delay, done))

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
