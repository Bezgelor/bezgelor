defmodule BezgelorWorld.Spell.ClientFlownMovesTest do
  @moduledoc """
  The ForcedMove kinds a player's own client flies (GitHub #322): 6, 7 and 14 along the way the unit is moving, 11 an
  arc along its facing, 15 an arc to a unit (WildStar64.exe 1.7.8, 0x1405d6c10). The client makes the move only for a
  row listed in ServerSpellGo; the server moves nothing. Before, a row of a player's own cast was left out, so the
  Jet Boost of a power suit's bar played its flames and nobody left the ground.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CreatureManager, Faction}
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.FallDamage

  @forced_move 3
  @hit 0x01
  @primary 0x02

  # The thrust of the Anti-Gravity Device's bar (ActionBarShortcutSet 1546), the Halon Ring jetpack's (1571), the
  # toy Sky High, and the leaps on the bars 1526 and 1528.
  @thrust 72_645
  @sky_high 84_070
  @own %{@thrust => 11, 75_911 => 11, @sky_high => 11, 69_911 => 14, 69_995 => 14}
  # The client's plainest rows of kinds 6 and 7, both on the caster.
  @own_plain %{23_497 => 6, 1_125 => 7}

  # "Directed Trampoline Jumping Spell (For generic script)": kind 15 on the caster, to its primary target.
  @directed 47_702
  # "Eye of the Storm - Knock Back to Eye": kind 15 on the primary target, to the caster (dataBits05 bit 1).
  @to_the_eye 47_365
  # "Inversion Field Float": kind 14 on the primary target, no damage.
  @float 84_160
  # "Frigid Dash (Field)": kind 15 with damage. "Destroy Meteorite": kind 6 on a creature.
  @frigid_dash 80_237
  # The Ikthian Vent of Star-Comm Basin and the spell of its key: 28 m up in 4 s. The Explorer's angled trampoline.
  @vent_unit 59_001
  @vent 69_530
  @trampoline 73_051
  @meteorite 34_060
  # The Gale Canyon Dust Devil of Galeras, its throw and the Safe Fall that goes with it.
  @dust_devil 16_972
  @dust_devil_throw 63_601
  @dust_devil_safe_fall 63_603
  # Throws that begin some time after the cast (delayTime).
  @delayed %{53_398 => {11, 1_500}, 86_763 => {6, 2_500}, 80_165 => {11, 10_000}}

  defp moves(spell),
    do: Enum.filter(Store.get_spell4_effects(spell), &(&1.effectType == @forced_move))

  defp move(spell) do
    assert [row] = moves(spell)
    row
  end

  defp unit(guid, type, faction),
    do: %{
      guid: guid,
      type: type,
      faction: faction,
      reputation: %{},
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0}
    }

  defp player(guid \\ 7), do: unit(guid, :player, 167)

  # The rows a cast of `spell` lists for each unit of `hits` (`{unit, flags}`), and the server's own moves.
  defp land(spell, caster, hits) do
    targets = for {unit, flags} <- hits, do: %{unit: unit, flags: flags, effects: []}

    {targets, actions, []} =
      for row <- moves(spell), index <- 0..(length(hits) - 1), reduce: {targets, [], []} do
        {targets, _, _} = acc ->
          t = Enum.at(targets, index)

          if Bitwise.band(t.flags, row.targetFlags) != 0,
            do:
              SupportEffects.apply(@forced_move, row, 1, t, index, %{id: spell}, caster, [], acc),
            else: acc
      end

    {Map.new(targets, &{&1.unit.guid, for(%{entry: row} <- &1.effects, do: row.dataBits00)}),
     actions}
  end

  test "a player's own cast on itself lists the move, and the server moves nothing" do
    for {spell, kind} <- Map.merge(@own, @own_plain) do
      assert %{dataBits00: ^kind} = move(spell)

      assert land(spell, player(), [{player(), @hit + @primary}]) == {%{7 => [kind]}, []},
             "Spell4 #{spell}"
    end
  end

  test "another player's cast moves nobody" do
    for spell <- [@thrust, 75_911] do
      assert land(spell, player(8), [{player(), @primary}]) == {%{7 => []}, []}
    end
  end

  test "a move to a unit goes to the cast's primary target, or to its caster" do
    assert %{dataBits00: 15, targetFlags: 1} = move(@directed)
    landing = unit(9, :creature, 167)

    assert {%{7 => [15], 9 => []}, []} =
             land(@directed, player(), [{player(), @hit}, {landing, @primary}])

    row = move(@to_the_eye)
    assert %{dataBits00: 15, targetFlags: 2} = row
    assert Bitwise.band(row.dataBits05, 1) == 1
    eye = unit(9, :creature, 167)
    refute Faction.units_hostile?(eye, player())
    assert land(@to_the_eye, eye, [{player(), @primary}]) == {%{7 => [15]}, []}
  end

  test "a move to the very unit it moves, or to none, is not listed" do
    assert land(@directed, player(), [{player(), @hit + @primary}]) == {%{7 => []}, []}
    assert land(@directed, player(), [{player(), @hit}]) == {%{7 => []}, []}
    assert land(@to_the_eye, player(), [{player(), @hit + @primary}]) == {%{7 => []}, []}
  end

  test "a creature's cast: listed when it does no damage, not when a hostile one's does" do
    hostile = unit(9, :creature, 170)
    assert Faction.units_hostile?(hostile, player())

    assert %{dataBits00: 14} = move(@float)
    assert land(@float, hostile, [{player(), @primary}]) == {%{7 => [14]}, []}

    assert %{dataBits00: 15} = move(@frigid_dash)
    hits = [{player(), 0x04}, {player(8), @primary}]
    assert land(@frigid_dash, hostile, hits) == {%{7 => [], 8 => []}, []}
  end

  # "Land Mine Proximity" of the Volatile Field: kind 4 with damage, on the players in its circle. The one such row of a
  # foe that is listed, and its landing costs nothing (a retail recording; docs/design/designed-values.md).
  test "a Land Mine throws whoever is in its circle, foe or not, and the landing is free" do
    assert %{dataBits00: 4, dataBits03: 2_250} = move(39_279)

    for faction <- [218, 170] do
      mine = unit(9, :creature, faction)
      assert land(39_279, mine, [{player(), 0x04}]) == {%{7 => [4]}, []}
      assert thrown(39_279, mine, player(), 0x04) == [{:thrown, 7, 10, 2_250}]
    end
  end

  # "Knockback - Nursery Crumbling Floor": the unit in the hall below the floor, friendly to everyone, throws a player who stands near it.
  test "the Crumbling Floor's knockback throws a player 25 m, and the landing is free" do
    assert %{dataBits00: 4, dataBits03: 500} = move(70_394)
    target = unit(9, :creature, 219)
    assert land(70_394, target, [{player(), 0x04}]) == {%{7 => [4]}, []}
    assert thrown(70_394, target, player(), 0x04) == [{:thrown, 7, 0, 500}]
  end

  # "Exploding Scrabs": the body of a Cankertail, friendly to everyone, with a charge in it.
  test "the blast of a rigged Cankertail throws who stands by it, and the landing is free" do
    assert %{dataBits00: 4, dataBits03: 500} = move(41_355)
    body = unit(9, :creature, 219)
    assert land(41_355, body, [{player(), 0x04}]) == {%{7 => [4]}, []}
    assert thrown(41_355, body, player(), 0x04) == [{:thrown, 7, 0, 500}]
  end

  # "E.D.P. Attack (Player)": a station of Bug Zapper (6891) used out of turn, friendly to everyone. Kind 12 with damage.
  test "a station of the Electric Defense Perimeter throws who uses it out of turn, and the landing is free" do
    assert %{dataBits00: 12, dataBits03: 500} = move(36_374)
    station = unit(9, :creature, 219)
    assert land(36_374, station, [{player(), 0x04}]) == {%{7 => [12]}, []}
    assert thrown(36_374, station, player(), 0x04) == [{:thrown, 7, 0, 500}]
  end

  # "Galeras Dust Devil (Knockback)" (GitHub #2431): friendly to everyone, no damage. Kind 4.
  test "a Gale Canyon Dust Devil throws who comes into it, and the landing is free" do
    assert %{dataBits00: 4, dataBits03: 6_000, targetFlags: 2} = move(@dust_devil_throw)
    devil = unit(9, :creature, 219)
    assert land(@dust_devil_throw, devil, [{player(), @primary}]) == {%{7 => [4]}, []}
    assert thrown(@dust_devil_throw, devil, player(), @primary) == [{:thrown, 7, 0, 6_000}]
  end

  test "a creature is not moved by these kinds" do
    assert %{dataBits00: 6} = move(@meteorite)
    assert land(@meteorite, player(), [{unit(9, :creature, 170), 0x04}]) == {%{9 => []}, []}
  end

  test "a cast with two jumps lists the first" do
    assert [%{dataBits00: 11}, %{dataBits00: 11}] = moves(69_891)
    assert {%{7 => [11]}, []} = land(69_891, player(), [{player(), @hit + @primary}])
  end

  # -- the landing -------------------------------------------------------------------------------

  # Whom a cast throws (`SupportEffects.thrown/2`): the unit and the flight's time.
  defp thrown(spell, caster, unit, flags) when is_integer(spell),
    do: thrown(move(spell), caster, unit, flags)

  defp thrown(%{spellId: spell} = row, caster, unit, flags) do
    t = %{unit: unit, flags: flags, effects: []}

    {targets, _actions, _proxies} =
      SupportEffects.apply(@forced_move, row, 1, t, 0, %{id: spell}, caster, [], {[t], [], []})

    SupportEffects.thrown(targets, caster)
  end

  test "a cast throws the player whose move it lists, for the flight's time; a foe's throw is a plain fall" do
    # (300 ms before the move begins, 4 s of flight)
    assert thrown(@vent, player(), player(), @hit + @primary) == [{:thrown, 7, 300, 4_000}]
    # (A jump of 15 m takes longer than the half second of its row.)
    assert thrown(@thrust, player(), player(), @hit + @primary) == [{:thrown, 7, 0, 1_936}]
    # (Three rows whose move begins later still.)
    for {spell, {kind, delay}} <- @delayed do
      row = Enum.find(moves(spell), &(&1.dataBits00 == kind))

      assert [{:thrown, 7, ^delay, _ms}] = thrown(row, player(), player(), @hit + @primary)
    end

    assert thrown(@thrust, player(8), player(), @primary) == []

    friendly = unit(9, :creature, 167)
    refute Faction.units_hostile?(friendly, player())
    assert [{:thrown, 7, _delay, _ms}] = thrown(@float, friendly, player(), @primary)

    # Friendly To All: no foe, though the casts of such a unit can reach a player.
    to_all = unit(9, :creature, 219)
    assert Faction.units_hostile?(to_all, player())
    assert {%{7 => [14]}, []} = land(@float, to_all, [{player(), @primary}])
    assert [{:thrown, 7, _delay, _ms}] = thrown(@float, to_all, player(), @primary)

    # 170 is hostile in the player's view. 1171, Megalith's and Aileron's, is neutral there and hates players.
    for {faction, view} <- [{170, :hostile}, {1_171, :neutral}] do
      foe = unit(9, :creature, faction)
      assert Faction.client_disposition(167, faction) == view
      assert Faction.units_hostile?(foe, player())
      assert {%{7 => [14]}, []} = land(@float, foe, [{player(), @primary}])
      assert thrown(@float, foe, player(), @primary) == [], "faction #{faction}"
    end
  end

  # Sky High: 50 m in the row and no time, and half the gravity for 4 s. So up 100 m, and back down after 6.3 s.
  test "a throw without a time in its row is in flight until its arc is over" do
    row = move(@sky_high)
    assert Map.get(row, :dataBits03, 0) == 0
    assert [{:thrown, 7, 0, ms}] = thrown(@sky_high, player(), player(), @hit + @primary)
    assert ms in 6_200..6_300

    up = 8 * :math.sqrt(50.0)

    height = fn
      t when t <= 4.0 -> up * t - 8 * t * t
      t -> up * 4 - 128 + (up - 64) * (t - 4) - 16 * (t - 4) * (t - 4)
    end

    step = fn state, position, now ->
      from = state.entities[7].position
      state = put_in(state.entities[7].position, position)

      state
      |> FallDamage.note_step(7, position)
      |> FallDamage.moved(7, position, now, fn _, _ -> nil end)
      |> FallDamage.note_ground(7, from, now)
    end

    place = &FallDamage.place(&1, 7, fn _, _ -> nil end)

    stood =
      %{zone_id: 625, player_info: %{7 => %{}}, entities: %{7 => player()}}
      |> step.({1.0, 0.0, 0.0}, 0)
      |> step.({2.0, 0.0, 0.0}, 100)

    assert place.(stood) == :here

    flown =
      Enum.reduce(1..62, FallDamage.thrown(stood, 7, 0, ms, 200), fn i, state ->
        state = step.(state, {2.0 + i * 0.02, height.(i / 10), 0.0}, 200 + i * 100)
        assert %{position: {2.0, +0.0, +0.0}} = place.(state), "#{i / 10} s after the throw"
        state
      end)

    landed = flown |> step.({4.0, 0.0, 0.0}, 6_500) |> step.({5.0, 0.0, 0.0}, 6_600)
    assert place.(landed) == :here
  end

  test "a duel opponent's cast lists no move, so nobody is thrown and no landing is free" do
    for faction <- [166, 167], spell <- [@thrust, @float] do
      opponent = unit(8, :player, faction)
      assert land(spell, opponent, [{player(), @primary}]) == {%{7 => []}, []}
      assert thrown(spell, opponent, player(), @primary) == []
    end
  end

  describe "in a zone, the player whom a spell throws lands free once, on a lower ledge too:" do
    setup do
      before = Application.fetch_env(:bezgelor_world, :fall_damage)
      Application.put_env(:bezgelor_world, :fall_damage, :on)

      on_exit(fn ->
        case before do
          {:ok, mode} -> Application.put_env(:bezgelor_world, :fall_damage, mode)
          :error -> Application.delete_env(:bezgelor_world, :fall_damage)
        end
      end)

      zone = start_zone()
      {:ok, zone: zone, guid: enter(zone, connection(), luck: false)}
    end

    test "the vent of Star-Comm Basin, opened by its key", %{zone: zone, guid: guid} do
      assert {:ok, %{spell4IdActivate00: @vent}} = Store.get_creature_full(@vent_unit)
      Instance.activate_unit(zone, guid, vent(zone, {0.5, 0.0, 0.0}), :cast)
      assert_lands_free_once(zone, guid)
    end

    test "the Explorer's trampoline", %{zone: zone, guid: guid} do
      Instance.cast_spell(zone, guid, %{
        spell4_id: @trampoline,
        target_id: guid,
        user_initiated: false
      })

      assert_lands_free_once(zone, guid)
    end
  end

  defp vent(zone, position) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, zone)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        %{c | entity: %{c.entity | creature_id: @vent_unit}}
        |> Map.put(:spawn_position, position)
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 10})
      end)

    guid
  end

  defp zone_state({world_id, instance_id}),
    do: GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)

  # From the zone's own knowledge of the player, without the other protections of a cast (the trampoline's own auras,
  # the grace after any press): up 28 m, down to a ledge 20 m lower, along it, and over its edge.
  defp assert_lands_free_once(zone, guid) do
    assert eventually(
             fn -> is_map_key(zone_state(zone).player_info[guid], :fall_thrown) end,
             5_000
           ),
           "not thrown"

    state = zone_state(zone)
    {x, y, z} = state.entities[guid].position
    now = System.monotonic_time(:millisecond)

    bare =
      update_in(
        state.player_info[guid],
        &(&1 |> Map.put(:auras, %{}) |> Map.delete(:fall_exempt_until))
      )

    ledge = fn at_x, _ -> if at_x < x + 40.0, do: y - 20.0, else: y - 70.0 end
    up = for i <- 13..1//-1, do: 28.0 - 0.16 * i * i
    down = for i <- 0..18, do: max(28.0 - 0.16 * i * i, -20.0)
    flight = for {h, i} <- Enum.with_index(up ++ down, 1), do: {x + i * 0.5, y + h, z}
    along = for i <- 17..39, do: {x + i, y - 20.0, z}
    over = for i <- 1..18, do: {x + 40.0 + i * 0.5, max(y - 20.0 - 0.16 * i * i, y - 70.0), z}

    step = fn state, steps, t0 ->
      steps
      |> Enum.with_index()
      |> Enum.reduce(state, fn {position, i}, state ->
        FallDamage.moved(state, guid, position, t0 + i * 100, ledge)
      end)
    end

    health = & &1.entities[guid].health
    unprotected = update_in(bare.player_info[guid], &Map.delete(&1, :fall_thrown))
    assert health.(step.(unprotected, flight, now)) < health.(state), "the landing counts"

    landed = bare |> step.(flight, now) |> step.(along, now + 3_300)
    assert health.(landed) == health.(state)

    assert health.(step.(landed, over, now + 5_600)) < health.(state),
           "the second fall is free too"

    assert script_errors(zone) == []
  end

  test "in a zone: the player's ServerSpellGo of the thrust carries its jump" do
    zone = start_zone()
    guid = enter(zone, connection())
    collect_packets(300)

    Instance.cast_spell(zone, guid, %{spell4_id: @thrust, target_id: guid, user_initiated: false})
    <<cast_id::little-32, _::bits>> = await_spell_start(@thrust)
    listed = await_go(cast_id, guid)

    assert move(@thrust).id in listed
    assert script_errors(zone) == []
  end

  # Nothing cast the Dust Devil's spell: a player walked through it. The throw and the Safe Fall are spells of their own,
  # cast by the one the devil casts.
  test "in a zone: a Gale Canyon Dust Devil throws a player who comes near, and they fall safely" do
    zone = start_zone()
    guid = enter(zone, connection(), luck: false)
    collect_packets(300)
    refute is_map_key(zone_state(zone).player_info[guid], :fall_thrown)

    {:ok, devil} = CreatureManager.spawn_creature(1, {5.0, 0.0, 0.0}, zone)

    :ok =
      Instance.update_creature(zone, devil, fn c ->
        %{c | entity: %{c.entity | creature_id: @dust_devil, faction: 219}}
        |> Map.put(:spawn_position, {5.0, 0.0, 0.0})
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 0})
      end)

    info = fn -> zone_state(zone).player_info[guid] end
    assert eventually(fn -> is_map_key(info.(), :fall_thrown) end, 5_000), "not thrown"

    safe? = fn ->
      Enum.any?(info.().auras, fn {_, a} -> a[:spell4_id] == @dust_devil_safe_fall end)
    end

    assert eventually(safe?, 2_000), "no Safe Fall"
    assert script_errors(zone) == []
  end

  # The Spell4Effects ids the cast's ServerSpellGo lists for `guid`.
  defp await_go(cast_id, guid) do
    case await_packet(:server_spell_go) do
      <<^cast_id::little-32, _::bits>> = data -> data |> listed() |> Map.get(guid, [])
      _other -> await_go(cast_id, guid)
    end
  end

  # ServerSpellGo: cast id 32, ignore cooldown 1, primary destination 96, count 8, then per unit its id 32, index and
  # flags 8 + 8, instances 16, combat result 4, count 8 of rows: id 19, three times 32, info type 2, one bit (the
  # rows here have no damage result, type 1).
  defp listed(data) do
    {:ok, _head, r} = PacketReader.read_bits(PacketReader.new(data), 32 + 1 + 96)
    {:ok, units, r} = PacketReader.read_bits(r, 8)

    {listed, _r} =
      Enum.map_reduce(times(units), r, fn _, r ->
        {:ok, unit, r} = PacketReader.read_uint32(r)
        {:ok, _, r} = PacketReader.read_bits(r, 8 + 8 + 16 + 4)
        {:ok, rows, r} = PacketReader.read_bits(r, 8)

        {ids, r} =
          Enum.map_reduce(times(rows), r, fn _, r ->
            {:ok, id, r} = PacketReader.read_bits(r, 19)
            {:ok, _, r} = PacketReader.read_bits(r, 3 * 32)
            {:ok, type, r} = PacketReader.read_bits(r, 2)
            assert type != 1
            {:ok, _, r} = PacketReader.read_bits(r, 1)
            {id, r}
          end)

        {{unit, ids}, r}
      end)

    Map.new(listed)
  end

  defp times(0), do: []
  defp times(n), do: 1..n
end
