defmodule BezgelorWorld.Spell.FieldProbesBeaconTest do
  @moduledoc """
  Field Probes' friendly field (Spell4 41404 and its tiers) gives Beacon to allies, beside the Wound its hostile field
  (55046) gives to foes (GitHub #2911, #2588). The field names Beacon only as the spell each tick casts (dataBits01);
  read from dataBits00 it was Spell4 0, whose rows harm, so the friendly field took foes
  (`BezgelorWorld.Spell.AoeTargets.disposition/1`).

  Each field takes who stands in it at each of its ticks: it put its ticks on the units in it at the cast as an aura,
  so one who walked in later got no Beacon (or Wound) and one who left was given it for the field's whole 10 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AoeTargets, Caster, PlayerProperties, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  # {the press, its friendly field, Beacon, Wound}
  @t0 {41_398, 41_404, 77_068, 77_085}
  @t4 {60_441, 60_457, 77_072, 77_089}
  # The friendly fields whose ticks give Beacon alone: tiers 1 to 8 of the data, T0 to T7 in the game.
  @buff_fields [41_404 | Enum.to_list(60_454..60_460)]
  @incoming_healing 163

  defp auras(zone, guid),
    do: zone_state(zone).player_info[guid] |> Map.get(:auras, %{}) |> Map.values()

  defp creature_auras(zone, guid),
    do: zone |> creature(guid) |> Map.get(:auras, %{}) |> Map.values()

  defp ids(auras), do: auras |> Enum.map(& &1.spell4_id) |> Enum.uniq()

  # The row of a field that ticks (its Fluff row is on the unit the press aimed at, whoever that is).
  defp ticking(auras), do: for(%{periodic: %{kind: :proxy}} = aura <- auras, do: aura.spell4_id)

  defp disposition(id) do
    {:ok, spell4} = Store.get(:spells, id)
    AoeTargets.disposition(spell4)
  end

  # A Medic, a foe 3 m ahead, an ally 1 m beside the foe and another 40 m from it; the press at the foe.
  defp press(spell4_id) do
    {zone, world} = start_zone()
    id = 5_200_000 + System.unique_integer([:positive])
    medic = enter_player(zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)
    {x, y, z} = at = ahead(@pos, 0.0, 3.0)

    near =
      enter_player(zone, id + 1,
        class: 4,
        level: 50,
        position: {x + 1.0, y, z},
        health: 1_000_000
      )

    far =
      enter_player(zone, id + 2,
        class: 4,
        level: 50,
        position: {x + 40.0, y, z},
        health: 1_000_000
      )

    foe = spawn_creature(world, at, health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    cast(zone, medic, {:spell4, spell4_id}, foe)
    %{zone: zone, medic: medic, near: near, far: far, foe: foe}
  end

  for {name, spells, bonus} <- [{"T0", @t0, 1.1}, {"T4", @t4, 1.14}] do
    test "#{name}: Beacon is on the Medic and the ally in the field, Wound on the foe, neither on an ally outside" do
      {press, field, beacon, wound} = unquote(Macro.escape(spells))
      %{zone: zone, medic: medic, near: near, far: far, foe: foe} = press(press)

      eventually(
        fn -> wound in ids(creature_auras(zone, foe)) end,
        3_000,
        "the hostile field put no Wound on the foe"
      )

      for {who, guid} <- [{"the ally", near}, {"the Medic", medic}] do
        eventually(
          fn -> beacon in ids(auras(zone, guid)) end,
          3_000,
          "the friendly field put no Beacon on #{who} in it"
        )
      end

      assert %{duration: 4_000, modifier: %{percentage: percentage}} =
               Enum.find(
                 auras(zone, near),
                 &(&1.spell4_id == beacon and
                     match?(%{property: @incoming_healing}, &1[:modifier]))
               )

      assert_in_delta percentage, unquote(bonus), 0.011
      refute wound in ids(auras(zone, near))
      refute beacon in ids(creature_auras(zone, foe))
      refute field in ticking(creature_auras(zone, foe)), "the friendly field took the foe"
      refute beacon in ids(auras(zone, far)), "Beacon went to an ally out of the field"
    end
  end

  test "an ally who walks into the field gets Beacon, and one who walks out loses it while the field stands" do
    %{zone: zone, medic: medic, near: near, far: far, foe: foe} = press(41_398)
    {_, _, beacon, wound} = @t0
    has? = fn guid -> beacon in ids(auras(zone, guid)) end

    eventually(fn -> has?.(near) end, 3_000, "no Beacon on the ally in the field")
    refute has?.(far)

    # (before the two change places: a foe who follows the ally that walks out leaves the field too)
    eventually(
      fn -> wound in ids(creature_auras(zone, foe)) end,
      3_000,
      "no Wound on the foe in the field"
    )

    # The two change places.
    move(zone, far, ahead(@pos, 0.0, 3.0))
    move(zone, near, ahead(@pos, 0.0, 60.0))
    eventually(fn -> has?.(far) end, 2_000, "no Beacon on the ally who walked in")

    # Beacon runs out 4 s after the last tick that reached them; the field has some 3 s left then.
    eventually(fn -> not has?.(near) end, 5_500, "the ally who walked out keeps getting Beacon")
    assert has?.(far), "the ally who stayed in the field lost Beacon"
    assert has?.(medic), "the Medic in the field lost Beacon"

    refute beacon in ids(creature_auras(zone, foe))
    for guid <- [near, far, medic], do: refute(wound in ids(auras(zone, guid)))
  end

  test "a foe who walks into the field gets Wound, and one who leaves loses it while the field stands" do
    {_, _, beacon, wound} = @t0
    {zone, world} = start_zone()
    id = 5_300_000 + System.unique_integer([:positive])
    medic = enter_player(zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)

    ally =
      enter_player(zone, id + 1,
        class: 4,
        level: 50,
        position: ahead(@pos, 0.0, 5.0),
        health: 1_000_000
      )

    inside = ahead(@pos, 0.0, 3.0)
    away = ahead(@pos, 0.0, 60.0)

    [first, late] =
      for at <- [inside, away] do
        foe = spawn_creature(world, at, health: 50_000_000, level: 50)
        :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
        foe
      end

    # (put there again at each look: a foe in a fight walks up to the Medic, into the field)
    has_at? = fn foe, at ->
      :ok = Instance.update_creature(zone, foe, &%{&1 | entity: %{&1.entity | position: at}})
      wound in ids(creature_auras(zone, foe))
    end

    cast(zone, medic, {:spell4, 41_398}, first)
    eventually(fn -> has_at?.(first, inside) end, 3_000, "no Wound on the foe in the field")
    refute has_at?.(late, away), "Wound went to a foe out of the field"

    # The two change places.
    eventually(fn -> has_at?.(late, inside) end, 2_000, "no Wound on the foe who walked in")

    # Wound runs out 4 s after the last tick that reached the foe; the field has some 3 s left then.
    eventually(fn -> not has_at?.(first, away) end, 5_500, "the foe who left keeps getting Wound")
    assert has_at?.(late, inside), "the foe who stayed in the field lost Wound"

    for guid <- [medic, ally] do
      assert beacon in ids(auras(zone, guid))
      refute wound in ids(auras(zone, guid))
    end

    for foe <- [first, late], do: refute(beacon in ids(creature_auras(zone, foe)))
  end

  describe "the hostile field on a clock of its own" do
    @medic 0x2000_0001
    @ally 0x2000_0002
    @foe 0x4000_0001
    @other_foe 0x4000_0002
    @in_field {1000.0, 10.0, 990.0}
    @outside {1000.0, 10.0, 940.0}
    @every_tick Enum.to_list(0..9_500//500)

    test "Wound goes every 0.5 s for 10 s to a foe who stays, and to no foe outside, ally or Medic" do
      log = play(fn _ms -> [foe(@in_field), foe(@outside, @other_foe), ally(@in_field)] end)
      assert lands(log, @foe, 77_085) == @every_tick
      for guid <- [@other_foe, @ally, @medic], do: assert(lands(log, guid, 77_085) == [])
      assert lands(log, @ally, 77_068) == @every_tick
    end

    test "a foe who walks in gets it from the next tick, and one who walks out no more" do
      walks_in = fn ms -> [foe(if(ms < 1_200, do: @outside, else: @in_field))] end
      assert lands(play(walks_in), @foe, 77_085) == Enum.to_list(1_500..9_500//500)

      walks_out = fn ms -> [foe(if(ms < 1_200, do: @in_field, else: @outside))] end
      assert lands(play(walks_out), @foe, 77_085) == [0, 500, 1_000]
    end

    test "aimed at a foe, it stays where it was cast when that foe or the Medic walks away" do
      units = fn ms ->
        [foe(if(ms < 1_200, do: @in_field, else: @outside)), foe(@in_field, @other_foe)]
      end

      gone = fn ms -> if ms < 1_200, do: {@pos, 0.0}, else: {{1000.0, 10.0, 1060.0}, 3.0} end
      log = play(units, target: @foe, medic: gone)
      assert lands(log, @other_foe, 77_085) == @every_tick
      assert lands(log, @foe, 77_085) == [0, 500, 1_000]
    end

    test "tier 8's field does the same with its own Wound and the damage beside it" do
      walks_in = fn ms -> [foe(if(ms < 1_200, do: @outside, else: @in_field))] end
      log = play(walks_in, spell: 60_453)

      for spell4_id <- [77_093, 79_300],
          do:
            assert(
              lands(log, @foe, spell4_id) == Enum.to_list(1_500..9_500//500),
              "spell #{spell4_id}"
            )
    end
  end

  # When an effect of `spell4_id` that lasts landed on `guid`.
  defp lands(log, guid, spell4_id) do
    for {ms, {:apply_aura, ^guid, %{spell4_id: ^spell4_id}}} <- log, uniq: true, do: ms
  end

  describe "the friendly field on a clock of its own" do
    @medic 0x2000_0001
    @ally 0x2000_0002
    @foe 0x4000_0001
    # The Medic faces -z: the field is 14 m square, its middle 8 m ahead (z 985 to 999).
    @in_field {1000.0, 10.0, 990.0}
    @outside {1000.0, 10.0, 940.0}
    @every_tick Enum.to_list(0..9_500//500)

    test "Beacon goes every 0.5 s for 10 s to an ally who stays, and to nobody outside" do
      assert beacons(play(fn _ms -> [ally(@in_field)] end), @ally) == @every_tick
      assert beacons(play(fn _ms -> [ally(@outside)] end), @ally) == []
    end

    # The field begins exactly the Medic's hit radius ahead of them: a rounding error must not put them out of it.
    test "the Medic is in it wherever they stand and face" do
      for at <- [@pos, {-7_681.13, -944.7, -664.39}, {4_026.37, -841.2, -2_354.71}],
          degrees <- 0..350//10 do
        log = play(fn _ms -> [] end, medic: fn _ms -> {at, degrees * :math.pi() / 180} end)

        assert 0 in beacons(log, @medic),
               "no Beacon on the Medic at #{inspect(at)} facing #{degrees} degrees"
      end
    end

    test "an ally who walks in gets it from the next tick, and one who walks out no more" do
      walks_in = fn ms -> [ally(if(ms < 1_200, do: @outside, else: @in_field))] end
      assert beacons(play(walks_in), @ally) == Enum.to_list(1_500..9_500//500)

      walks_out = fn ms -> [ally(if(ms < 1_200, do: @in_field, else: @outside))] end
      assert beacons(play(walks_out), @ally) == [0, 500, 1_000]
    end

    test "the field stays where it was cast when the Medic walks away and turns" do
      gone = fn ms -> if ms < 1_200, do: {@pos, 0.0}, else: {{1000.0, 10.0, 1060.0}, 3.0} end
      log = play(fn _ms -> [ally(@in_field)] end, medic: gone)
      assert beacons(log, @ally) == @every_tick
      assert beacons(log, @medic) == [0, 500, 1_000]
    end

    test "aimed at a foe, it stands on when that foe walks away or is gone" do
      for later <- [[], [foe(@outside)]] do
        units = fn ms -> [ally(@in_field) | if(ms < 1_200, do: [foe(@in_field)], else: later)] end
        log = play(units, target: @foe)
        assert beacons(log, @ally) == @every_tick
        assert beacons(log, @foe) == []
      end
    end

    # Field Probes is a "self" spell: a foe selected 14 m away does not carry the field off to 15 to 29 m.
    test "it lies ahead of the Medic, whatever unit is selected" do
      far = {1000.0, 10.0, 986.0}
      behind = {1000.0, 10.0, 976.0}

      log =
        play(fn _ms -> [foe(far), foe(behind, 0x4000_0002), ally({1000.0, 10.0, 997.0})] end,
          target: @foe
        )

      assert beacons(log, @ally) == @every_tick, "no Beacon on the ally 3 m ahead of the Medic"
      assert beacons(log, @medic) == @every_tick, "no Beacon on the Medic"
      assert lands(log, @foe, 77_085) == @every_tick, "no Wound on the foe that was selected"
      assert lands(log, 0x4000_0002, 77_085) == [], "Wound on a foe 24 m away"
    end

    test "crowd control on the Medic leaves it standing, and the client is told of it once" do
      log =
        play(fn _ms -> [ally(@in_field)] end,
          during: {1_200, &Caster.interrupt_controlled(&1, 0x101, unit(@medic, @pos), 1_200)}
        )

      assert beacons(log, @ally) == @every_tick

      [id] =
        for {_, {_, :server_spell_start, bin}} <- log,
            s = Decode.start(bin),
            s.spell4_id == 41_404,
            do: s.server_unique_id

      goes =
        for {ms, {_, :server_spell_go, bin}} <- log,
            Decode.go(bin).server_unique_id == id,
            do: ms

      assert goes == [0]
    end

    test "tier 8's field does the same with its own Beacon" do
      walks_in = fn ms -> [ally(if(ms < 1_200, do: @outside, else: @in_field))] end
      ticks = beacons(play(walks_in, spell: 60_453), @ally, 77_076)
      assert ticks == Enum.to_list(1_500..9_500//500)
    end
  end

  # When Beacon landed on `guid`.
  defp beacons(log, guid, beacon \\ 77_068) do
    for {ms, {:apply_aura, ^guid, %{spell4_id: ^beacon, modifier: %{}}}} <- log, do: ms
  end

  defp ally(position), do: unit(@ally, position)

  defp unit(guid, position, yaw \\ 0.0) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(4, 50),
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp foe(position, guid \\ @foe) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: 11_441,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 50,
        health: 100_000,
        max_health: 100_000
      },
      spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
      ai: AI.new(position)
    })
  end

  # Presses the ability at 0 ms and runs every timer: `[{ms, action}]`. `at.(ms)` gives the other units then,
  # `opts[:medic]`.(ms) the Medic's place and facing. `opts[:during]`: `{ms, fun}`, run once from `ms` on.
  defp play(at, opts \\ []) do
    stands = Keyword.get(opts, :medic, fn _ms -> {@pos, 0.0} end)

    request = %{
      spell4_id: Keyword.get(opts, :spell, 41_398),
      user_initiated: true,
      target_id: Keyword.get(opts, :target, @medic)
    }

    {caster, actions} = Caster.cast(Caster.new(), request, unit(@medic, @pos), 0)
    run(caster, {at, stands}, opts[:during], timers([], actions, 0), stamp(actions, 0))
  end

  defp run(_caster, _places, _during, [], log), do: log

  defp run(caster, places, {ms, fun}, [{now, _} | _] = queue, log) when now >= ms do
    {caster, actions} = fun.(caster)
    run(caster, places, nil, timers(queue, actions, now), log ++ stamp(actions, now))
  end

  defp run(caster, {at, stands} = places, during, [{now, timer} | queue], log) do
    {position, yaw} = stands.(now)
    medic = unit(@medic, position, yaw)
    units = [medic | at.(now)]

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    {caster, actions} =
      case timer do
        {:schedule, id} -> Caster.execute(caster, id, medic, now, world)
        {:schedule_finish, id} -> Caster.finish_due(caster, id, fn _guids -> :none end, now)
      end

    run(caster, places, during, timers(queue, actions, now), log ++ stamp(actions, now))
  end

  defp timers(queue, actions, now) do
    due =
      for {kind, delay, id} <- actions,
          kind in [:schedule, :schedule_finish],
          do: {now + delay, {kind, id}}

    Enum.sort_by(queue ++ due, &elem(&1, 0))
  end

  defp stamp(actions, now), do: Enum.map(actions, &{now, &1})

  test "every field whose ticks give Beacon alone is for allies, and every hostile field for foes" do
    assert Enum.reject(@buff_fields, &(disposition(&1) == :allies)) == []
    assert Enum.reject([55_046 | Enum.to_list(60_462..60_469)], &(disposition(&1) == :foes)) == []
  end

  test "a periodic Proxy that does other than put a buff on allies is read as before" do
    # A scripted signal (74748), a push and a haste, one of them for foes (73272), a proc alone (76596).
    for id <- [74_748, 73_272, 76_596], do: assert(disposition(id) == :foes, "spell #{id}")
  end
end
