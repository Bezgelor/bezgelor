defmodule BezgelorWorld.Shiphand.InfestationShipTest do
  @moduledoc """
  What happens aboard Infestation's cargo ship (`BezgelorWorld.Scripts.InfestationShip`), as a community tester saw it on
  retail: Captain Tolben's warning on entering the Cargo Bay, the hull breaches one after the other five seconds later, each
  with a shiphand that it pulls towards it, sealing a breach drops its shiphand; the Cargo Dock's vent opens with a Lashing
  Horror when a player passes; the cargo bay patrol; the medical supplies' Administering Medicine, which heals the
  contaminated shiphands.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Script.Context
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Scripts.{Infestation, InfestationMedicine, InfestationShip}

  @event 95
  @proceed {0.03, -499.88, 26.0}
  @cargo_bay {-97.61, -502.73, 138.69}
  @dock_vent {-8.22, -496.30, 131.73}
  # 1438 "Find the Medical Bay" completes at its door (measured in the client).
  @medbay_door {-34.41, -522.47, 87.21}

  defp zone,
    do:
      start_zone(
        scripts: [
          {:map, :all, Infestation, nil},
          {:map, :all, InfestationShip, nil},
          {:public_event, [@event], Infestation.Event, nil},
          {:spell, [29_487], InfestationMedicine, nil}
        ]
      )

  defp ship(zone, hook, args), do: trigger(zone, "InfestationShip", hook, args)

  # (on board, the vents closed: the airlock is open)
  defp aboard do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_721)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)
    move(zone, player, @proceed)
    await_status(zone, @event, 228, :active)
    advance(zone, @event, 228, 3)
    await_status(zone, @event, 228, :succeeded)
    {zone, player}
  end

  test "a shiphand stands about 20 m from its breach, towards the middle of the Cargo Bay" do
    for place <- InfestationShip.breach_places() do
      {x, _, z} = InfestationShip.victim_place(place)
      {bx, _, bz} = place
      assert_in_delta :math.sqrt((x - bx) ** 2 + (z - bz) ** 2), 20.0, 0.01
    end
  end

  test "the breaches placed in the client face as measured, the others towards the middle of the bay" do
    assert_in_delta InfestationShip.breach_yaw({-98.42, -499.71, 171.43}), 0.0, 1.0e-6
    assert_in_delta InfestationShip.breach_yaw({-84.19, -509.68, 160.10}), 0.0, 1.0e-6
    assert_in_delta InfestationShip.breach_yaw({-84.0, -488.0, 103.2}), :math.pi(), 1.0e-6
    assert_in_delta InfestationShip.breach_pitch({-141.0, -510.0, 119.0}), :math.pi() / 2, 1.0e-6
    assert_in_delta InfestationShip.breach_pitch({-122.92, -510.25, 107.52}), :math.pi() / 2, 1.0e-6
    assert_in_delta InfestationShip.breach_pitch({-84.0, -488.0, 103.2}), -40 * :math.pi() / 180, 1.0e-6
    assert_in_delta InfestationShip.breach_roll({-84.0, -488.0, 103.2}), 30 * :math.pi() / 180, 1.0e-6

    for place <- InfestationShip.breach_places() -- [{-84.0, -488.0, 103.2}, {-141.0, -510.0, 119.0}, {-122.92, -510.25, 107.52}] do
      assert InfestationShip.breach_pitch(place) == 0.0
      assert InfestationShip.breach_roll(place) == 0.0
    end
  end

  test "entering the Cargo Bay: Tolben's warning, then the lockdown and the breaches one after the other" do
    {zone, player} = aboard()
    assert %{status: :inactive} = objective(zone, @event, 1007)

    move(zone, player, @cargo_bay)
    assert_action(zone, {:talking_head, :players, {:text, 378_413, 71_764}}, 3_000)
    refute match?(%{status: :active}, objective(zone, @event, 1007)), "five seconds later"

    await_status(zone, @event, 1007, :active)
    await_status(zone, @event, 1006, :active)
    assert_action(zone, {:talking_head, :players, {:text, 378_281, 71_764}})
    assert eventually(fn -> count_of(zone, 36_844) == 1 and count_of(zone, 36_852) == 1 end, 3_000)
    # "Find the Medical Bay" leaves the tracker while the breaches last
    assert eventually(fn -> match?(%{status: :inactive}, objective(zone, @event, 1438)) end, 2_000)

    [breach] = creatures_of(zone, 36_844, {0.0, 0.0, 0.0}, 100_000.0)
    create = ServerEntityCreate.from_creature(breach)
    assert create.quest_checklist_idx == 0
    assert create.initial_commands == :explicit, "kept at its height on the wall"
    assert Enum.any?(InfestationShip.breach_places(), &(Context.distance(&1, breach.entity.position) < 0.1))

    # the shiphand cries out and drifts towards it
    assert_action(zone, {:say, _, {:line, 347_444}}, 3_000)
    assert_action(zone, {:move_to, _, _, 1.0}, 3_000)
    assert_action(zone, {:cast, {:spawned, :hull_breach_0}, 39_978, {:spawned, :breach_victim_0}}, 3_000)

    # the next breach (its own checklist entry)
    ship(zone, :on_timer, [:breach, nil])
    assert eventually(fn -> count_of(zone, 36_844) == 2 and count_of(zone, 36_852) == 2 end, 3_000)

    idx =
      for c <- creatures_of(zone, 36_844, {0.0, 0.0, 0.0}, 100_000.0),
          do: ServerEntityCreate.from_creature(c).quest_checklist_idx

    assert Enum.sort(idx) == [0, 1]

    # all sealed: it is back
    advance(zone, @event, 1007, 6)
    await_status(zone, @event, 1007, :succeeded)
    await_status(zone, @event, 1438, :active)
  end

  test "sealing a breach drops its shiphand; its force field stands in its place, at its size" do
    {zone, player} = aboard()
    move(zone, player, @cargo_bay)
    await_status(zone, @event, 1007, :active)
    assert eventually(fn -> count_of(zone, 36_844) == 1 end, 3_000)
    [breach] = creatures_of(zone, 36_844, {0.0, 0.0, 0.0}, 100_000.0)

    ship(zone, :on_activate, [%{guid: player}, %{creature_id: 36_844, guid: breach.entity.guid}, :activate])
    assert eventually(fn -> match?(%{0 => %{state: :saved}}, script_state(zone, "InfestationShip").victims) end, 3_000)
    # (a fresh one falls to the floor: the spell's own DespawnUnit would take the one it was cast at)
    assert_action(zone, {:move_to, {:spawned, :breach_victim_0}, _, 8.0}, 3_000)

    # (the objective's breach goes: the client draws it only while its bit of 1007 is clear)
    assert eventually(fn -> count_of(zone, 36_844) == 0 and count_of(zone, 31_631) == 1 end, 3_000)
    [field] = creatures_of(zone, 31_631, {0.0, 0.0, 0.0}, 100_000.0)
    assert field.entity.position == breach.entity.position
    packet = ServerEntityCreate.from_creature(field)
    assert packet.scale == 0.8
    assert Enum.any?(packet.stats, &match?({12, _, 1}, &1)), "created sealed (StandState 1, the force field)"
  end

  test "a shiphand gone before its breach is sealed (the spell's DespawnUnit, or dead) is lost: the rescue fails" do
    {zone, player} = aboard()
    move(zone, player, @cargo_bay)
    # (1006 is on the tracker from the start; the breaches come with the lockdown, 1007)
    await_status(zone, @event, 1007, :active)
    assert eventually(fn -> count_of(zone, 36_852) == 1 end, 3_000)
    assert eventually(fn -> match?(%{0 => %{state: :pulled}}, script_state(zone, "InfestationShip").victims) end, 3_000)

    [victim] = creatures_of(zone, 36_852, {0.0, 0.0, 0.0}, 100_000.0)
    damage(zone, victim.entity.guid, player, 1_000_000)

    await_status(zone, @event, 1006, :failed)
    assert match?(%{0 => %{state: :lost}}, script_state(zone, "InfestationShip").victims)
  end

  test "the Cargo Dock's vent opens with a Lashing Horror when a player passes, and again a minute later" do
    {zone, player} = aboard()
    assert count_of(zone, 22_663) == 0

    move(zone, player, @dock_vent)
    assert eventually(fn -> count_of(zone, 22_663) == 1 end, 3_000)
    [vent] = creatures_of(zone, 22_663, {0.0, 0.0, 0.0}, 100_000.0)
    create = ServerEntityCreate.from_creature(vent)
    assert create.active_prop_id == 1_070_940
    assert Enum.any?(create.stats, &match?({12, _, 4}, &1)), "created open (StandState 4)"
    assert eventually(fn -> length(creatures_of(zone, 36_506, @dock_vent, 5.0)) == 1 end, 3_000)

    Process.sleep(1_500)
    assert count_of(zone, 22_663) == 1
    assert length(creatures_of(zone, 36_506, @dock_vent, 5.0)) == 1, "once until the vent resets"

    # A minute later it closes, and the next one passing by opens it with a new horror (the same vent unit).
    assert_action(zone, {:timer, :dock_vent_reset, 60_000})
    ship(zone, :on_timer, [:dock_vent_reset, nil])
    assert_action(zone, {:stand_state, {:spawned, :dock_vent}, 3})
    assert eventually(fn -> length(creatures_of(zone, 36_506, @dock_vent, 5.0)) == 2 end, 3_000)
    assert count_of(zone, 22_663) == 1
  end

  test "a patrol of two Scuttling Shredders and a Lashing Horror walks the cargo bay" do
    zone = zone()
    _player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_722)
    assert eventually(fn -> length(creatures_of(zone, 36_505, {-70.80, -497.24, 166.03}, 3.0)) >= 2 end, 3_000)
    assert_action(zone, {:patrol, {:spawned, :cargo_patrol_0}, _, %{mode: :back_and_forth}}, 3_000)
  end

  defp contaminated?(zone, guid),
    do: Enum.any?(Map.values(Map.get(Instance.get_creature(zone, guid) || %{}, :auras, %{})), &(&1.spell4_id == 29_516))

  defp dead?(zone, guid) do
    case Instance.get_creature(zone, guid) do
      %{entity: %{health: health}} -> health == 0
      _ -> true
    end
  end

  test "the supplies give Administering Medicine on the tracker; a healed shiphand loses its contamination and counts" do
    {zone, player} = aboard()
    await_status(zone, @event, 1438, :active)
    move(zone, player, @medbay_door)
    await_status(zone, @event, 230, :active)
    advance(zone, @event, 230)
    await_status(zone, @event, 231, :active)

    # The button beside 231 (ServerQuestSpellShortcut, reason 3 = a public event objective, source = its id).
    shortcut = PacketReader.new(await_packet(:server_quest_spell_shortcut))
    assert {:ok, 29_487, shortcut} = PacketReader.read_bits(shortcut, 18)
    assert {:ok, 3, shortcut} = PacketReader.read_bits(shortcut, 3)
    assert {:ok, 231, shortcut} = PacketReader.read_uint32(shortcut)
    assert {:ok, 1, _} = PacketReader.read_bits(shortcut, 1)

    assert eventually(fn -> count_of(zone, 23_837) == 5 end, 10_000)
    shiphands = creatures_of(zone, 23_837, {-60.0, -505.0, 130.0}, 120.0)
    assert eventually(fn -> Enum.all?(shiphands, &contaminated?(zone, &1.entity.guid)) end, 3_000),
           "the yellow haze of Contamination (29516)"

    # Lootless from the contamination on (Zone.Loot): the medicine's killing blow lands before its spell script tells the
    # ship's script, so a flag set only then came too late.
    assert eventually(fn -> Enum.all?(shiphands, &match?(%{script_flags: %{no_loot: true}}, Instance.get_creature(zone, &1.entity.guid))) end, 3_000),
           "a contaminated shiphand without no_loot"

    [%{entity: %{guid: shiphand, position: at}} | _] = shiphands
    move(zone, player, at)
    adds = fn -> length(creatures_of(zone, 36_506, at, 5.0)) + length(creatures_of(zone, 36_505, at, 5.0)) end
    before = adds.()

    Instance.cast_objective_ability(zone, player, %{
      spell4_id: 29_487,
      target_id: shiphand,
      client_cast_id: 9,
      confirm_cast: true
    })

    assert eventually(fn -> match?(%{count: 1}, objective(zone, @event, 231)) end, 6_000)
    assert eventually(fn -> not contaminated?(zone, shiphand) end, 2_000)
    # The medicine's kill drops no loot.
    assert_action(zone, {:set_flags, ^shiphand, %{no_loot: true}})
    # The medicine's own Damage row kills the friendly shiphand 1.5 s after the cast (the client bursts the body), and
    # the parasites stand where it was.
    assert eventually(fn -> dead?(zone, shiphand) end, 3_000), "Administering Medicine's killing blow"
    assert eventually(fn -> adds.() == before + 3 end, 3_000), "a Lashing Horror and two Scuttling Shredders"

    # Another cast reaching the same place counts no more.
    ship(zone, :on_signal, [:medicine, %{player: player, unit: shiphand}])
    Process.sleep(200)
    assert %{count: 1} = objective(zone, @event, 231)

    # 231 done: the button goes.
    advance(zone, @event, 231, 3)
    await_status(zone, @event, 231, :succeeded)
    assert_action(zone, {:event_ability, :players, 29_487, 231, false})
  end

  test "seven seconds after the supplies the six Lumbering Parasites appear on the way back, four of them walking" do
    {zone, player} = aboard()
    await_status(zone, @event, 1438, :active)
    move(zone, player, @medbay_door)
    await_status(zone, @event, 230, :active)
    advance(zone, @event, 230)
    assert_action(zone, {:timer, :parasites, 7_400})
    assert count_of(zone, 22_669) == 0

    ship(zone, :on_timer, [:parasites, nil])
    assert eventually(fn -> count_of(zone, 22_669) == 6 end, 3_000)
    assert [_] = creatures_of(zone, 22_669, {-106.51, -507.24, 116.61}, 3.0)
    assert [_] = creatures_of(zone, 22_669, {-34.29, -522.66, 74.92}, 3.0)
    assert_action(zone, {:timer, :parasites_walk, 500})
    ship(zone, :on_timer, [:parasites_walk, nil])

    assert_action(
      zone,
      {:patrol, {:spawned, :parasite_0}, [{-65.16, -497.23, 113.12}, {-68.52, -497.2, 165.34}],
       %{speed: 2.0, mode: :back_and_forth}}
    )
  end

  test "after the supplies: Tolben's two lines, the quake and the lights going down, timed as on retail" do
    {zone, player} = aboard()
    await_status(zone, @event, 1438, :active)
    move(zone, player, @medbay_door)
    await_status(zone, @event, 230, :active)
    advance(zone, @event, 230)
    assert_action(zone, {:talking_head, :players, {:text, 192_064, 71_764}})
    assert_action(zone, {:timer, :quake, 6_000})
    assert_action(zone, {:timer, :dark, 8_700, %{ms: 6_000}})
    assert_action(zone, {:timer, :bulkheads, 11_700})

    ship(zone, :on_timer, [:dark, %{ms: 6_000}])
    assert_action(zone, {:screen_effect, :players, 19})
    assert_action(zone, {:timer, :light, 6_000})
    ship(zone, :on_timer, [:bulkheads, nil])
    assert_action(zone, {:talking_head, :players, {:text, 192_063, 71_764}})
  end

  test "the lockdown darkens the ship; a sealed breach brings the next 5.5 s later, with the client's warning" do
    {zone, player} = aboard()
    move(zone, player, @cargo_bay)
    await_status(zone, @event, 1007, :active)
    assert_action(zone, {:screen_effect, :players, 19}, 3_000)
    assert eventually(fn -> count_of(zone, 36_844) == 1 end, 3_000)
    [breach] = creatures_of(zone, 36_844, {0.0, 0.0, 0.0}, 100_000.0)

    ship(zone, :on_activate, [%{guid: player}, %{creature_id: 36_844, guid: breach.entity.guid}, :activate])
    assert_action(zone, {:timer, :breach, 5_500}, 3_000)
    ship(zone, :on_timer, [:breach, nil])
    assert_action(zone, {:packet, :players, %BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow{}}, 3_000)
    # (the sealed one stands as its force field, 31631; the next is open)
    assert eventually(fn -> count_of(zone, 36_844) == 1 and count_of(zone, 31_631) == 1 end, 3_000)
  end

  test "Tolben's warning comes on the line down into the Cargo Bay, at any height, not before" do
    a = {-98.95, -503.42, 171.13}
    b = {-96.27, -502.04, 106.24}
    assert InfestationShip.line_distance({-97.61, -497.0, 138.69}, a, b) < 0.5, "jumping down from the walkway above"
    assert InfestationShip.line_distance({-57.87, -497.28, 139.00}, a, b) > 30.0, "the old point at the entrance"
    assert InfestationShip.line_distance({-98.95, -503.42, 180.0}, a, b) > 5.0, "past the end of the line"
  end

  test "a vent's group: three Lashing Horrors and Scuttling Shredders at random, never more than two shredders" do
    for _ <- 1..200 do
      kinds = InfestationShip.vent_group_kinds()
      assert length(kinds) == 3
      assert Enum.count(kinds, &(&1 == :shredder)) <= 2
    end
  end

  test "the contamination meter (hazard 51) rises 2.5 a step by an open vent, falls 10 away, and poisons at 100" do
    entry = InfestationShip.gas_entry()
    assert %{meterChangeRate: 2.5, meterMaxValue: 100} = entry

    assert {%{value: 2.5}, [:enable, :update]} = InfestationShip.gas_step(entry, nil, true)
    {full, actions} = InfestationShip.gas_step(entry, %{hazard_id: 51, value: 97.5, tier: 0}, true)
    assert full.value == 100.0
    assert {:start_spell, 42_376} in actions
    {lower, actions} = InfestationShip.gas_step(entry, full, false)
    assert lower.value == 90.0
    assert {:end_spell, 42_376} in actions
  end

  test "the meter starts by an open vent, with the groups beside the vents" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_723)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)
    move(zone, player, @proceed)
    await_status(zone, @event, 228, :active)
    group = {-5.17, -498.87, 30.57}
    assert eventually(fn -> length(creatures_of(zone, 36_505, group, 4.0)) + length(creatures_of(zone, 36_506, group, 4.0)) == 3 end, 3_000)
    move(zone, player, {-5.154, -500.0, 30.836})
    assert eventually(fn -> Map.has_key?(script_state(zone, "InfestationShip").meters, player) end, 3_000)

    # Closing a vent reports 228 as active again (its count): no second group.
    advance(zone, @event, 228)
    Process.sleep(500)
    assert length(creatures_of(zone, 36_505, group, 4.0)) + length(creatures_of(zone, 36_506, group, 4.0)) == 3

    # At 100 (40 steps of 0.5 s) three more come at the player, once.
    assert eventually(fn -> MapSet.member?(Map.get(script_state(zone, "InfestationShip"), :overflowed, MapSet.new()), player) end, 25_000)
    assert eventually(fn -> count_of(zone, 36_505) + count_of(zone, 36_506) >= 12 end, 3_000)

    # (they run over the ship's floors after a player who flees up the stairs)
    three =
      for id <- [36_505, 36_506],
          c <- creatures_of(zone, id, {-5.154, -500.0, 30.836}, 60.0),
          c.ai.state == :combat,
          do: c

    assert length(three) >= 3
    assert Enum.all?(three, &is_list(&1.spawn_def[:floor_plan]))
  end
end
