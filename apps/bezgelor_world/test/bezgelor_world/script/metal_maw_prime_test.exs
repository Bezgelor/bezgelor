defmodule BezgelorWorld.Script.MetalMawPrimeTest do
  @moduledoc """
  Metal Maw Prime (world boss, public event 177, Whitevale) at Level 2, in a zone instance: the
  lifecycle every world boss shares and the mechanics of `BezgelorWorld.Scripts.MetalMawPrime`:
  the three burning lines of the Tri-Plasma Beam, Genetic Transfiguration's auras, Discombobulate's
  pull and blast, the Reckless Plasma Barrage (untargetable in the air, missiles that land, the
  Astro Drop), the Repair Drones and System Upgrade at 60% and 30%. Abilities do not fire by
  themselves (their first cast is an hour away); the tests call them.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{MetalMawPrime, WorldBoss}

  @boss 26_190
  @slug "metal-maw-prime"
  @script "WorldBoss(metal-maw-prime)"

  test "the data: public event 177, world 51 shared with Kraggar, 10 abilities, System Upgrade at 60% and 30%" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 177
    assert boss.world_id == 51
    assert boss.kill_objective_id == 578
    assert boss.countdown_objective_id == 2685
    assert boss.level == 50
    assert boss.encounter.auto_attack == [83_009]
    assert Enum.map(boss.encounter.phases, & &1.health_below) == [100.0, 60.0, 30.0]
    assert [{:cast, :self, 83_006, _}] = Enum.at(boss.encounter.phases, 1).on_enter

    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) ==
             [69_615, 66_458, 66_604, 82_983, 82_997, 68_529, 66_606, 66_608, 66_608, 66_611]

    # Kraggar, Grendelus, King Plush and Metal Maw Prime are bound to world 51: each map script has its slug.
    slugs = for {WorldBoss, %{slug: slug}} <- Registry.lookup(:map, 51), do: slug
    assert Enum.sort(slugs) == ["grendelus", "king-plush", "kraggar", "metal-maw-prime"]
    assert [{MetalMawPrime, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)
  end

  defp tough(player, zone) do
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    player
  end

  defp health(zone, player), do: elem(Instance.get_entity(zone, player), 1).health

  defp position(zone, player), do: elem(Instance.get_entity(zone, player), 1).position

  # From the boss as he stands now: he goes for who hit him first.
  defp from_him(zone, guid, player) do
    {bx, _, bz} = Instance.get_creature(zone, guid).entity.position
    {x, _, z} = position(zone, player)
    :math.sqrt((x - bx) ** 2 + (z - bz) ** 2)
  end

  defp list([_ | _] = l), do: l
  defp list(_), do: nil

  # A quiet boss (no ability fires by itself), summoned, with players that have hit it: a creature's spells
  # reach the players on its threat list.
  defp fight(offsets, ability_gap \\ 3_600_000) do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: ability_gap, every_ms: nil, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], MetalMawPrime, encounter}])
    {x, y, z} = boss.position

    players =
      for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
        enter(zone, connection(), id: 7_960 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
        |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [prime] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = prime.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == MetalMawPrime)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))

  test "summon, arrival at his anchor at level 50, phases at 60% and 30% cast System Upgrade, the kill completes event 177" do
    {zone, boss, guid, [p1]} = fight([{6.0, 0.0}])
    assert %{177 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid).entity.level == 50
    assert Map.new(public_events(zone)[177].objective_states, &{&1.id, &1.status})[578] == :active
    _ = boss

    target = fn pct -> trunc(Instance.get_creature(zone, guid).entity.max_health * pct / 100) end
    {:ok, _, _} = damage(zone, guid, p1, Instance.get_creature(zone, guid).entity.health - target.(55))
    assert eventually(fn -> encounter_state(zone, guid).phase == 2 end, 2_000)
    assert_action(zone, {:cast, :self, 83_006, _})

    {:ok, _, _} = damage(zone, guid, p1, Instance.get_creature(zone, guid).entity.health - target.(25))
    assert eventually(fn -> encounter_state(zone, guid).phase == 3 end, 2_000)

    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)
    assert %{177 => %{status: :success, objectives: %{578 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  test "Tri-Plasma Beam: three burning lines for 27 s after the cast, 4.0 x assault power a second to whoever is in one" do
    # One player in the way of the center line, one 60 m off to the side.
    {zone, boss, guid, [in_line, aside]} = fight([{0.0, -25.0}, {60.0, 0.0}])
    before = {health(zone, in_line), health(zone, aside)}

    fire(zone, guid, {:ability, index_of(boss, 66_458)})
    assert_action(zone, {:cast, :self, 66_458, _})
    assert [%{kind: :tri_plasma_beam, turn_every_ms: 10_000}] = Map.values(encounter_state(zone, guid).zones)

    # The 3 s of the two casts, then a tick a second.
    assert eventually(fn -> health(zone, in_line) < elem(before, 0) - 2_000 end, 8_000)
    first = health(zone, in_line)
    assert eventually(fn -> health(zone, in_line) < first - 1_000 end, 3_000)
    assert health(zone, aside) == elem(before, 1)
  end

  test "Genetic Transfiguration: those the line hits are deconstructed, he is reconstructed" do
    {zone, boss, guid, [in_line, aside]} = fight([{0.0, -25.0}, {60.0, 0.0}])
    fire(zone, guid, {:ability, index_of(boss, 82_983)})
    assert_action(zone, {:cast, :self, 82_983, _})
    # (the line is aimed at the player who is the only one in reach; 4 s later the auras go on)
    assert_action(zone, {:apply_aura, ^in_line, 82_984, _}, 6_000)
    assert_action(zone, {:apply_aura, :self, 82_985})
    refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^aside, 82_984, _}}, &1))
  end

  test "Discombobulate: who is in the fight is pulled to him from 15 to 70 m away, a bystander from 40 m at most" do
    {zone, boss, guid, [_near, fighter]} = fight([{0.0, -5.0}, {0.0, -60.0}])
    {x, y, z} = boss.position

    [close, away] =
      for {dx, i} <- [{30.0, 1}, {60.0, 2}] do
        enter(zone, connection(),
          id: 7_970 + i,
          position: {x + dx, y, z},
          login: false,
          health: 50_000_000,
          character: [level: 50, class: 1]
        )
        |> tough(zone)
      end

    fire(zone, guid, :disco_pull)
    pulled = for {_, {:push, who, _}} <- actions(zone), do: who
    assert Enum.sort(pulled) == Enum.sort([fighter, close])
    assert position(zone, away) == {x + 60.0, y, z}
  end

  test "Discombobulate: everyone 15 to 70 m away is pulled to him, and the blast hits those within 15 m when the cast has run" do
    {zone, boss, guid, [far, near, outside]} = fight([{0.0, -40.0}, {0.0, -5.0}, {0.0, -90.0}])
    {bx, _, bz} = boss.position
    before = {health(zone, far), health(zone, near), health(zone, outside)}

    fire(zone, guid, {:ability, index_of(boss, 82_997)})
    assert_action(zone, {:cast, :self, 82_997, _})
    # The pull comes at the start: 40 m becomes 8 m; the one 5 m away and the one 90 m away stay.
    assert eventually(fn -> from_him(zone, guid, far) < 9.0 end, 2_000)
    {_, _, nz} = position(zone, near)
    assert abs(nz - bz) < 6.0
    {_, _, oz} = position(zone, outside)
    assert abs(oz - bz) > 80.0
    _ = bx

    # The blast when the 4 s cast has run.
    assert eventually(fn -> health(zone, far) < elem(before, 0) - 5_000 and health(zone, near) < elem(before, 1) - 5_000 end, 6_000)
    assert health(zone, outside) == elem(before, 2)
  end

  test "Discombobulate does not pull a player in Void Slip's Void (GitHub #1039)" do
    {zone, _boss, guid, [slipped, other]} = fight([{0.0, -40.0}, {0.0, -30.0}])
    {_, _, before} = position(zone, slipped)
    in_the_void? = slip_into_void(zone, slipped)

    fire(zone, guid, :disco_pull)
    {_, _, after_pull} = position(zone, slipped)
    assert in_the_void?.()
    assert abs(after_pull - before) < 1.0
    assert for({_, {:push, who, _}} <- actions(zone), do: who) == [other]
    assert eventually(fn -> from_him(zone, guid, other) < 9.0 end, 2_000)
  end

  test "Genetic Transfiguration: a line that meets only a player in Void Slip's Void does not reconstruct him (GitHub #1039)" do
    {zone, boss, guid, [slipped, _aside]} = fight([{0.0, -25.0}, {60.0, 0.0}])
    # (the line towards the smaller z, on which only the first player stands)
    line = %{position: boss.position, yaw: 0.0}

    reconstructed? = fn ->
      Enum.any?(actions(zone), &match?({_, {:apply_aura, :self, 82_985}}, &1))
    end

    in_the_void? = slip_into_void(zone, slipped)
    fire(zone, guid, :transfig, line)
    assert in_the_void?.()
    refute reconstructed?.()

    # Control: the same line, the player back.
    assert eventually(fn -> not in_the_void?.() end, 6_000)
    fire(zone, guid, :transfig, line)
    assert_action(zone, {:apply_aura, ^slipped, 82_984, _})
    assert reconstructed?.()
  end

  test "Reckless Plasma Barrage: untargetable in the air, missiles that land under players, then the Astro Drop and he lands" do
    {zone, boss, guid, [p1]} = fight([{0.0, -12.0}])
    before = health(zone, p1)

    fire(zone, guid, {:ability, index_of(boss, 66_606)})
    assert_action(zone, {:cast, :self, 66_606, _})
    assert encounter_state(zone, guid).flight == :bombarding
    assert {:error, :invulnerable} = damage(zone, guid, p1, 1)

    # After the 2.3 s cast the hands fire: a circle under the player, and half a second on, the hit.
    assert_action(zone, {:cast, {:spawned, _}, 66_608, _}, 6_000)
    assert eventually(fn -> health(zone, p1) < before - 1_000 end, 6_000)

    fire(zone, guid, :crash)
    assert_action(zone, {:cast, :self, 66_611, _}, 3_000)
    fire(zone, guid, :landed)
    assert encounter_state(zone, guid).flight == nil
    assert {:ok, :damaged, _} = damage(zone, guid, p1, 1)
  end

  test "Deploy Repair Drones: three drones tend him while they live, and go after 120 s" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])
    fire(zone, guid, {:ability, index_of(boss, 68_529)})
    assert_action(zone, {:cast, :self, 68_529, _})
    assert eventually(fn -> length(creatures_of(zone, 58_695, boss.position, 100.0)) == 3 end, 3_000)

    # Hurt, he is repaired: 1% of his health for each of the three.
    max = Instance.get_creature(zone, guid).entity.max_health
    {:ok, _, _} = damage(zone, guid, p1, div(max, 2))
    low = Instance.get_creature(zone, guid).entity.health
    fire(zone, guid, :repair_tick)
    assert eventually(fn -> Instance.get_creature(zone, guid).entity.health >= low + trunc(max * 0.03) - 10 end, 2_000)

    fire(zone, guid, :repair_gone)
    assert eventually(fn -> creatures_of(zone, 58_695, boss.position, 100.0) == [] end, 2_000)
  end

  test "Point Blank Plasma Beam: Destructo Drones come out of the cast and go after 3 s" do
    {zone, boss, guid, _} = fight([{0.0, -8.0}])
    fire(zone, guid, {:ability, index_of(boss, 66_604)})
    assert_action(zone, {:cast, :self, 66_604, _})
    assert eventually(fn -> length(creatures_of(zone, 58_649, boss.position, 100.0)) == 2 end, 5_000)
    fire(zone, guid, :destructo_gone)
    assert eventually(fn -> creatures_of(zone, 58_649, boss.position, 100.0) == [] end, 2_000)
  end

  test "a wipe in the middle of his flight: he is home, at full health and open to be hit, and the drones are gone" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])

    {:ok, _, _} =
      damage(zone, guid, p1, div(Instance.get_creature(zone, guid).entity.max_health, 5))

    fire(zone, guid, :destructo)

    assert eventually(
             fn -> length(creatures_of(zone, 58_649, boss.position, 100.0)) == 2 end,
             3_000
           )

    fire(zone, guid, {:ability, index_of(boss, 66_606)})
    assert encounter_state(zone, guid).flight == :bombarding
    {:ok, _} = Instance.leave(zone, p1)
    assert home_again(zone, guid, boss.position)
    assert encounter_state(zone, guid).flight == nil
    assert eventually(fn -> creatures_of(zone, 58_649, boss.position, 100.0) == [] end, 3_000)
  end

  test "the packets of his casts, spawns and hazards are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -8.0}, {-6.0, -10.0}])

    for spell <- [69_615, 66_604, 82_983, 66_458], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    Process.sleep(14000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 4
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
  end
end
