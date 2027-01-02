defmodule BezgelorWorld.Script.WorldBossGroupRangeTest do
  @moduledoc """
  Whom a world boss's group-wide hits reach (`BezgelorWorld.Scripts.BossKit.group/2`): the players in the fight, who
  are the ones with something of the kill, inside the spell's own circle, and whoever else is within 40 m of the boss;
  not everyone in the zone, which in the open world is a whole continent. Each boss fights in a zone instance with
  players at several distances. Kraggar's Rending Tremor is in `kraggar_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{AI, EntityId}
  alias BezgelorWorld.Group.{Manager, ZoneHooks}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.WorldBoss
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, HealThreat}

  @health 50_000_000
  # [PMOUNT] Summon Spell - Ground Mount - Equivar
  @equivar 2823
  # `beside` holds the boss, across from the others, so a step toward that one leaves their distances as they are.
  # `fighter` and `gone` have hit him too, and `gone` stands outside the circle by now. `near` and `past` are
  # bystanders at 39 and 41 m, `far` one in the next town.
  @fighters [:beside, :fighter, :gone]
  @bystanders [near: {39.0, 0.0}, past: {41.0, 0.0}, far: {900.0, 0.0}]

  # The fight round a circle of `circle` m.
  defp ring(circle),
    do:
      [beside: {0.0, -6.0}, fighter: {circle - 5.0, 0.0}, gone: {circle + 30.0, 0.0}] ++
        @bystanders

  @bosses ~w(dreamspore gargantua grendelus king-honeygrave king-plush kraggar mechathorn metal-maw metal-maw-prime
             scorchwing sulak tower-engineer-renhakul zoetic)

  # The fight, with the boss's abilities an hour away unless `every` gives them other times. Those of `places` who are
  # in `@fighters` have hit him once.
  defp fight(slug, places, every \\ &quiet/2) do
    boss = Map.fetch!(Registry.world_bosses(), slug)

    abilities =
      boss.encounter.abilities |> Enum.with_index() |> Enum.map(fn {a, i} -> every.(a, i) end)

    encounter = %{boss.encounter | abilities: abilities, auto_attack: false}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    module = encounter.module || BezgelorWorld.Script.Encounter

    zone =
      start_zone(
        scripts: [
          {:map, :all, WorldBoss, boss},
          {:creature, [boss.creature_id], module, encounter}
        ]
      )

    {x, y, z} = boss.position

    players =
      for {{name, {dx, dz}}, i} <- Enum.with_index(places, 1), into: %{} do
        guid =
          enter(zone, connection(),
            id: 8_100 + i,
            position: {x + dx, y, z + dz},
            login: false,
            health: @health,
            character: [level: 50, class: 1]
          )

        :ok = Instance.update_entity(zone, guid, &%{&1 | health: @health, max_health: @health})
        {name, guid}
      end

    :ok = trigger(zone, "WorldBoss(#{slug})", :on_signal, [:summon, %{boss: slug}])

    assert [%{entity: %{guid: guid}}] =
             eventually(
               fn -> list(creatures_of(zone, boss.creature_id, boss.position)) end,
               2_000
             )

    for name <- @fighters,
        player = players[name],
        do: {:ok, :damaged, _} = damage(zone, guid, player, 1)

    ids = for {{name, _}, i} <- Enum.with_index(places, 1), into: %{}, do: {name, 8_100 + i}
    %{zone: zone, boss: boss, guid: guid, module: module, players: players, ids: ids}
  end

  defp quiet(ability, _index), do: %{ability | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0}

  defp list([_ | _] = l), do: l
  defp list(_), do: nil

  defp script_id(f),
    do: Enum.find(script_list(f.zone), &(&1.owner == f.guid and &1.module == f.module)).id

  defp state_of(f), do: elem(Instance.scripts(f.zone, {:state, script_id(f)}), 1)

  defp fire(f, name, data \\ nil),
    do: Instance.scripts(f.zone, {:trigger, script_id(f), :on_timer, [name, data]})

  defp completed(f, spell),
    do: Instance.scripts(f.zone, {:trigger, script_id(f), :on_cast_completed, [spell, []]})

  defp ability(f, spell),
    do: {:ability, Enum.find_index(f.boss.encounter.abilities, &(&1.spell4_id == spell))}

  defp entity(f, name), do: elem(Instance.get_entity(f.zone, f.players[name]), 1)

  # By what the boss's script did: a player out of combat has the health back a quarter of a second later.
  defp hurt?(f, name), do: hits(f, name) > 0
  defp unhurt?(f, name), do: hits(f, name) == 0

  defp hits(f, name) do
    guid = f.players[name]
    Enum.count(actions(f.zone), &match?({_, {:hurt, ^guid, n, _}} when n > 1_000, &1))
  end

  defp standing(f, creature), do: creatures_of(f.zone, creature, f.boss.position, 100.0)

  # Whom the units he called cast `spell` at.
  defp aimed_at(f, spell),
    do: for({_, {:cast, _, ^spell, target}} <- actions(f.zone), into: MapSet.new(), do: target)

  defp guids(f, names), do: MapSet.new(names, &f.players[&1])

  defp assert_the_circle(f) do
    assert hurt?(f, :beside)
    assert hurt?(f, :fighter), "who fights him is hit as far as the circle goes"
    assert hurt?(f, :near), "39 m away is close to him"
    assert unhurt?(f, :past), "41 m away and not in the fight"
    assert unhurt?(f, :gone), "outside the circle"
    assert unhurt?(f, :far), "900 m away"
  end

  defp move(f, name, {dx, dz}) do
    {x, y, z} = f.boss.position

    :ok = Instance.update_entity_position(f.zone, f.players[name], {x + dx, y, z + dz})
  end

  # Zone.Instance's own state, changed by `fun`.
  defp in_the_zone(f, fun) do
    {world, instance} = f.zone
    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fun)
  end

  test "King Plush: King Crusher" do
    f = fight("king-plush", ring(200.0))
    completed(f, 82_499)
    assert_the_circle(f)
  end

  test "Zoetic: Thunderclap" do
    f = fight("zoetic", ring(150.0))
    completed(f, 82_518)
    assert_the_circle(f)
  end

  test "King Honeygrave: Sting of the Swarm" do
    f = fight("king-honeygrave", ring(200.0))
    fire(f, {:sting, 0})
    assert_the_circle(f)
  end

  # Who is in the fight: whoever would have something of the kill (`BezgelorWorld.Group.ZoneHooks.in_fight/3`).
  test "who heals a fighter, who owns a summoned creature that hits and who is grouped with a fighter are in the fight" do
    f =
      fight("king-plush",
        beside: {0.0, -6.0},
        fighter: {95.0, 0.0},
        healer: {150.0, 0.0},
        owner: {150.0, 10.0},
        mate: {99.0, 0.0},
        far_mate: {101.0, 0.0},
        stranger: {97.0, 0.0}
      )

    %{fighter: fighter, healer: healer, owner: owner} = f.players
    in_the_zone(f, &HealThreat.apply(&1, healer, fighter, 1))

    {x, y, z} = f.boss.position
    {:ok, summoned} = Instance.spawn_creature(f.zone, 1, {x + 150.0, y, z + 12.0})

    :ok =
      Instance.update_creature(
        f.zone,
        summoned,
        &Map.merge(&1, %{
          spawn_def: %{summon: owner},
          script_flags: %{passive: true, stationary: true}
        })
      )

    {:ok, :damaged, _} = damage(f.zone, f.guid, summoned, 1)
    group(f, [:fighter, :mate, :far_mate])

    Bezgelor.Events.TestHelpers.subscribe([:combat_kill])
    completed(f, 82_499)
    hurt = for {name, _} <- f.players, hurt?(f, name), do: name

    assert Enum.sort(hurt) == [:beside, :fighter, :healer, :mate, :owner]
    # (a group mate has a share within 100 m of the boss: `credit_range/0`)
    assert unhurt?(f, :far_mate)
    assert unhurt?(f, :stranger)

    # Everyone the kill counts for was hit.
    {:ok, :killed, _} = damage(f.zone, f.guid, f.players.beside, 2_000_000_000)
    creature = f.boss.creature_id

    assert_receive {:event, :combat_kill,
                    %{creature_id: ^creature, participant_character_ids: ids}},
                   3_000

    paid =
      for {name, guid} <- f.players, id <- ids, id != nil, EntityId.player(id) == guid, do: name

    assert :beside in paid and :fighter in paid and :mate in paid
    assert paid -- hurt == []
  end

  defp group(f, names) do
    ids = for name <- names, do: f.ids[name]
    Manager.sync()
    {:ok, group} = Manager.form_group(ids, hd(ids))

    on_exit(fn ->
      for id <- ids do
        Manager.leave_group(id, group)
        Manager.player_offline(id)
      end

      Manager.sync()
    end)
  end

  test "the owner of a pet or of a summoned creature is in the fight from its hit on; nobody in a fight that is over" do
    now = System.monotonic_time(:millisecond)
    cs = Creatures.new(1)
    {{:ok, foe}, cs} = Creatures.spawn(cs, 2, {8350.0, 8000.0, 8000.0})
    {{:ok, pet}, cs} = Creatures.spawn(cs, 1, {8350.0, 8000.0, 8000.0})
    zone = &%{zone_creatures: &1, player_info: %{7 => %{character: %{}}}, entities: %{}}
    assert ZoneHooks.in_fight(zone.(cs), foe, now) == []

    # (he fights already, somebody who is not here: a summoned creature's blow starts no fight)
    busy = Creatures.update(cs, foe, &%{&1 | ai: AI.enter_combat(&1.ai, 8)})
    assert ZoneHooks.in_fight(zone.(busy), foe, now) == []

    for owned <- [%{pet: %{owner: 7}}, %{summon: 7}] do
      cs = Creatures.update(busy, pet, &Map.put(&1, :spawn_def, owned))
      {{:ok, :damaged, _}, cs} = Creatures.damage(cs, foe, pet, 5, now)
      assert ZoneHooks.in_fight(zone.(cs), foe, now) == [7]

      over = Creatures.update(cs, foe, &%{&1 | ai: AI.exit_combat(&1.ai)})
      assert ZoneHooks.in_fight(zone.(over), foe, now) == []
    end

    assert ZoneHooks.in_fight(zone.(cs), 999, now) == []

    # Who would have the boss's reward is in the fight though on none of its lists: hit it, healed one who fights it, or
    # fought what it called. With the fight over they are not.
    fighting = Creatures.update(cs, foe, &%{&1 | ai: AI.enter_combat(&1.ai, pet)})
    assert ZoneHooks.in_fight(zone.(fighting), foe, now) == []

    for note <- [
          &CreatureCombat.hit(&1, 7, now),
          &CreatureCombat.helped(&1, 7),
          &CreatureCombat.fought_adds(&1, 7)
        ] do
      noted = Creatures.update(fighting, foe, note)
      assert ZoneHooks.in_fight(zone.(noted), foe, now) == [7]
      over = Creatures.update(noted, foe, &%{&1 | ai: AI.exit_combat(&1.ai)})
      assert ZoneHooks.in_fight(zone.(over), foe, now) == []
    end

    # Whom it only goes for is in the fight if the kill counts them, and only then.
    noticed = Creatures.update(cs, foe, &%{&1 | ai: AI.enter_combat(&1.ai, 7)})
    counted = AI.get_combat_participants(Creatures.get(noticed, foe, now).ai)
    assert ZoneHooks.in_fight(zone.(noticed), foe, now) == counted
  end

  test "who fought and is dead, elsewhere by now or out of the zone is not hit; back in the circle they are" do
    f =
      fight("king-plush",
        beside: {0.0, -6.0},
        fighter: {20.0, 0.0},
        gone: {20.0, 5.0},
        dead: {25.0, 0.0}
      )

    {:ok, :damaged, _} = damage(f.zone, f.guid, f.players.dead, 1)
    :ok = Instance.update_entity(f.zone, f.players.dead, &%{&1 | health: 0})
    move(f, :fighter, {900.0, 0.0})
    Instance.leave(f.zone, f.players.gone)

    completed(f, 82_499)
    assert hurt?(f, :beside)
    assert unhurt?(f, :fighter)

    for name <- [:gone, :dead] do
      named = Enum.any?(actions(f.zone), fn {_, action} -> names?(action, f.players[name]) end)
      refute named, "#{name}"
    end

    move(f, :fighter, {195.0, 0.0})
    completed(f, 82_499)
    assert hurt?(f, :fighter)
  end

  test "Tower-Engineer Renhakul: the Ice Sheets of Multiple Flash Freeze stay in its 40 m" do
    places = [beside: {0.0, -6.0}, near: {39.0, 0.0}, fighter: {60.0, 0.0}, far: {900.0, 0.0}]
    f = fight("tower-engineer-renhakul", places)
    fire(f, ability(f, 82_355))

    # Three sheets: were the fighter at 60 m in reach, one of them would lie under him.
    sheets = for {_, %{kind: :ice_sheet, position: position}} <- state_of(f).zones, do: position

    assert Enum.sort(sheets) ==
             Enum.sort([entity(f, :beside).position, entity(f, :near).position])
  end

  test "Grendelus: his four Probes' Scorching Beams, whose range is 120 m" do
    f = fight("grendelus", ring(120.0))
    fire(f, ability(f, 63_484))
    assert eventually(fn -> length(standing(f, 56_993)) == 4 end, 3_000)
    fire(f, :probe_beams)
    assert eventually(fn -> MapSet.size(aimed_at(f, 63_478)) > 0 end, 2_000)
    assert aimed_at(f, 63_478) == guids(f, [:beside, :fighter, :near])
  end

  test "Sulak: his crew's Mutant Bloom and Binding pick within 40 m" do
    places = [beside: {0.0, -6.0}, fighter: {30.0, 0.0}, gone: {60.0, 0.0}] ++ @bystanders
    f = fight("sulak", places)
    fire(f, ability(f, 84_172))

    assert eventually(
             fn -> length(standing(f, 73_216)) == 2 and length(standing(f, 73_227)) == 2 end,
             3_000
           )

    # (each round two of the crew pick two different players at random)
    for _ <- 1..12, timer <- [:bloom, :binding], do: fire(f, timer)
    assert aimed_at(f, 84_090) == guids(f, [:beside, :fighter, :near])
    assert aimed_at(f, 84_102) == guids(f, [:beside, :fighter, :near])
  end

  # Dreamspore: the vegetable her spores raise swings Carrot Crush at its victim 21 s after it came, which hurts
  # whoever of her group stands within 6 m of the victim. The victim (`fighter`) is in the fight and stands 150 m from
  # her, with another fighter (`gone`) and a bystander beside them; the vegetable is there.
  @victims [
    beside: {0.0, -6.0},
    fighter: {150.0, 0.0},
    gone: {153.0, 0.0},
    bystander: {150.0, 3.0}
  ]

  defp vegetable(places \\ @victims, victim \\ :fighter) do
    f = fight("dreamspore", places)
    fire(f, {:hallucinate, f.players[victim]})

    assert eventually(
             fn -> length(creatures_of(f.zone, 57_055, f.boss.position, 250.0)) == 1 end,
             3_000
           )

    f
  end

  test "Dreamspore: Carrot Crush hurts its victim in the fight and the fighter beside them, 150 m from her, no bystander there" do
    f = vegetable()
    for name <- [:fighter, :gone, :bystander], do: assert(unhurt?(f, name), "#{name}")

    fire(f, {:veggie, :crush_hit, f.players.fighter})
    for name <- [:fighter, :gone], do: assert(hits(f, name) == 1, "#{name}")
    assert unhurt?(f, :bystander)
  end

  test "Dreamspore: a victim who is not in the fight is hurt within 40 m of her, not beyond" do
    f = vegetable([beside: {0.0, -6.0}, near: {39.0, 0.0}], :near)
    before = hits(f, :near)
    fire(f, {:veggie, :crush_hit, f.players.near})
    assert hits(f, :near) == before + 1

    move(f, :near, {41.0, 0.0})
    fire(f, {:veggie, :crush_hit, f.players.near})
    assert hits(f, :near) == before + 1
  end

  test "Dreamspore: nobody in a town 900 m away is hurt by a Carrot Crush, though its victim fought her" do
    f = vegetable()
    move(f, :fighter, {900.0, 0.0})
    move(f, :gone, {903.0, 0.0})

    fire(f, {:veggie, :dash, f.players.fighter})
    fire(f, {:veggie, :crush, f.players.fighter})
    fire(f, {:veggie, :crush_hit, f.players.fighter})

    assert MapSet.size(aimed_at(f, 80_088)) == 0
    assert MapSet.size(aimed_at(f, 80_083)) == 0
    for name <- [:fighter, :gone], do: assert(unhurt?(f, name), "#{name}")
  end

  test "Dreamspore: no vegetable comes for a victim who is 900 m away by then" do
    f = fight("dreamspore", Keyword.put(@victims, :fighter, {900.0, 0.0}))
    fire(f, {:hallucinate, f.players.fighter})
    refute Enum.any?(actions(f.zone), &match?({_, {:spawn, 57_055, _, _}}, &1))
  end

  test "Dreamspore: a vegetable that was killed swings no more" do
    f = vegetable()
    [%{entity: %{guid: guid}}] = creatures_of(f.zone, 57_055, f.boss.position, 250.0)
    {:ok, :killed, _} = damage(f.zone, guid, f.players.beside, 2_000_000_000)

    fire(f, {:veggie, :crush_hit, f.players.fighter})
    for name <- [:fighter, :gone], do: assert(unhurt?(f, name), "#{name}")
  end

  test "nobody on a taxi in flight is hit, in the fight or not" do
    f = fight("king-plush", beside: {0.0, -6.0}, fighter: {100.0, 0.0}, near: {30.0, 0.0})
    taxi = BezgelorWorld.Taxi.vehicle(f.boss.world_id)

    for name <- [:fighter, :near],
        do: {:ok, _} = Instance.board_taxi(f.zone, f.players[name], taxi)

    completed(f, 82_499)
    assert hurt?(f, :beside)
    assert unhurt?(f, :fighter)
    assert unhurt?(f, :near)
  end

  test "nobody on a taxi in flight is hit by what else a boss's script deals: Kraggar's quake, his 30 m round" do
    f = fight("kraggar", beside: {0.0, -6.0}, fighter: {20.0, 0.0}, near: {25.0, 0.0})
    taxi = BezgelorWorld.Taxi.vehicle(f.boss.world_id)
    {:ok, _} = Instance.board_taxi(f.zone, f.players.near, taxi)

    fire(f, {:quake_pulse, 3_000})
    assert hurt?(f, :beside)
    assert hurt?(f, :fighter)
    assert unhurt?(f, :near)
  end

  test "nobody on a taxi in flight is in Gargantua's bubble when it ends" do
    f = fight("gargantua", beside: {0.0, -6.0}, fighter: {20.0, 0.0}, near: {22.0, 0.0})
    taxi = BezgelorWorld.Taxi.vehicle(f.boss.world_id)
    fire(f, ability(f, 82_916))
    assert %{centre: {cx, _, cz}} = eventually(fn -> state_of(f).bubble end, 3_000)
    {x, _, z} = f.boss.position
    move(f, :fighter, {cx - x, cz - z})
    move(f, :near, {cx - x + 2.0, cz - z})
    {:ok, _} = Instance.board_taxi(f.zone, f.players.near, taxi)

    before = hits(f, :near)
    fire(f, :euthanize)
    assert hurt?(f, :fighter)
    assert hits(f, :near) == before
  end

  test "who rides a mount of their own is hit as one on foot is: in the fight in the circle, a bystander near him" do
    f =
      fight("king-plush",
        beside: {0.0, -6.0},
        rider: {100.0, 0.0},
        near: {39.0, 0.0},
        past: {41.0, 0.0}
      )

    for name <- [:rider, :near, :past] do
      Instance.cast_spell(f.zone, f.players[name], %{spell4_id: @equivar})
      assert eventually(fn -> mounted?(f, f.players[name]) end, 5_000), "#{name} does not ride"
    end

    {:ok, :damaged, _} = damage(f.zone, f.guid, f.players.rider, 1)
    assert mounted?(f, f.players.rider)

    completed(f, 82_499)
    assert hurt?(f, :rider)
    assert hurt?(f, :near)
    assert unhurt?(f, :past)
  end

  defp mounted?(%{zone: {world, instance}}, guid) do
    state = GenServer.call(Instance.via_tuple(world, instance), :get_state)
    is_map(state.player_info[guid].mount)
  end

  # The rule for all thirteen: whatever he does in the first ten seconds with all his abilities at work, no action
  # names a bystander from 130 m on; what a spell of his hits by its own shape is not in the actions. (The longest shape of the client's, Metal Maw
  # Prime's Tri-Plasma Beam, ends at 119 m, its farthest corner at 121 m.) It does not see what comes later or in
  # another phase: King Crusher's slam (14 s), Carrot Crush (26 s), Zoetic's guardians (40 s), Scorchwing's egg
  # (120 s), Kraggar's Collapse (his fourth phase). The first two have tests of their own above, the Collapse in
  # `kraggar_test.exs`.
  @away [beside: {0.0, -6.0}, outside: {130.0, 0.0}, far: {900.0, 0.0}]

  for slug <- @bosses do
    @tag timeout: 120_000
    test "#{slug}: ten seconds of his abilities leave the bystanders from 130 m on alone" do
      f =
        fight(unquote(slug), @away, fn ability, index ->
          %{ability | first_ms: 200 + 300 * index, every_ms: 2_000, jitter_ms: 0}
        end)

      away = [f.players.outside, f.players.far]

      seen =
        for _ <- 1..50, reduce: MapSet.new() do
          seen ->
            Process.sleep(200)
            for {_, action} <- actions(f.zone), into: seen, do: action
        end

      assert Enum.any?(seen, &match?({:cast, :self, _, _}, &1)), "he cast nothing"
      assert Enum.filter(seen, fn action -> Enum.any?(away, &names?(action, &1)) end) == []
    end
  end

  test "the list above is every world boss" do
    assert Enum.sort(Map.keys(Registry.world_bosses())) == @bosses
  end

  # Is the unit id anywhere in the action?
  defp names?(guid, guid), do: true
  defp names?(term, guid) when is_tuple(term), do: term |> Tuple.to_list() |> names?(guid)
  defp names?([head | tail], guid), do: names?(head, guid) or names?(tail, guid)
  defp names?(%_{}, _guid), do: false
  defp names?(term, guid) when is_map(term), do: term |> Map.to_list() |> names?(guid)
  defp names?(_term, _guid), do: false
end
