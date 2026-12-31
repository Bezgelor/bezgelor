defmodule BezgelorWorld.Script.MechathornTest do
  @moduledoc """
  Mechathorn (world boss, public event 586, Fatalis Fields on Farside) at Level 2, in a zone instance: the
  lifecycle every world boss shares (with his arrival waiting on the six pressure plates) and
  `BezgelorWorld.Scripts.Mechathorn`: the Field Generators and their Compression and Inversion Fields, the
  Singularity that follows Reverse Polarity, and the Emergency Beacon's SubUnits. Abilities do not fire by
  themselves (their first cast is an hour away); the tests call them and the module's timers.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{HeldHazards, Registry}
  alias BezgelorWorld.Scripts.{Mechathorn, WorldBoss}

  @boss 44_195
  @slug "mechathorn"
  @script "WorldBoss(mechathorn)"
  @generator 54_017
  @probe 58_574
  @compression 68_798
  @inversion 59_225

  test "the data: public event 586, his anchor, six plates, six abilities, the helper creatures, no countdown" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 586
    assert boss.world_id == 1421
    assert boss.kill_objective_id == 2655
    assert boss.countdown_objective_id == nil
    assert boss.level == 50
    assert boss.encounter.auto_attack == [82_942, 82_943]
    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) == [82_962, 83_112, 65_457, 66_733, 66_731, 66_640]
    assert [%{spell4_id: 83_112, hazard: %{linger_ms: 4_000}}] = Enum.filter(boss.encounter.abilities, & &1.hazard)
    # 1.0 in its document, lower while it is held
    assert boss.encounter.tuning["normal"].damage_scale == HeldHazards.adds(@boss)
    assert [{Mechathorn, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)
    # (the only world boss of Farside; the map has scripts of its quests too)
    assert [{WorldBoss, %{slug: @slug}}] = for({WorldBoss, _} = script <- Registry.lookup(:map, 1421), do: script)

    # The plates (objective 2654 stays in the data): six, 25 m round the anchor.
    assert %{objective_id: 2654, radius: 2.5, positions: plates} = boss.plates
    assert length(plates) == 6
    {x, _, z} = boss.position
    assert Enum.all?(plates, fn {px, _, pz} -> abs(:math.sqrt((px - x) * (px - x) + (pz - z) * (pz - z)) - 25.0) < 0.1 end)

    adds = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "adds"])
    assert Enum.sort(Enum.map(adds, & &1["creature_id"])) == [44_176, 44_412, 54_017, 58_574, 72_018]
  end

  defp tough(player, zone) do
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    player
  end

  defp list([_ | _] = l), do: l
  defp list(_), do: nil
  defp zone_state({zone_id, instance_id}), do: :sys.get_state(Instance.via_tuple(zone_id, instance_id))
  defp aura?(zone, player, spell), do: Enum.any?(Map.get(zone_state(zone).player_info[player], :auras, %{}), fn {_, a} -> a.spell4_id == spell end)

  defp boss_spec(arrival_ms, extra \\ %{}) do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities, auto_attack: false, extra: extra}
    %{boss | arrival_ms: arrival_ms, encounter: encounter}
  end

  defp new_zone(boss),
    do: start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], Mechathorn, boss.encounter}])

  defp join(zone, boss, offsets, first_id) do
    {x, y, z} = boss.position

    for {{dx, dz}, i} <- Enum.with_index(offsets, first_id) do
      enter(zone, connection(), id: 7_900 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
      |> tough(zone)
    end
  end

  defp fight(offsets, extra \\ %{}) do
    boss = boss_spec(200, extra)
    zone = new_zone(boss)
    players = join(zone, boss, offsets, 1)
    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [thorn] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = thorn.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Mechathorn)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)
  defp timers(zone, guid), do: Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))
  defp objectives(zone), do: Map.new(public_events(zone)[586].objective_states, &{&1.id, &1.status})

  test "summon: the plates objective is active while he arrives, done when he does; the kill completes event 586" do
    {zone, _boss, guid, [p1]} = fight([{6.0, 0.0}])
    assert %{586 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid).entity.level == 50
    states = objectives(zone)
    assert states[2655] == :active
    assert states[2654] == :succeeded

    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)
    assert %{586 => %{status: :success, objectives: %{2655 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  test "pressure plates: with a player on every plate the wait is over at once; with five it is not" do
    boss = boss_spec(60_000)
    zone = new_zone(boss)
    # five players, each on a plate
    {x, y, z} = boss.position
    [_ | _] = plates = boss.plates.positions

    on_plates =
      for {{px, _, pz}, i} <- plates |> Enum.take(5) |> Enum.with_index(1) do
        enter(zone, connection(), id: 7_800 + i, position: {px, y, pz}, login: false, health: 50_000_000, character: [level: 50, class: 1]) |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    assert script_state(zone, @script).phase == :arriving
    assert objectives(zone)[2654] == :active
    assert :plates in Enum.find(script_list(zone), &(&1.name == @script)).timers

    # (the plates are looked at once a second)
    Process.sleep(1_600)
    assert script_state(zone, @script).phase == :arriving
    assert creatures_of(zone, @boss, boss.position) == []

    # The sixth player steps on the last plate.
    {px, _, pz} = List.last(plates)
    enter(zone, connection(), id: 7_806, position: {px, y, pz}, login: false, health: 50_000_000, character: [level: 50, class: 1]) |> tough(zone)
    assert eventually(fn -> script_state(zone, @script).phase == :active end, 3_000)
    assert [_] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    assert objectives(zone)[2654] == :succeeded
    assert objectives(zone)[2655] == :active
    _ = {x, z, on_plates}
  end

  test "Deploy Field Generator: a generator where the player stood; its fields (Compression, then Inversion) hold whoever is in them" do
    {zone, boss, guid, [p1, p2]} = fight([{0.0, -10.0}, {0.0, 60.0}])

    fire(zone, guid, {:ability, index_of(boss, 65_457)})
    assert_action(zone, {:cast, :self, 65_457, _})
    assert eventually(fn -> length(creatures_of(zone, @generator, boss.position, 100.0)) >= 1 end, 3_000)
    [%{kind: :compression, aura: @compression, position: at}] = Map.values(encounter_state(zone, guid).fields)

    # The field starts 2 s later: whoever stands in it is held (and hurt by the aura).
    Instance.player_moved(zone, p1, at, {0.0, 0.0, 0.0})
    assert eventually(fn -> aura?(zone, p1, @compression) end, 5_000)
    refute aura?(zone, p2, @compression)

    # He walks out: it lets go.
    {x, y, z} = at
    Instance.player_moved(zone, p1, {x + 40.0, y, z}, {0.0, 0.0, 0.0})
    assert eventually(fn -> not aura?(zone, p1, @compression) end, 4_000)

    # The next generator makes an Inversion Field.
    fire(zone, guid, :generator, {x + 50.0, y, z})
    assert Enum.any?(Map.values(encounter_state(zone, guid).fields), &(&1.kind == :inversion and &1.aura == @inversion))
  end

  test "a field ends when its time is up: the generator goes and the aura is taken off" do
    {zone, boss, guid, [p1]} = fight([{0.0, -10.0}], %{field_ms: 1_500})
    fire(zone, guid, :generator, boss.position)
    [field] = Map.values(encounter_state(zone, guid).fields)
    Instance.player_moved(zone, p1, field.position, {0.0, 0.0, 0.0})
    assert eventually(fn -> aura?(zone, p1, @compression) end, 5_000)

    # 2 s of delay and 1.5 s of field.
    assert eventually(fn -> encounter_state(zone, guid).fields == %{} end, 8_000)
    assert eventually(fn -> not aura?(zone, p1, @compression) end, 2_000)
    assert eventually(fn -> creatures_of(zone, @generator, boss.position, 100.0) == [] end, 3_000)
  end

  test "Reverse Polarity: the Singularity follows 5.5 s after it starts" do
    {zone, boss, guid, _} = fight([{0.0, -10.0}])
    singularity = index_of(boss, 66_731)
    fire(zone, guid, {:ability, index_of(boss, 66_733)})
    assert_action(zone, {:cast, :self, 66_733, _})
    assert {:ability, singularity} in timers(zone, guid)
  end

  test "Emergency Beacon: after the 16 s cast four SubUnits arrive and each starts Explosion on itself" do
    {zone, boss, guid, _} = fight([{0.0, -10.0}])
    fire(zone, guid, {:ability, index_of(boss, 66_640)})
    assert_action(zone, {:cast, :self, 66_640, _})
    assert :probes in timers(zone, guid)

    fire(zone, guid, :probes)
    assert eventually(fn -> length(creatures_of(zone, @probe, boss.position, 200.0)) == 4 end, 3_000)
    fire(zone, guid, :probe_blast)
    assert_action(zone, {:cast, {:spawned, :probes}, 66_645, _})
    assert :probes_gone in timers(zone, guid)
    fire(zone, guid, :probes_gone)
    assert eventually(fn -> creatures_of(zone, @probe, boss.position, 200.0) == [] end, 3_000)
  end

  test "a wipe: the generators and SubUnits go with the reset" do
    {zone, boss, guid, [p1]} = fight([{0.0, -10.0}])
    fire(zone, guid, :generator, boss.position)
    fire(zone, guid, :probes)
    assert eventually(fn -> length(creatures_of(zone, @probe, boss.position, 200.0)) == 4 end, 3_000)
    {:ok, _} = Instance.leave(zone, p1)
    assert eventually(fn -> Instance.get_creature(zone, guid) == nil end, 3_000)
    assert eventually(fn -> creatures_of(zone, @probe, boss.position, 200.0) == [] and creatures_of(zone, @generator, boss.position, 200.0) == [] end, 3_000)
  end

  test "the packets of his casts and spawns are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -10.0}, {6.0, -14.0}])

    for spell <- [65_457, 83_112, 66_733], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    fire(zone, guid, :probes)
    Process.sleep(7_000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 3
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    assert Enum.any?(packets, &match?({:server_entity_create, _}, &1))
  end
end
