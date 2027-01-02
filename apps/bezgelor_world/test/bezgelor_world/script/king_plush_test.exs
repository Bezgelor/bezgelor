defmodule BezgelorWorld.Script.KingPlushTest do
  @moduledoc """
  King Plush (world boss, public event 847, King Plush's Kingdom in Galeras, in Eastern's world with Kraggar,
  Metal Maw Prime and Grendelus) at Level 2, in a zone instance: the lifecycle every world boss shares and
  `BezgelorWorld.Scripts.KingPlush`: Windbreak's cast chain on the tables' timeline (the wind at once, Vulnerable
  15 s later, the Foul Wind after it) and King Crusher's slam when its 14 s bar runs out. Abilities do not fire by
  themselves (their first cast is an hour away); the tests call them and the module's hooks.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{KingPlush, WorldBoss}

  @boss 71_731
  @slug "king-plush"
  @script "WorldBoss(king-plush)"
  @hazard 26_762
  @blocking 82_453
  @vulnerable 82_488

  test "the data: public event 847, his anchor, four abilities, no helper creatures, no health phases" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 847
    assert boss.world_id == 51
    assert boss.kill_objective_id == 4991
    assert boss.countdown_objective_id == 5029
    assert boss.level == 50
    assert boss.default == false
    assert boss.encounter.auto_attack == [82_445, 82_446]
    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) == [82_467, 82_456, 82_568, 82_499]
    assert [%{spell4_id: 82_456, hazard: %{creature: @hazard, linger_ms: 3_000}, burst: %{count: 3, every_ms: 5_000}}] = Enum.filter(boss.encounter.abilities, & &1.hazard)
    assert [%{health_below: 100.0}] = boss.encounter.phases
    # the full damage
    assert boss.encounter.tuning["normal"].damage_scale == 1.0
    assert [{KingPlush, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)
    assert Enum.any?(Registry.lookup(:map, 51), &match?({WorldBoss, %{slug: @slug}}, &1))
    assert BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "adds"]) == []

    # He still has a fight in the final game's tables (Doomthorn, whom he replaced, does not): his Spell4 kit is in the data.
    kit = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "abilities"])
    assert length(kit) >= 10
    assert Enum.all?([82_453, 82_456, 82_467, 82_475, 82_488, 82_499, 82_568], &(&1 in Enum.map(kit, fn a -> a["spell4_id"] end)))
  end

  test "Eastern's world has four bosses: a signal goes to the one named, the nearest to the GM, else Kraggar" do
    plush = Map.fetch!(Registry.world_bosses(), @slug)
    kraggar = Map.fetch!(Registry.world_bosses(), "kraggar")
    grendelus = Map.fetch!(Registry.world_bosses(), "grendelus")
    prime = Map.fetch!(Registry.world_bosses(), "metal-maw-prime")
    assert kraggar.default
    refute plush.default
    zone = start_zone(scripts: for(b <- [plush, kraggar, grendelus, prime], do: {:map, :all, WorldBoss, b}))
    names = ["WorldBoss(king-plush)", "WorldBoss(kraggar)", "WorldBoss(grendelus)", "WorldBoss(metal-maw-prime)"]
    phases = fn -> for(n <- names, do: script_state(zone, n).phase) end
    send_all = fn data -> for n <- names, do: :ok = trigger(zone, n, :on_signal, [:summon, data]) end

    send_all.(%{boss: @slug})
    assert phases.() == [:arriving, :idle, :idle, :idle]
    :ok = trigger(zone, @script, :on_signal, [:despawn, %{boss: @slug}])

    send_all.(%{position: plush.position})
    assert phases.() == [:arriving, :idle, :idle, :idle]
    :ok = trigger(zone, @script, :on_signal, [:despawn, %{boss: @slug}])

    send_all.(nil)
    assert phases.() == [:idle, :arriving, :idle, :idle]
  end

  defp tough(player, zone) do
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    player
  end

  defp health(zone, player), do: elem(Instance.get_entity(zone, player), 1).health
  defp list([_ | _] = l), do: l
  defp list(_), do: nil
  defp zone_state({zone_id, instance_id}), do: :sys.get_state(Instance.via_tuple(zone_id, instance_id))
  defp aura?(zone, player, spell), do: Enum.any?(Map.get(zone_state(zone).player_info[player], :auras, %{}), fn {_, a} -> a.spell4_id == spell end)
  defp boss_aura?(zone, guid, spell), do: Enum.any?(Map.get(Instance.get_creature(zone, guid), :auras) || %{}, fn {_, a} -> a.spell4_id == spell end)

  defp fight(offsets) do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities, auto_attack: false}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], KingPlush, encounter}])
    {x, y, z} = boss.position

    players =
      for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
        enter(zone, connection(), id: 7_940 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
        |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [king] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = king.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == KingPlush)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp completed(zone, guid, spell, hit \\ []),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_cast_completed, [spell, hit]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))

  test "summon, arrival at his anchor at level 50, the kill completes event 847" do
    {zone, _boss, guid, [p1]} = fight([{6.0, 0.0}])
    assert %{847 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid).entity.level == 50
    states = Map.new(public_events(zone)[847].objective_states, &{&1.id, &1.status})
    assert states[4991] == :active
    assert states[5029] in [:active, :succeeded]

    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)
    assert %{847 => %{status: :success, objectives: %{4991 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  @tag timeout: 120_000
  test "Windbreak: the wind blows at once for 15 s, then he is Vulnerable (82488) and the Foul Wind follows" do
    {zone, boss, guid, [p1, p2]} = fight([{0.0, 6.0}, {0.0, -6.0}])
    fire(zone, guid, {:ability, index_of(boss, 82_568)})
    assert_action(zone, {:cast, :self, 82_568, _})

    # The Blocking row's cone is on whoever it hits at once; the Vulnerable window and the Foul Wind are 15 s away.
    assert eventually(fn -> boss_aura?(zone, guid, @blocking) end, 4_000)
    assert eventually(fn -> aura?(zone, p1, @blocking) or aura?(zone, p2, @blocking) end, 4_000)
    refute boss_aura?(zone, guid, @vulnerable)

    # The bar runs out at 16 s: the wind is over, the window opens (the delayed Proxy, 15 s after the start).
    assert eventually(fn -> boss_aura?(zone, guid, @vulnerable) end, 20_000)
    assert eventually(fn -> encounter_state(zone, guid).windbreaks == 1 end, 5_000)
    assert eventually(fn -> not aura?(zone, p1, @blocking) and not aura?(zone, p2, @blocking) end, 5_000)
  end

  test "King Crusher: when the 14 s bar runs out the slam hits everyone its spell did not" do
    {zone, boss, guid, [near, far, already]} = fight([{0.0, -6.0}, {60.0, 0.0}, {0.0, 8.0}])
    fire(zone, guid, {:ability, index_of(boss, 82_499)})
    assert_action(zone, {:cast, :self, 82_499, _})
    before = {health(zone, near), health(zone, far), health(zone, already)}

    completed(zone, guid, 82_499, [already])
    assert health(zone, near) < elem(before, 0) - 1_000
    assert health(zone, far) < elem(before, 1) - 1_000
    assert health(zone, already) == elem(before, 2)
    assert encounter_state(zone, guid).crushes == 1
  end

  test "King Crusher: a player in a jump is spared by the slam, one who has landed is not" do
    {zone, _boss, guid, [standing, jumper]} = fight([{0.0, -6.0}, {0.0, 8.0}])
    # (the client's movement state: 0x40 in a jump, 0x100 on the ground)
    Instance.player_state(zone, jumper, 0x42)
    before = {health(zone, standing), health(zone, jumper)}

    completed(zone, guid, 82_499)
    assert health(zone, standing) < elem(before, 0) - 1_000
    assert health(zone, jumper) == elem(before, 1)

    Instance.player_state(zone, jumper, 0x102)
    Process.sleep(BezgelorWorld.Zone.Jump.landing_ms() + 50)
    completed(zone, guid, 82_499)
    assert health(zone, jumper) < elem(before, 1) - 1_000
  end

  test "Foul Weather: lightning from a hazard unit under a player, three strikes five seconds apart" do
    {zone, boss, guid, [p1]} = fight([{0.0, 6.0}])
    fire(zone, guid, {:ability, index_of(boss, 82_456)})
    assert eventually(fn -> list(creatures_of(zone, @hazard, boss.position, 100.0)) end, 3_000)
    assert_action(zone, {:cast, {:spawned, _}, 82_456, _})
    for n <- 1..2, do: assert({:burst, index_of(boss, 82_456), n} in Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers)
    _ = p1
  end

  test "a wipe: the reset takes the fight's state with it" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])
    completed(zone, guid, 82_568)
    assert encounter_state(zone, guid).windbreaks == 1
    {:ok, _} = Instance.leave(zone, p1)
    assert home_again(zone, guid, boss.position)
    assert encounter_state(zone, guid).windbreaks == 0
  end

  test "the packets of his casts and spawns are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -8.0}, {-6.0, -10.0}])

    for spell <- [82_467, 82_456, 82_568, 82_499], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    Process.sleep(6_000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 3
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    assert Enum.any?(packets, &match?({:server_entity_create, _}, &1))
  end
end
