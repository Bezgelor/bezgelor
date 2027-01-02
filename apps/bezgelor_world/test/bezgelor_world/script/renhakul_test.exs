defmodule BezgelorWorld.Script.RenhakulTest do
  @moduledoc """
  Tower-Engineer Renhakul (world boss, public event 870, Winterbone Woods in Arcterra) at Level 2, in a zone
  instance: the lifecycle every world boss shares (with the five minute arrival of his own objective, 5144, and a
  kill objective of type 1) and `BezgelorWorld.Scripts.Renhakul`: the machine cycle (the Power Crystal, the Glacial
  Wall, the Engineered Elementals and their amplification, the Moment of Opportunity when the crystal falls), Icy
  Veins' drain and Flash Freeze's Ice Sheets. Abilities do not fire by themselves (their first cast is an hour
  away, the machines' first call is 60 s away); the tests call them and the module's timers.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{Renhakul, WorldBoss}

  @boss 70_445
  @slug "tower-engineer-renhakul"
  @script "WorldBoss(tower-engineer-renhakul)"
  @elemental 70_582
  @amplified 70_584
  @crystal 71_814
  @moo 80_365
  @ice_encrusted 82_210

  test "the data: public event 870, his anchor, five minutes of arrival, three abilities, the helper creatures" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 870
    assert boss.world_id == 3335
    # the kill objective is of type 1 ("Kill ...") and the countdown is the five minute one
    assert boss.kill_objective_id == 5120
    assert boss.countdown_objective_id == 5144
    assert boss.arrival_ms == 300_000
    assert boss.level == 50
    assert boss.default == false
    assert boss.encounter.auto_attack == true
    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) == [80_234, 82_355, 81_697]
    assert [%{spell4_id: 81_697, first_ms: 3_600_000}] = Enum.filter(boss.encounter.abilities, &(&1.spell4_id == 81_697))
    assert [%{health_below: 100.0}] = boss.encounter.phases
    # the full damage
    assert boss.encounter.tuning["normal"].damage_scale == 1.0
    assert [{Renhakul, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)
    assert [{WorldBoss, %{slug: @slug}}] = Registry.lookup(:map, 3335)

    adds = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "adds"])
    assert Enum.sort(Enum.map(adds, & &1["creature_id"])) == [70_582, 70_584, 71_814]
    # the derived kit: 28 of the client's "(Zone Boss) Tower-Engineer" rows are in the data
    kit = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "abilities"])
    assert length(kit) >= 25
    assert 81_697 in Enum.map(kit, & &1["spell4_id"])
  end

  defp tough(player, zone) do
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    player
  end

  defp list([_ | _] = l), do: l
  defp list(_), do: nil
  defp boss_health(zone, guid), do: Instance.get_creature(zone, guid).entity.health
  defp zone_state({zone_id, instance_id}), do: :sys.get_state(Instance.via_tuple(zone_id, instance_id))
  defp aura?(zone, player, spell), do: Enum.any?(Map.get(zone_state(zone).player_info[player], :auras, %{}), fn {_, a} -> a.spell4_id == spell end)
  defp boss_aura?(zone, guid, spell), do: Enum.any?(Map.get(Instance.get_creature(zone, guid), :auras) || %{}, fn {_, a} -> a.spell4_id == spell end)

  defp fight(offsets) do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities, auto_attack: false}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], Renhakul, encounter}])
    {x, y, z} = boss.position

    players =
      for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
        enter(zone, connection(), id: 7_980 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
        |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [priest] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = priest.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Renhakul)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)
  defp timers(zone, guid), do: Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp completed(zone, guid, spell, hit),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_cast_completed, [spell, hit]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))
  defp near(zone, creature, boss, range \\ 200.0), do: creatures_of(zone, creature, boss.position, range)

  test "summon: the five minute countdown (5144) runs, he arrives at level 50, the kill (objective 5120) completes event 870" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], Renhakul, boss.encounter}])
    {x, y, z} = boss.position
    p1 = enter(zone, connection(), id: 7_979, position: {x + 6.0, y, z}, login: false, health: 50_000_000, character: [level: 50, class: 1]) |> tough(zone)
    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    assert script_state(zone, @script).phase == :arriving
    states = Map.new(public_events(zone)[870].objective_states, &{&1.id, &1.status})
    assert states[5144] == :active

    :ok = trigger(zone, @script, :on_signal, [:spawn_now, %{boss: @slug}])
    [priest] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    assert Instance.get_creature(zone, priest.entity.guid).entity.level == 50
    assert Map.new(public_events(zone)[870].objective_states, &{&1.id, &1.status})[5120] == :active

    {:ok, :killed, _} = damage(zone, priest.entity.guid, p1, 2_000_000_000)
    assert %{870 => %{status: :success, objectives: %{5120 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  test "the machine cycle: the Power Crystal appears, the wall holds him off, elementals form, then amplify" do
    {zone, boss, guid, [p1]} = fight([{0.0, -6.0}])
    assert :machines in timers(zone, guid)
    assert :veins in timers(zone, guid)

    fire(zone, guid, :machines)
    assert eventually(fn -> length(near(zone, @crystal, boss)) == 1 end, 3_000)
    s = encounter_state(zone, guid)
    assert %{wall: true, amplified: false} = s.machine
    for t <- [:elemental, :amplify, :wall_end, :crystal_check], do: assert(t in timers(zone, guid))

    # The Glacial Wall: a hit changes nothing.
    low = boss_health(zone, guid)
    damage(zone, guid, p1, 1_000_000)
    assert boss_health(zone, guid) == low

    # An elemental forms (level 45), then the charge is done and it is amplified; the next one is amplified too.
    fire(zone, guid, :elemental)
    assert eventually(fn -> length(near(zone, @elemental, boss)) == 1 end, 3_000)
    assert hd(near(zone, @elemental, boss)).entity.level == 45
    fire(zone, guid, :amplify)
    assert eventually(fn -> near(zone, @elemental, boss) == [] and length(near(zone, @amplified, boss)) == 1 end, 3_000)
    fire(zone, guid, :elemental)
    assert eventually(fn -> length(near(zone, @amplified, boss)) == 2 end, 3_000)

    # The wall expires after 93 s: he can be hurt again, the crystal and the machines go on.
    fire(zone, guid, :wall_end)
    assert %{wall: false} = encounter_state(zone, guid).machine
    {:ok, :damaged, _} = damage(zone, guid, p1, 1_000_000)
    assert boss_health(zone, guid) < low
    assert length(near(zone, @crystal, boss)) == 1
    fire(zone, guid, :crystal_check)
    assert encounter_state(zone, guid).machine != nil
  end

  test "killing the Power Crystal ends the wall, clears the elementals and opens his Moment of Opportunity (Vulnerable 15 s)" do
    {zone, boss, guid, [p1]} = fight([{0.0, -6.0}])
    fire(zone, guid, :machines)
    assert eventually(fn -> length(near(zone, @crystal, boss)) == 1 end, 3_000)
    fire(zone, guid, :elemental)
    assert eventually(fn -> length(near(zone, @elemental, boss)) == 1 end, 3_000)

    [crystal] = near(zone, @crystal, boss)
    {:ok, :killed, _} = damage(zone, crystal.entity.guid, p1, 2_000_000_000)
    fire(zone, guid, :crystal_check)
    assert encounter_state(zone, guid).machine == nil
    assert eventually(fn -> near(zone, @elemental, boss) == [] end, 3_000)
    assert eventually(fn -> boss_aura?(zone, guid, @moo) end, 4_000)
    refute :elemental in timers(zone, guid)

    before = boss_health(zone, guid)
    {:ok, :damaged, _} = damage(zone, guid, p1, 1_000_000)
    assert boss_health(zone, guid) < before
  end

  test "Icy Veins: asked for while an elemental lives; when the bar runs out he drains one and heals 4%; with none he gets nothing" do
    {zone, boss, guid, [p1]} = fight([{0.0, -6.0}])
    {:ok, :damaged, _} = damage(zone, guid, p1, 5_000_000)
    hurt = boss_health(zone, guid)
    max = Instance.get_creature(zone, guid).entity.max_health

    # Nothing to drain: no heal.
    completed(zone, guid, 81_697, [])
    assert boss_health(zone, guid) == hurt

    fire(zone, guid, :machines)
    fire(zone, guid, :elemental)
    assert eventually(fn -> length(near(zone, @elemental, boss)) == 1 end, 3_000)
    fire(zone, guid, :veins)
    # (the cast itself, not its timer: that one is due at once and may be gone before a look at the list)
    assert_action(zone, {:cast, :self, 81_697, _})
    assert :veins in timers(zone, guid)

    completed(zone, guid, 81_697, [])
    assert eventually(fn -> boss_health(zone, guid) >= hurt + trunc(max * 0.04) - 10 end, 2_000)
    assert eventually(fn -> near(zone, @elemental, boss) == [] end, 3_000)
  end

  test "Multiple Flash Freeze: Ice Sheets under random players (three, six at most) give Ice Encrusted to whoever stands in them" do
    {zone, boss, guid, [p1, p2]} = fight([{0.0, -6.0}, {0.0, 30.0}])
    fire(zone, guid, {:ability, index_of(boss, 82_355)})
    assert_action(zone, {:cast, :self, 82_355, _})
    sheets = encounter_state(zone, guid).zones
    # two players, so two sheets
    assert map_size(sheets) == 2
    assert Enum.all?(Map.values(sheets), &(&1.kind == :ice_sheet and &1.aura == @ice_encrusted and &1.ends_at - &1.starts_at == 60_000))

    [{id, sheet} | _] = Enum.filter(sheets, fn {_, z} -> z.position != nil end)
    # the player under the first sheet is held; the sheet of the one 30 m away does not reach him
    Instance.player_moved(zone, p1, sheet.position, {0.0, 0.0, 0.0})
    fire(zone, guid, {:zone, id})
    assert eventually(fn -> aura?(zone, p1, @ice_encrusted) end, 3_000)
    _ = p2

    for _ <- 1..6, do: fire(zone, guid, {:ability, index_of(boss, 82_355)})
    assert map_size(encounter_state(zone, guid).zones) <= 6
  end

  test "Multiple Flash Freeze: no Ice Sheet under a player in Void Slip's Void while another is there (GitHub #1039)" do
    # (both inside the 40 m of the spell's own circle)
    {zone, boss, guid, [p1, p2]} = fight([{0.0, -6.0}, {0.0, 35.0}])
    in_the_void? = slip_into_void(zone, p1)
    fire(zone, guid, {:ability, index_of(boss, 82_355)})
    assert [%{position: {x, _, z}}] = Map.values(encounter_state(zone, guid).zones)
    {:ok, %{position: {ox, _, oz}}} = Instance.get_entity(zone, p2)
    assert abs(x - ox) < 1.0 and abs(z - oz) < 1.0
    assert in_the_void?.()
  end

  test "an Ice Sheet does not count a player in Void Slip's Void as held: it takes them once they are back (GitHub #1039)" do
    {zone, boss, guid, [p1, p2]} = fight([{0.0, -6.0}, {0.0, 20.0}])

    # The one sheet lies under the other player; the one in the Void steps into it.
    in_the_void? = slip_into_void(zone, p1)
    fire(zone, guid, {:ability, index_of(boss, 82_355)})
    [{id, sheet}] = Map.to_list(encounter_state(zone, guid).zones)
    Instance.player_moved(zone, p1, sheet.position, {0.0, 0.0, 0.0})
    fire(zone, guid, {:zone, id})
    held = Map.keys(encounter_state(zone, guid).zones[id].applied)
    assert in_the_void?.()
    assert held == [p2]
    refute aura?(zone, p1, @ice_encrusted)

    assert eventually(fn -> not in_the_void?.() end, 6_000)
    fire(zone, guid, {:zone, id})
    assert eventually(fn -> aura?(zone, p1, @ice_encrusted) end, 3_000)
  end

  test "a wipe: the crystal, the elementals, the sheets and the wall go with the reset" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])
    fire(zone, guid, :machines)
    fire(zone, guid, :elemental)
    assert eventually(fn -> length(near(zone, @crystal, boss)) == 1 and length(near(zone, @elemental, boss)) == 1 end, 3_000)
    {:ok, _} = Instance.leave(zone, p1)
    assert home_again(zone, guid, boss.position)
    assert eventually(fn -> near(zone, @crystal, boss) == [] and near(zone, @elemental, boss) == [] end, 3_000)
  end

  test "the packets of his casts and spawns are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -8.0}, {-6.0, -10.0}])

    for spell <- [80_234, 82_355], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    fire(zone, guid, :machines)
    fire(zone, guid, :elemental)
    fire(zone, guid, :veins)
    Process.sleep(5_000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 2
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    assert Enum.any?(packets, &match?({:server_entity_create, _}, &1))
  end
end
