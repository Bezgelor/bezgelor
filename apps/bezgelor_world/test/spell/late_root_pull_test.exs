defmodule BezgelorWorld.Spell.LateRootPullTest do
  @moduledoc """
  A spell that pulls and then roots does so in that order (issue 2911, S42).

  Client data. Collapse (Spell4Base 23705) has a CCStateSet row of state 18 (Pull) with no delay, whose
  CCStateAdditionalData 28 names Spell4 72356 "Generic Pull - 10m": a ForcedMove of kind 3 over 10 m.
  From tier 4 (59963, the tables' tier 5) it has a CCStateSet row of state 2 (179488: Root, 1500 ms, at
  700 ms; text 514622 "Root foes for 1.5s"). Grapple (32132) pulls at 266 ms and roots for 1200 ms at
  532 ms. Before, Collapse's foes only walked to the Stalker, and both Roots were on from the cast.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, except: [cast: 3, creature: 2, player: 2]

  alias BezgelorWorld.CombatCase
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @pos {1_000.0, 10.0, 1_000.0}
  @stalker 5
  @warrior 1
  @collapse_base 39_372
  @collapse_root 59_963
  @grapple 32_132
  @incapacitate 33_359
  @root 2

  describe "Collapse" do
    test "every foe it takes is pulled at once, 1.5 m short of the Stalker" do
      for spell <- [@collapse_base, @collapse_root] do
        foes = [foe(1, 9.0), foe(2, 10.0)]
        timed = run(spell, @stalker, foes)

        for foe <- foes do
          assert [{0, to}] = moves(timed, foe.guid),
                 "#{spell} moved #{inspect(moves(timed, foe.guid))}"

          assert_in_delta flat(to, @pos), 1.5, 0.01
        end
      end
    end

    test "its Root lands at 700 ms for 1500 ms, on each foe, after the pull" do
      foes = [foe(1, 9.0), foe(2, 10.0)]
      timed = run(@collapse_root, @stalker, foes)

      for foe <- foes, do: assert(cc(timed, foe.guid) == [{700, @root, 1_500}])
    end

    test "the base tier roots no one" do
      foe = foe(1, 10.0)
      assert cc(run(@collapse_base, @stalker, [foe]), foe.guid) == []
    end

    test "interrupt armor stops the pull and not the Root" do
      foe = foe(1, 10.0, %{interrupt_armor: 2})
      timed = run(@collapse_root, @stalker, [foe])

      assert moves(timed, foe.guid) == []
      assert cc(timed, foe.guid) == [{700, @root, 1_500}]
    end

    test "a creature immune to crowd control is neither pulled nor rooted" do
      foe = foe(1, 10.0, %{cc_immune?: true})
      timed = run(@collapse_root, @stalker, [foe])

      assert moves(timed, foe.guid) == []
      assert cc(timed, foe.guid) == []
    end
  end

  describe "the timing of a Root after a Pull" do
    test "a pressed Grapple, whose Go comes at once, pulls at 266 ms and roots from 532 ms for 1200 ms" do
      foe = foe(1, 12.0)
      timed = run(@grapple, @warrior, [foe], foe.guid)

      assert [{266, _to}] = moves(timed, foe.guid)
      assert cc(timed, foe.guid) == [{532, @root, 1_200}]
    end

    test "a Grapple set off for the Warrior, whose Go waits 266 ms, roots at the same moment" do
      foe = foe(1, 12.0)
      timed = run(@grapple, @warrior, [foe], foe.guid, %{user_initiated: false})

      assert [{266, _to}] = moves(timed, foe.guid)
      assert cc(timed, foe.guid) == [{532, @root, 1_200}]
    end

    test "the Root knows its cast, and the cast waits for it before its Finish" do
      foe = foe(1, 10.0)
      timed = run(@collapse_root, @stalker, [foe])

      assert [%{cast_id: cast_id, single_cast: true}] =
               for({_, {:apply_aura, _, %{cc_state: @root} = aura}} <- timed, do: aura)

      assert [hold] = for({0, {:schedule_finish, ms, ^cast_id}} <- timed, do: ms)
      assert hold > 700
    end

    test "SpellGo lists the Root for its wait and its duration, so the client ends it with the server" do
      foe = foe(1, 10.0)
      timed = run(@collapse_root, @stalker, [foe])

      assert [%{effect_unique_id: effect_id}] =
               for({_, {:apply_aura, _, %{cc_state: @root} = aura}} <- timed, do: aura)

      entries =
        for {_, {:to_all, :server_spell_go, bytes}} <- timed,
            target <- SpellPacketDecode.go(bytes).targets,
            target.unit_id == foe.guid,
            %{spell4_effect_id: 179_488} = entry <- target.effects,
            do: {entry.effect_unique_id, entry.time_remaining}

      assert entries == [{effect_id, 700 + 1_500}]
    end

    test "a late state of a spell that pulls no one is put on with the cast, as before" do
      # Incapacitate: state 24 for 4000 ms at 400 ms, its other rows at 0.
      foe = foe(1, 5.0)
      assert [{0, 24, 4_400}] = cc(run(@incapacitate, 3, [foe]), foe.guid)
    end
  end

  describe "in a zone" do
    test "Collapse pulls the foe before its Root holds it, and the Root ends 1.5 s later" do
      track = track(@stalker, @collapse_root, 10.0)

      assert pulled_at(track) < 400, "not pulled before the Root: #{inspect(track)}"
      {from, to} = rooted(track)
      assert from in 650..1_000, "the Root came at #{from} ms"
      assert (to - from) in held(1_500), "the Root held for #{to - from} ms"
    end

    test "Grapple pulls the foe before its Root holds it, and the Root ends 1.2 s later" do
      track = track(@warrior, @grapple, 12.0)

      assert pulled_at(track) < 500, "not pulled before the Root: #{inspect(track)}"
      {from, to} = rooted(track)
      assert from in 480..830, "the Root came at #{from} ms"
      assert (to - from) in held(1_200), "the Root held for #{to - from} ms"
    end

    test "a foe that dies before the Root is due is not rooted" do
      {zone, foe} = pressed(@stalker, @collapse_root, 10.0)
      player = zone_state(zone).players |> Enum.at(0)
      Process.sleep(200)
      Instance.damage_creature(zone, foe, player, 10_000_000)
      Process.sleep(700)

      assert Map.get(CombatCase.creature(zone, foe) || %{}, :auras, %{}) == %{}
      assert_consistent(zone)
    end
  end

  # -- a zone --

  for ended? <- [false, true] do
    test "Collapse checks the duel when its Root lands (ended: #{ended?})" do
      {zone, world} = start_zone()
      pid = GenServer.whereis(Instance.via_tuple(world, 1))
      id = 14_500 + System.unique_integer([:positive])
      other = id + 1
      caster = enter_player(zone, id, class: @stalker, level: 50, position: @pos)
      victim = enter_player(zone, other, level: 50, position: ahead(@pos, 0.0, 10.0))
      observer = enter_player(zone, id + 2, level: 50, position: ahead(@pos, 0.0, 4.0))
      Instance.set_target(zone, caster, victim)
      Instance.duel(zone, caster, :initiate)
      assert_receive {:sent, ^other, :server_duel_challenge, _}, 5_000
      Instance.duel(zone, victim, :accept)
      assert_receive {:sent, ^id, :server_duel_countdown, _}, 5_000
      duel = BezgelorWorld.Zone.Duels.duel_of(:sys.get_state(pid).duels, caster)
      send(pid, {:duel_timer, duel.id, :countdown})
      assert_receive {:sent, ^id, :server_duel_start, _}, 5_000

      # Take the actual delayed action from Collapse. Deliver it explicitly so a slow
      # test cannot forfeit on the wrong side of the 700 ms boundary.
      timed = run(@collapse_root, @stalker, [foe(1, 10.0)])
      assert [{700, {:apply_aura, _, root}}] =
               for({700, {:apply_aura, _, %{cc_state: @root}}} = row <- timed, do: row)

      if unquote(ended?) do
        Instance.duel(zone, victim, :forfeit)
        assert_receive {:sent, ^id, :server_duel_result, _}, 5_000
      end

      landed = [{:apply_aura, victim, %{root | caster_guid: caster}}]
      send(pid, {:spell_impact, caster, victim, landed, nil})
      players = :sys.get_state(pid).player_info

      rooted? = fn guid ->
        Enum.any?(Map.get(players[guid], :auras, %{}), fn {_, aura} -> aura[:cc_state] == @root end)
      end

      assert rooted?.(victim) == unquote(not ended?)
      refute rooted?.(observer)
    end
  end

  defp pressed(class, spell4_id, distance) do
    {zone, world} = start_zone()
    id = 13_500 + System.unique_integer([:positive])
    player = enter_player(zone, id, class: class, level: 50, position: @pos, health: 100_000)
    foe = spawn_creature(world, ahead(@pos, 0.0, distance), level: 50, health: 1_000_000)
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    CombatCase.cast(zone, player, {:spell4, spell4_id})
    {zone, foe}
  end

  # [{ms since the cast, distance from the player, rooted?}], every 20 ms for 2.8 s.
  defp track(class, spell4_id, distance) do
    {zone, foe} = pressed(class, spell4_id, distance)
    start = System.monotonic_time(:millisecond)

    for _ <- 1..140 do
      c = CombatCase.creature(zone, foe)
      at = System.monotonic_time(:millisecond) - start
      rooted? = Enum.any?(Map.get(c, :auras) || %{}, fn {_, a} -> a[:cc_state] == @root end)
      Process.sleep(20)
      {at, Float.round(flat(c.entity.position, @pos), 1), rooted?}
    end
  end

  # When it stood where the pull puts it; a chase stops farther off.
  defp pulled_at(track),
    do: Enum.find_value(track, :infinity, fn {at, d, _} -> if d < 2.0, do: at end)

  defp rooted(track) do
    times = for {at, _, true} <- track, do: at
    {List.first(times), List.last(times)}
  end

  # How long a state of `ms` can be seen on a creature: the zone's 250 ms creature tick takes it off, so
  # up to a tick late, and 100 ms either way for the sampling. The tests above check the exact duration.
  defp held(ms), do: (ms - 100)..(ms + 250 + 100)

  # -- the caster alone --

  defp moves(timed, guid), do: for({t, {:forced_move, ^guid, to}} <- timed, do: {t, to})

  defp cc(timed, guid),
    do: for({t, {:apply_aura, ^guid, %{cc_state: cc, duration: ms}}} <- timed, do: {t, cc, ms})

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

  defp caster_unit(class) do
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
      properties: PlayerProperties.base(class, 50),
      alive?: true,
      class: class,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  # The cast and everything it schedules, in time order: [{time, action}].
  defp run(spell4_id, class, units, target \\ 0, extra \\ %{}) do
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

    unit = caster_unit(class)
    request = Map.merge(%{spell4_id: spell4_id, target_id: target}, extra)
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    drain(caster, unit, Enum.map(actions, &{0, &1}), [], world)
  end

  defp drain(_caster, _unit, [], done, _world), do: Enum.reverse(done)

  defp drain(caster, unit, [{t, action} | rest], done, world) do
    {caster, at, more} =
      case action do
        {:schedule, delay, id} ->
          {caster, more} = Caster.execute(caster, id, unit, t + delay, world)
          {caster, t + delay, more}

        {:delayed_cast, delay, request} ->
          {caster, more} = Caster.cast(caster, request, unit, t + delay)
          {caster, t + delay, more}

        {:impact, delay, _target, landed, _blocked} ->
          {caster, t + delay, landed}

        _ ->
          {caster, t, []}
      end

    queue = Enum.sort_by(rest ++ Enum.map(more, &{at, &1}), &elem(&1, 0))
    drain(caster, unit, queue, [{t, action} | done], world)
  end
end
