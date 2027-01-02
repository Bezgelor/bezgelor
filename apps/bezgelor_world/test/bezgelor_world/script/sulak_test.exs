defmodule BezgelorWorld.Script.SulakTest do
  @moduledoc """
  Sulak the Xenophage (world boss, public event 641, the Empyreal's Last Voyage on the Halon Ring) at Level 2, in a
  zone instance: the lifecycle every world boss shares and `BezgelorWorld.Scripts.Sulak`: Call of the Mutated
  (Bursters and Binders, at most eight, with their Mutant Bloom and Binding), the blasts that follow Corruption
  Eruption, and the Mutated Ship Captain at 50% of his health with Captain's Orders and the one Mutagenic
  Resurrection. Abilities do not fire by themselves (their first cast is an hour away); the tests call them and
  the module's timers.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{HeldHazards, Registry}
  alias BezgelorWorld.Scripts.{Sulak, WorldBoss}
  alias BezgelorWorld.Spell.DamageCalculator

  @boss 44_661
  @slug "sulak"
  @script "WorldBoss(sulak)"
  @burster 73_216
  @binder 73_227
  @captain 73_249
  @hazard 26_762

  test "the data: public event 641, his anchor, five abilities, the crew and the captain, one phase" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 641
    assert boss.world_id == 1068
    assert boss.kill_objective_id == 3191
    assert boss.countdown_objective_id == 5257
    assert boss.level == 50
    assert boss.default == false
    assert boss.encounter.auto_attack == [84_073, 84_074]
    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) == [84_334, 84_155, 84_164, 84_157, 84_172]
    assert [%{spell4_id: 84_157, first_ms: 3_600_000, target: :all_players, hazard: %{creature: @hazard}}] = Enum.filter(boss.encounter.abilities, & &1.hazard)
    assert [%{health_below: 100.0}] = boss.encounter.phases
    # the full damage
    assert boss.encounter.tuning["normal"].damage_scale == 1.0
    assert [{Sulak, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)
    assert [{WorldBoss, %{slug: @slug}}] = Registry.lookup(:map, 1068)

    adds = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "adds"])
    assert Enum.sort(Enum.map(adds, & &1["creature_id"])) == [65_461, 73_216, 73_227, 73_249, 73_380]

    # He still has a fight in the final game's tables: the 84xxx kit is in the data.
    kit = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "abilities"])
    assert length(kit) >= 19
    assert Enum.all?([84_090, 84_155, 84_164, 84_172, 84_291, 84_334, 84_393], &(&1 in Enum.map(kit, fn a -> a["spell4_id"] end)))
  end

  defp tough(player, zone) do
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    player
  end

  defp list([_ | _] = l), do: l
  defp list(_), do: nil
  defp boss_health(zone, guid), do: Instance.get_creature(zone, guid).entity.health

  # The boss is done with its last cast (the runner holds every other ability back until then).
  defp free?(zone, guid), do: (Map.get(Instance.get_creature(zone, guid), :casting_until) || 0) <= System.monotonic_time(:millisecond)

  defp fight(offsets) do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities, auto_attack: false}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], Sulak, encounter}])
    {x, y, z} = boss.position

    players =
      for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
        enter(zone, connection(), id: 7_990 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
        |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [sulak] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = sulak.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Sulak)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)
  defp timers(zone, guid), do: Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))
  defp near(zone, creature, boss, range \\ 200.0), do: creatures_of(zone, creature, boss.position, range)

  # Hit him until his health is at `pct` percent.
  defp to_percent(zone, guid, player, pct) do
    entity = Instance.get_creature(zone, guid).entity
    target = trunc(entity.max_health * pct / 100)
    {:ok, :damaged, _} = damage(zone, guid, player, entity.health - target)
  end

  test "summon, arrival at his anchor at level 50, the kill completes event 641" do
    {zone, _boss, guid, [p1]} = fight([{6.0, 0.0}])
    assert %{641 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid).entity.level == 50
    states = Map.new(public_events(zone)[641].objective_states, &{&1.id, &1.status})
    assert states[3191] == :active
    assert states[5257] in [:active, :succeeded]

    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)
    assert %{641 => %{status: :success, objectives: %{3191 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  test "Call of the Mutated: two Bursters and two Binders come, at most eight stand, each casting at a player" do
    {zone, boss, guid, [_p1, _p2]} = fight([{0.0, -6.0}, {0.0, 8.0}])
    call = {:ability, index_of(boss, 84_172)}

    fire(zone, guid, call)
    assert_action(zone, {:cast, :self, 84_172, _})
    assert eventually(fn -> length(near(zone, @burster, boss)) == 2 and length(near(zone, @binder, boss)) == 2 end, 3_000)
    assert :bloom in timers(zone, guid)
    assert :binding in timers(zone, guid)

    # The Burster channels Mutant Bloom, the Binder binds.
    fire(zone, guid, :bloom)
    assert_action(zone, {:cast, _, 84_090, _})
    fire(zone, guid, :binding)
    assert_action(zone, {:cast, _, 84_102, _})

    for n <- 2..4 do
      assert eventually(fn -> free?(zone, guid) end, 4_000), "free for call #{n}"
      fire(zone, guid, call)
    end

    Process.sleep(500)
    assert length(near(zone, @burster, boss)) + length(near(zone, @binder, boss)) == 8
    assert encounter_state(zone, guid).calls == 4
  end

  # Both are of an ordinary rank (Challenger, Fodder), whose swings the open world makes 1.5 times as hard at level 50.
  test "a Burster's and a Binder's swing has its rows' damage, not the open world's 1.5 times on top" do
    {zone, boss, guid, [_p1]} = fight([{0.0, -6.0}])
    fire(zone, guid, {:ability, index_of(boss, 84_172)})

    for id <- [@burster, @binder] do
      # (what it fights with is known once it is in the fight)
      crew = eventually(fn -> Enum.find(near(zone, id, boss), &match?(%{profile: %{attacks: [_ | _]}}, &1)) end, 5_000)
      assert crew, "no #{id} with a swing"
      attacker = %{type: :creature, entity_type: 0, creature_id: id, level: crew.entity.level, display_info: crew.entity.display_info}
      victim = %{type: :player, entity_type: 20, level: 50, world_id: boss.world_id}

      for swing <- crew.profile.attacks do
        assert DamageCalculator.swing_scaled(100, attacker, victim, %{id: 1, spellId: swing, effectType: 8}) == 100, "#{id}'s swing #{swing}"
      end
    end
  end

  test "Corruption Eruption: the blasts are asked for 1.5 s later and a hazard unit stands on every player" do
    {zone, boss, guid, [_p1, _p2]} = fight([{0.0, -6.0}, {0.0, 8.0}])
    fire(zone, guid, {:ability, index_of(boss, 84_155)})
    assert_action(zone, {:cast, :self, 84_155, _})
    blasts = {:ability, index_of(boss, 84_157)}
    assert blasts in timers(zone, guid)

    fire(zone, guid, blasts)
    assert eventually(fn -> length(near(zone, @hazard, boss)) == 2 end, 3_000)
    assert_action(zone, {:cast, {:spawned, _}, 84_157, _})
  end

  test "the Mutated Ship Captain emerges at 50% (once), makes the crew hit harder and rises once after he is killed" do
    {zone, boss, guid, [p1]} = fight([{0.0, -6.0}])
    fire(zone, guid, {:ability, index_of(boss, 84_172)})
    assert eventually(fn -> length(near(zone, @burster, boss)) == 2 end, 3_000)

    to_percent(zone, guid, p1, 60)
    refute encounter_state(zone, guid).captain
    to_percent(zone, guid, p1, 49)
    assert encounter_state(zone, guid).captain
    assert eventually(fn -> length(near(zone, @captain, boss)) == 1 end, 3_000)
    assert :captain_check in timers(zone, guid)
    assert_action(zone, {:yell, :self, {:text_id, 746_438}})
    assert_action(zone, {:cast, {:spawned, :captain}, 84_291, _})
    # Captain's Orders: the crew's scale is the add scale x 1.5
    assert Enum.any?(actions(zone), fn
             {_, {:set_damage_scale, {:spawned, :crew}, scale}} -> abs(scale - 1.5 * HeldHazards.adds(@boss)) < 0.001
             _ -> false
           end)

    # He is killed: after the check the resurrection is on its way (6 s), once.
    [captain] = near(zone, @captain, boss)
    {:ok, :killed, _} = damage(zone, captain.entity.guid, p1, 2_000_000_000)
    fire(zone, guid, :captain_check)
    assert %{rez: true} = encounter_state(zone, guid)
    assert :captain_rez in timers(zone, guid)

    fire(zone, guid, :captain_rez)
    assert eventually(fn -> length(near(zone, @captain, boss)) == 1 end, 3_000)
    assert %{risen: true, rez: false} = encounter_state(zone, guid)
    [risen] = near(zone, @captain, boss)
    entity = Instance.get_creature(zone, risen.entity.guid).entity
    assert_in_delta entity.health * 100 / entity.max_health, 50.0, 2.0

    # ... and not twice.
    {:ok, :killed, _} = damage(zone, risen.entity.guid, p1, 2_000_000_000)
    fire(zone, guid, :captain_check)
    assert %{risen: true, rez: false} = encounter_state(zone, guid)
    fire(zone, guid, :captain_rez)
    Process.sleep(300)
    # (no new captain: the only one the zone knows is the risen one, dead)
    assert Enum.map(near(zone, @captain, boss), & &1.entity.guid) in [[], [risen.entity.guid]]
    assert boss_health(zone, guid) > 0
  end

  test "a wipe: the crew and the captain go with the reset" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])
    fire(zone, guid, {:ability, index_of(boss, 84_172)})
    assert eventually(fn -> length(near(zone, @burster, boss)) == 2 end, 3_000)
    to_percent(zone, guid, p1, 49)
    assert eventually(fn -> length(near(zone, @captain, boss)) == 1 end, 3_000)
    {:ok, _} = Instance.leave(zone, p1)
    assert home_again(zone, guid, boss.position)

    assert eventually(
             fn -> near(zone, @burster, boss) == [] and near(zone, @binder, boss) == [] and near(zone, @captain, boss) == [] end,
             3_000
           )
  end

  test "the packets of his casts and spawns are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -8.0}, {-6.0, -10.0}])

    for spell <- [84_334, 84_155, 84_164, 84_157, 84_172], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    fire(zone, guid, :bloom)
    Process.sleep(6_000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 3
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    assert Enum.any?(packets, &match?({:server_entity_create, _}, &1))
  end
end
