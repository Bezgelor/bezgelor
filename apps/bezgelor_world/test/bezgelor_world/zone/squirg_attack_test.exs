defmodule BezgelorWorld.Zone.SquirgAttackTest do
  @moduledoc """
  "The Squirg and I" (Exile 8811, Dominion 8817; Whitevale; #2994, #2563, #2224) and "The Enemy of My Enemy" (9596 / 9597,
  The Defile): `BezgelorWorld.Scripts.SquirgAttack`. The step asks for ten successes of "Squirg Attack!". The squirg follows
  its player, runs to the target and sits on his head; the level 60 soldier of Whitevale is fought as his level 25 twin.
  Until that fight is over the caster is under the attack's own aura and the spell's prerequisite (18877 / 18889) refuses
  the next: the client reads it and greys the quest action out, so each step here asks it before it presses.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.SquirgAttack
  alias BezgelorWorld.Spell.{Caster, Prerequisite}

  @world 51
  @giver_spot {3996.8, -961.9, 379.1}
  @receiver 46_670
  # The middle of the Blasted Fields' troops; every one of them is within 250 m.
  @field {3750.0, -965.0, 200.0}

  @exile %{
    quest: 8811,
    spell: 45_285,
    prerequisite: 18_877,
    targets: [25_028, 24_309],
    twins: %{25_028 => 48_381, 24_309 => 48_382},
    companion: 46_538,
    helm: 45_290,
    character: [level: 25, faction_id: 167, race: 1]
  }
  @dominion %{
    quest: 8817,
    spell: 45_317,
    prerequisite: 18_889,
    targets: [24_033],
    twins: %{24_033 => 48_380},
    companion: 46_538,
    helm: 45_290,
    character: [level: 25, faction_id: 166, race: 1]
  }

  @grimvault 1061
  @exile_grimvault %{
    quest: 9596,
    spell: 72_895,
    prerequisite: 31_181,
    targets: [54_840, 54_841],
    twins: %{},
    companion: 63_209,
    helm: 72_894,
    field: {4110.5, -1004.2, -4889.7},
    character: [level: 50, faction_id: 167, race: 1]
  }
  @dominion_grimvault %{
    quest: 9597,
    spell: 72_896,
    prerequisite: 31_182,
    targets: [54_824, 54_826],
    twins: %{},
    companion: 63_209,
    helm: 72_894,
    field: {4110.5, -1004.2, -4889.7},
    character: [level: 50, faction_id: 166, race: 1]
  }

  setup do
    # A used unit counts again after its respawn period (300 s): the Dominion side has eight
    # Road Warriors for ten uses.
    BezgelorCore.TimeScale.put_factor!(30)
    on_exit(fn -> BezgelorCore.TimeScale.put_factor!(1) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 852_000 + System.unique_integer([:positive]),
        scripts: scripts()
      )

    {:ok, zone: zone}
  end

  for {name, side} <- [{"Exile", :exile}, {"Dominion", :dominion}] do
    @tag timeout: 300_000
    test "#{name}: the quest action works on target after target, to 10/10 and the hand-in", %{
      zone: zone
    } do
      side = side(unquote(side))
      {id, guid} = accepted(zone, side)

      for n <- 1..10 do
        use_action(zone, guid, side, n)

        assert eventually(fn -> progress(id, side) == n end, 5_000),
               "use #{n}: the objective reads #{progress(id, side)}"

        win(zone, guid, side)
      end

      # The player's own squirg takes the quest in, where they are.
      assert [receiver] = eventually(fn -> mine(zone, guid, @receiver) end, 5_000)
      refute mine(zone, guid, side.companion)
      Instance.update_entity_position(zone, guid, receiver.entity.position)
      Instance.quest_complete(zone, guid, side.quest, 0, false)

      assert eventually(fn -> quest(id, side).state == 3 end, 5_000),
             "handed in: #{inspect(quest(id, side))}"

      assert eventually(fn -> not mine?(zone, guid, @receiver) end, 5_000), "it goes"
      assert script_errors(zone) == []
    end
  end

  test "the client's tables: each attack has its own aura against a second, and the target the helm's" do
    assert Enum.sort(Enum.map(SquirgAttack.quests(), & &1.spell)) == [
             45_285,
             45_317,
             72_895,
             72_896
           ]

    for side <- [@exile, @dominion, @exile_grimvault, @dominion_grimvault] do
      q = SquirgAttack.by_spell(side.spell)
      assert %{quest: quest, helm: helm, companion: companion, twins: twins} = q

      assert {quest, helm, companion, twins} ==
               {side.quest, side.helm, side.companion, side.twins}

      assert Map.get(Store.get_spell4_casting(side.spell), :prerequisiteIdCasterCast) ==
               side.prerequisite

      refute Prerequisite.met?(side.prerequisite, %{auras: [side.spell]})
      assert Prerequisite.met?(side.prerequisite, %{auras: []})
    end
  end

  test "the server binds both scripts by itself" do
    bound = for b <- BezgelorWorld.Script.Registry.rebuild().all, do: {b.type, b.id, b.module}
    for world <- [51, 1061], do: assert({:map, world, SquirgAttack} in bound)
    for q <- SquirgAttack.quests(), do: assert({:spell, q.spell, SquirgAttack.Cast} in bound)
  end

  test "the squirg joins its player where the giver sat, for that player alone, follows, and goes with the quest",
       %{
         zone: zone
       } do
    {_id, guid} = accepted(zone, @exile)

    other =
      come(zone,
        id: character(),
        position: @giver_spot,
        character: @exile.character
      )

    assert [squirg] = eventually(fn -> mine(zone, guid, 46_538) end, 3_000)
    [giver] = creatures_of(zone, 46_520, @giver_spot, 10.0)
    assert distance(squirg.entity.position, giver.entity.position) < 1.0
    assert MapSet.member?(Instance.hidden_units(zone, guid), giver.entity.guid)
    refute mine?(zone, other, 46_538)

    {x, y, z} = @giver_spot
    Instance.update_entity_position(zone, guid, {x - 25.0, y, z})

    assert eventually(
             fn ->
               [%{entity: %{position: at}}] = mine(zone, guid, 46_538)
               distance(at, {x - 25.0, y, z}) < 6.0
             end,
             5_000
           )

    Instance.quest_abandon(zone, guid, 8811)
    assert eventually(fn -> not mine?(zone, guid, 46_538) end, 3_000)
  end

  test "the attack: he runs there, the soldier's level 25 twin wears him and fights, and he comes back",
       %{zone: zone} do
    {_id, guid} = accepted(zone, @exile)
    target = use_action(zone, guid, @exile, 1)
    refute ready?(zone, guid, @exile, 0), "one at a time"

    twin = twin(zone, guid, @exile)
    assert twin.entity.level == 25
    assert auras(twin) == [45_290]
    assert MapSet.member?(Instance.hidden_units(zone, guid), target)
    refute mine?(zone, guid, 46_538), "he is on the head"
    refute ready?(zone, guid, @exile, 0)
    assert eventually(fn -> raw(zone, twin.entity.guid).ai.target_guid == guid end, 3_000)

    # A script's unit: no loot, no experience.
    assert %{no_loot: true, no_experience: true, own_abilities: true} =
             raw(zone, twin.entity.guid).script_flags

    damage(zone, twin.entity.guid, guid, 1_000_000)
    assert ready?(zone, guid, @exile, 3_000)
    assert [back] = eventually(fn -> mine(zone, guid, 46_538) end, 3_000)
    assert distance(back.entity.position, twin.entity.position) < 40.0
    # The soldier is there again one respawn time after the fight (300 s, 10 s here).
    assert eventually(fn -> target not in Instance.hidden_units(zone, guid) end, 15_000)
    assert script_errors(zone) == []
  end

  test "a player who gets away from the twin has the squirg back, and the soldier one respawn time later",
       %{
         zone: zone
       } do
    {_id, guid} = accepted(zone, @exile)
    target = use_action(zone, guid, @exile, 1)
    twin(zone, guid, @exile)
    Instance.update_entity_position(zone, guid, @giver_spot)
    assert ready?(zone, guid, @exile, 20_000)
    assert eventually(fn -> target not in Instance.hidden_units(zone, guid) end, 15_000)
    refute mine?(zone, guid, 48_381) or mine?(zone, guid, 48_382)
  end

  test "the receiver in the pond is there for who has done the step alone", %{zone: zone} do
    {_id, guid} = accepted(zone, @dominion)
    [pond] = Enum.filter(DesignedSpawns.for_world(@world), &(&1.creature_id == @receiver))
    spot = List.to_tuple(pond.position)
    [receiver] = creatures_of(zone, @receiver, spot, 5.0)
    assert receiver.entity.guid in Instance.hidden_units(zone, guid)
    {:ok, _} = Instance.quest_command(zone, guid, {:complete, 8817})

    assert eventually(
             fn -> receiver.entity.guid not in Instance.hidden_units(zone, guid) end,
             3_000
           )

    # (beside him the player's own is not needed)
    Instance.update_entity_position(zone, guid, spot)
    assert eventually(fn -> not mine?(zone, guid, @receiver) end, 3_000)
    Instance.quest_complete(zone, guid, 8817, 0, false)
    assert eventually(fn -> receiver.entity.guid in Instance.hidden_units(zone, guid) end, 3_000)
  end

  for {name, side} <- [{"Exile", :exile}, {"Dominion", :dominion}] do
    test "#{name}: an enemy player wears the squirg for a while and counts once; a friend does not",
         %{zone: zone} do
      side = side(unquote(side))
      other = if side == @exile, do: @dominion, else: @exile
      {id, guid} = accepted(zone, side)

      [enemy, friend] =
        for character <- [other.character, side.character],
            do:
              come(zone,
                id: character(),
                position: @giver_spot,
                character: character
              )

      press_player(zone, guid, side, friend)
      assert ready?(zone, guid, side, 5_000)
      assert progress(id, side) == 0
      refute side.helm in player_auras(zone, friend)

      press_player(zone, guid, side, enemy)
      assert eventually(fn -> side.helm in player_auras(zone, enemy) end, 5_000)
      assert progress(id, side) == 1
      refute ready?(zone, guid, side, 0)

      assert eventually(
               fn -> side.helm not in player_auras(zone, enemy) end,
               SquirgAttack.player_ms() + 3_000
             )

      assert ready?(zone, guid, side, 3_000)
      assert eventually(fn -> mine?(zone, guid, side.companion) end, 3_000)

      # The same one does not count again yet.
      press_player(zone, guid, side, enemy)
      assert ready?(zone, guid, side, 5_000)
      refute side.helm in player_auras(zone, enemy)
      assert progress(id, side) == 1
    end
  end

  test "in another world the enemy player wears it at once, and the attack can be sent again" do
    zone = start_zone(scripts: scripts())
    side = @exile_grimvault
    id = character()
    opts = [position: {100.0, 10.0, 100.0}]
    guid = come(zone, [id: id, character: side.character] ++ opts)

    enemy =
      come(zone, [id: character(), character: @dominion_grimvault.character] ++ opts)

    {:ok, _} = Instance.quest_command(zone, guid, {:add, side.quest})

    press_player(zone, guid, side, enemy)
    assert eventually(fn -> side.helm in player_auras(zone, enemy) end, 3_000)
    assert eventually(fn -> progress(id, side) == 1 end, 3_000)
    refute ready?(zone, guid, side, 0)
    assert ready?(zone, guid, side, SquirgAttack.player_ms() + 3_000)
    refute side.helm in player_auras(zone, enemy)
  end

  test "the body of the last twin does not end the fight with the next", %{zone: zone} do
    # (a body lies for 6 s here)
    BezgelorCore.TimeScale.put_factor!(5)
    {_id, guid} = accepted(zone, @exile)
    first = use_action(zone, guid, @exile, 1)
    win(zone, guid, @exile)
    died = System.monotonic_time(:millisecond)

    use_action(zone, guid, @exile, 2, [first])
    second = twin(zone, guid, @exile).entity.guid
    assert System.monotonic_time(:millisecond) - died < 6_000, "the first body still lies there"

    Process.sleep(max(died + 8_000 - System.monotonic_time(:millisecond), 0))
    assert raw(zone, second).ai.state == :combat
    refute ready?(zone, guid, @exile, 0)
  end

  for {name, side, world, display} <- [
        {"Whitevale", :exile, 51, 2388},
        {"the plaza", :exile_grimvault, 1061, 7257}
      ] do
    test "#{name}: the squirg is seen on the head, also by who comes later, and is gone after the fight" do
      side = side(unquote(side))

      zone =
        start_zone(
          world_id: unquote(world),
          instance_id: 856_000 + System.unique_integer([:positive]),
          scripts: scripts()
        )

      at = Map.get(side, :field, @giver_spot)

      guid =
        come(zone,
          id: character(),
          position: at,
          character: side.character
        )

      {:ok, _} = Instance.quest_command(zone, guid, {:add, side.quest})
      use_action(zone, guid, side, 1)
      unit = twin(zone, guid, side).entity.guid
      head = {3, unquote(display), 0, 0}

      # What those who see him are sent as it comes on, and what who comes into view later is sent (by the zone's own
      # answer to the connection, which leaves out most of a creature's state).
      assert head in visuals(BezgelorProtocol.CreatureView.look_packets(raw(zone, unit)))

      # (he is on his way to his player, away from where he came in)
      [seen] =
        for c <- Instance.creatures_in_view(zone, raw(zone, unit).entity.position, 60.0, true),
            c.entity.guid == unit,
            do: c

      assert head in visuals(BezgelorProtocol.CreatureView.look_packets(seen))

      # The twin is made with it: sent after his create, the client lost it while his model loaded.
      if side.twins != %{},
        do:
          assert(
            {3, unquote(display), 0} in BezgelorProtocol.CreatureView.worn(%{
              raw(zone, unit)
              | auras: %{}
            })
          )

      # Under another look (a Disguise's display) it is another body, which wears nothing.
      disguised = put_in(raw(zone, unit).auras[:look], %{look: 21_631, applied_at: 0})
      assert BezgelorProtocol.CreatureView.worn(disguised) == []

      # Dead he does not wear it, and those who see him are told.
      viewer = viewer()
      BezgelorWorld.CreatureViewers.add(unit, viewer)
      damage(zone, unit, guid, 1_000_000_000)
      assert ready?(zone, guid, side, 3_000)
      refute head in visuals(BezgelorProtocol.CreatureView.look_packets(raw(zone, unit)))
      assert [_ | _] = sent = updates(viewer)
      refute head in visuals([List.last(sent)])
    end
  end

  test "a player who is killed in the fight: it is over, and the soldier stands there again", %{
    zone: zone
  } do
    {_id, guid} = accepted(zone, @exile)
    soldier = use_action(zone, guid, @exile, 1)
    twin = twin(zone, guid, @exile).entity.guid
    BezgelorWorld.GodMode.set(guid, false)
    # (a level 60 soldier beside them does it with one hit)
    Instance.update_entity_position(zone, guid, raw(zone, soldier).entity.position)
    assert eventually(fn -> (state(zone).entities[guid].health || 0) <= 0 end, 20_000)
    assert eventually(fn -> raw(zone, twin) == nil end, 3_000)
    assert soldier not in Instance.hidden_units(zone, guid)
    assert ready?(zone, guid, @exile, 3_000)
  end

  test "a twin who gives up has the squirg go back, however near the player is", %{zone: zone} do
    {_id, guid} = accepted(zone, @exile)
    use_action(zone, guid, @exile, 1)
    twin = twin(zone, guid, @exile).entity.guid
    gives_up(zone, twin)
    assert ready?(zone, guid, @exile, 3_000)
    assert eventually(fn -> mine?(zone, guid, 46_538) end, 3_000)
    assert raw(zone, twin) == nil
  end

  test "another player's area passes the twin by, his own player's takes him", %{zone: zone} do
    {_id, guid} = accepted(zone, @exile)
    use_action(zone, guid, @exile, 1)
    twin = twin(zone, guid, @exile).entity.guid
    at = raw(zone, twin).entity.position

    other =
      come(zone,
        id: character(),
        position: at,
        character: @exile.character
      )

    whirlwind(zone, other, twin)
    refute hurt?(zone, twin)
    refute Map.has_key?(raw(zone, twin).ai.threat_table, other)

    whirlwind(zone, guid, twin)

    assert eventually(fn -> hurt?(zone, twin) end, 5_000), "the same area reaches him"
  end

  test "the twin does another player no damage, and does not fight one who came on his list", %{
    zone: zone
  } do
    {_id, guid} = accepted(zone, @exile)
    use_action(zone, guid, @exile, 1)
    twin = twin(zone, guid, @exile).entity.guid
    at = raw(zone, twin).entity.position

    other =
      come(zone,
        id: character(),
        position: at,
        character: @exile.character
      )

    unit = Instance.spell_world(state(zone)).unit
    assert Caster.damageable?(unit.(guid), unit.(twin))
    refute Caster.damageable?(unit.(other), unit.(twin))

    # As a heal on his player puts them there, above his player.
    on_list(zone, twin, other)
    assert eventually(fn -> not Map.has_key?(raw(zone, twin).ai.threat_table, other) end, 3_000)
    assert %{state: :combat, target_guid: ^guid} = raw(zone, twin).ai

    # It is whom he is there for that decides: were he the other's, the same would keep them and drop his player.
    # (both at once: with nobody left to fight he would give up, and go)
    :ok =
      Instance.update_creature(zone, twin, fn c ->
        c = put_in(c, [:spawn_def, :only_for], other)
        update_in(c.ai.threat_table, &Map.put(&1, other, 1_000_000))
      end)

    assert eventually(fn -> Map.keys(raw(zone, twin).ai.threat_table) == [other] end, 3_000)
  end

  test "an old fight's end does not show the soldier in the middle of a new one", %{zone: zone} do
    {id, guid} = accepted(zone, @exile)
    soldier = use_action(zone, guid, @exile, 1)
    win(zone, guid, @exile)
    won = System.monotonic_time(:millisecond)

    # The quest dropped and taken again: the soldier counts at once, and is seen after the way back into the zone.
    Instance.quest_abandon(zone, guid, 8811)
    assert eventually(fn -> not mine?(zone, guid, 46_538) end, 3_000)
    spot = raw(zone, soldier).entity.position
    Instance.leave(zone, guid)

    ^guid =
      come(zone,
        id: id,
        position: spot,
        character: @exile.character,
        login: false
      )

    {:ok, _} = Instance.quest_command(zone, guid, {:add, 8811})
    assert soldier not in Instance.hidden_units(zone, guid)
    press(zone, guid, @exile, soldier)
    twin(zone, guid, @exile)

    assert System.monotonic_time(:millisecond) - won < 10_000,
           "the first fight's timer still runs"

    Process.sleep(max(won + 12_000 - System.monotonic_time(:millisecond), 0))
    assert soldier in Instance.hidden_units(zone, guid)
  end

  test "the tenth attack of a quest without a receiver has its squirg run too" do
    side = @exile_grimvault

    zone =
      start_zone(
        world_id: @grimvault,
        instance_id: 855_000 + System.unique_integer([:positive]),
        scripts: scripts()
      )

    id = character()
    MemoryStore.save_quest(id, %{id: side.quest, state: 1, flags: 2, objectives: [9], reset: nil})

    guid =
      come(zone,
        id: id,
        position: side.field,
        character: side.character
      )

    assert eventually(fn -> mine?(zone, guid, 63_209) end, 3_000)
    use_action(zone, guid, side, 10)
    assert eventually(fn -> quest(id, side).state == 2 end, 3_000)
    assert mine?(zone, guid, 63_209), "it is on its way"
    win(zone, guid, side)
    refute mine?(zone, guid, 63_209)
  end

  for {name, side} <- [{"9596", :exile_grimvault}, {"9597", :dominion_grimvault}] do
    test "The Enemy of My Enemy #{name}: the quest action works on one target after another" do
      side = side(unquote(side))

      zone =
        start_zone(
          world_id: @grimvault,
          instance_id: 853_000 + System.unique_integer([:positive]),
          scripts: scripts()
        )

      id = character()

      guid =
        come(zone,
          id: id,
          position: side.field,
          character: side.character
        )

      {:ok, _} = Instance.quest_command(zone, guid, {:add, side.quest})

      for n <- 1..3 do
        use_action(zone, guid, side, n)

        assert eventually(fn -> progress(id, side) == n end, 5_000),
               "use #{n}: the objective reads #{progress(id, side)}"

        win(zone, guid, side)
        assert eventually(fn -> mine?(zone, guid, 63_209) end, 3_000)
      end

      assert script_errors(zone) == []
    end
  end

  test "a soldier of the plaza who still wears off his use does not have the squirg sent at him again" do
    zone =
      start_zone(
        world_id: @grimvault,
        instance_id: 854_000 + System.unique_integer([:positive]),
        scripts: scripts()
      )

    side = @exile_grimvault

    guid =
      come(zone,
        id: character(),
        position: side.field,
        character: side.character
      )

    {:ok, _} = Instance.quest_command(zone, guid, {:add, side.quest})
    target = use_action(zone, guid, side, 1)
    twin(zone, guid, side)
    gives_up(zone, target)
    assert ready?(zone, guid, side, 3_000)

    press(zone, guid, side, target)
    # (a squirg that is sent needs at least 0.8 s to him)
    assert ready?(zone, guid, side, 500)
    assert mine?(zone, guid, 63_209)
    refute side.helm in auras(raw(zone, target))
  end

  test "a player who leaves the zone and comes back without relogging can go on", %{zone: zone} do
    {id, guid} = accepted(zone, @exile)
    used = use_action(zone, guid, @exile, 1)
    assert eventually(fn -> progress(id, @exile) == 1 end, 5_000)

    other = start_zone()
    opts = [id: id, character: @exile.character, login: false]
    Instance.leave(zone, guid)
    ^guid = come(other, opts)
    Instance.leave(other, guid)
    ^guid = come(zone, [position: @field] ++ opts)
    assert ready?(zone, guid, @exile, 3_000)

    use_action(zone, guid, @exile, 2, [used])
    assert eventually(fn -> progress(id, @exile) == 2 end, 5_000)
  end

  test "the soldier dies before the squirg is there: it comes back", %{zone: zone} do
    {_id, guid} = accepted(zone, @exile)
    target = use_action(zone, guid, @exile, 1)
    damage(zone, target, guid, 1_000_000_000)
    assert ready?(zone, guid, @exile, 5_000)
    assert eventually(fn -> mine?(zone, guid, 46_538) end, 3_000)
  end

  test "a player who logs back in with the squirg out can send it again", %{zone: zone} do
    {id, guid} = accepted(zone, @exile)
    used = use_action(zone, guid, @exile, 1)
    assert eventually(fn -> progress(id, @exile) == 1 end, 5_000)

    Instance.leave(zone, guid)

    guid =
      come(zone,
        id: id,
        position: @field,
        character: @exile.character
      )

    assert ready?(zone, guid, @exile, 3_000)
    use_action(zone, guid, @exile, 2, [used])
    assert eventually(fn -> progress(id, @exile) == 2 end, 5_000)
  end

  test "a second player can send theirs at the same target", %{zone: zone} do
    {one, guid_one} = accepted(zone, @exile)
    {two, guid_two} = accepted(zone, @exile)
    target = use_action(zone, guid_one, @exile, 1)
    press(zone, guid_two, @exile, target)
    assert eventually(fn -> progress(one, @exile) == 1 and progress(two, @exile) == 1 end, 5_000)
  end

  # The soldier (or his twin) who wears the squirg: the player kills him, and may send it again.
  defp win(zone, guid, side) do
    victim = twin(zone, guid, side)
    damage(zone, victim.entity.guid, guid, 1_000_000_000)
    assert ready?(zone, guid, side, 3_000), "the fight is over"
  end

  defp twin(zone, guid, %{twins: twins} = side) when twins == %{} do
    victim =
      eventually(fn -> Enum.find(units(zone, side), &(side.helm in auras(&1))) end, 5_000)

    assert victim, "a soldier wears the squirg"
    assert eventually(fn -> raw(zone, victim.entity.guid).ai.target_guid == guid end, 3_000)
    victim
  end

  defp twin(zone, guid, side) do
    victim =
      eventually(
        fn ->
          side.twins
          |> Map.values()
          |> Enum.flat_map(&(mine(zone, guid, &1) || []))
          |> Enum.find(&(side.helm in auras(&1)))
        end,
        5_000
      )

    assert victim, "the twin wears the squirg"
    victim
  end

  # The hits of a Whirlwind (the spell its pulses cast: a circle round the caster, no cost, no cooldown).
  # Four of them, or until the first that hurts him: more could kill him, and his body goes after a second here.
  defp whirlwind(zone, guid, target) do
    Enum.reduce_while(1..4, nil, fn n, _ ->
      %{entity: %{position: at}} = raw(zone, target)
      # (where he stands now: he walks)
      Instance.update_entity_position(zone, guid, at)

      Instance.cast_spell(zone, guid, %{
        spell4_id: 57_603,
        user_initiated: false,
        client_cast_id: n
      })

      Process.sleep(500)
      if hurt?(zone, target), do: {:halt, nil}, else: {:cont, nil}
    end)
  end

  defp hurt?(zone, unit) do
    case raw(zone, unit) do
      %{entity: %{health: health, max_health: max}} -> health < max
      nil -> true
    end
  end

  # The player is on the unit's list of foes, above everybody else.
  defp on_list(zone, unit, player) do
    :ok =
      Instance.update_creature(zone, unit, fn c ->
        update_in(c.ai.threat_table, &Map.put(&1, player, 1_000_000))
      end)
  end

  # He stands there again as if nothing had been, as after his leash.
  defp gives_up({world, instance} = zone, unit) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.zone_creatures.creatures[unit], fn c ->
        %{c | ai: %{c.ai | state: :idle, target_guid: nil, threat_table: %{}}}
        |> Map.put(
          :script_flags,
          Map.merge(c[:script_flags] || %{}, %{passive: true, never_fights: true})
        )
      end)
    end)

    # (the script may have taken him away by now)
    assert get_in(raw(zone, unit) || %{}, [:ai, Access.key(:state)]) != :combat
  end

  # The quest action at a player who stands beside.
  defp press_player(zone, guid, side, target) do
    drain_goes()

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: side.spell,
      target_id: target,
      client_cast_id: 6
    })

    assert_receive {:sent, :server_spell_go, _, _}, 5_000
  end

  # Somebody who sees a unit: keeps the visual updates they are sent.
  defp viewer do
    spawn_link(fn ->
      loop = fn loop, kept ->
        receive do
          {:"$gen_cast", {:send_packet, :server_entity_visual_update, data}} ->
            loop.(loop, [{:server_entity_visual_update, data} | kept])

          {:kept, from} ->
            send(from, {:kept, Enum.reverse(kept)})
            loop.(loop, kept)

          _ ->
            loop.(loop, kept)
        end
      end

      loop.(loop, [])
    end)
  end

  defp updates(viewer) do
    send(viewer, {:kept, self()})
    assert_receive {:kept, kept}, 1_000
    kept
  end

  defp visuals([{:server_entity_visual_update, data}]) do
    {:ok, update, _} =
      data
      |> BezgelorProtocol.PacketReader.new()
      |> BezgelorProtocol.Packets.World.ServerEntityVisualUpdate.read()

    update.item_visuals
  end

  # The living units of a creature that are this player's alone, or nil.
  defp mine(zone, guid, creature_id) do
    units =
      for {_, c} <- state(zone).zone_creatures.creatures,
          c.entity.creature_id == creature_id,
          get_in(c, [:spawn_def, :only_for]) == guid,
          c.ai.state != :dead,
          do: c

    if units != [], do: units
  end

  defp mine?(zone, guid, creature_id), do: mine(zone, guid, creature_id) != nil
  defp raw(zone, guid), do: state(zone).zone_creatures.creatures[guid]

  defp auras(creature),
    do: for({_, a} <- Map.get(creature, :auras) || %{}, uniq: true, do: a.spell4_id)

  defp player_auras(zone, guid),
    do: Enum.map(Instance.spell_state(zone, guid).auras, & &1.spell4_id)

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp side(:exile), do: @exile
  defp side(:dominion), do: @dominion
  defp side(:exile_grimvault), do: @exile_grimvault
  defp side(:dominion_grimvault), do: @dominion_grimvault

  # What the server binds in these worlds by itself (the test below), as a test zone loads only what it is given.
  defp scripts do
    [{:map, :all, SquirgAttack, nil}] ++
      for(%{spell: spell} <- SquirgAttack.quests(), do: {:spell, spell, SquirgAttack.Cast, nil})
  end

  # A player whom nobody can kill: the level 60 soldiers round here do it with one hit (a player has the health of their level,
  # whatever a test asks for), and the fight with the twin ends with that, as it should.
  defp come(zone, opts) do
    guid = enter(zone, connection(), opts)
    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp character do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  # A player who took the quest from the Odd Squirg.
  defp accepted(zone, side) do
    id = character()

    guid =
      come(zone,
        id: id,
        position: @giver_spot,
        character: side.character
      )

    Instance.quest_accept(zone, guid, side.quest)

    assert eventually(fn -> match?(%{state: 1}, quest(id, side)) end, 5_000),
           "accepted from the Odd Squirg"

    {id, guid}
  end

  # Press the quest action on a unit it can still be used on, once the client offers it.
  defp use_action(zone, guid, side, n, used \\ []) do
    assert ready?(zone, guid, side, 15_000),
           "use #{n}: the client greys the action out, the player is still under #{side.spell}: " <>
             inspect(Instance.spell_state(zone, guid).auras)

    target = eventually(fn -> target(zone, guid, side, used) end, 15_000)
    assert target, "use #{n}: no unit left to use it on"
    press(zone, guid, side, target.entity.guid)
    remember_use(guid, target.entity.guid)
    target.entity.guid
  end

  defp drain_goes do
    receive do
      {:sent, :server_spell_go, _, _} -> drain_goes()
    after
      0 -> :ok
    end
  end

  # From 25 m, inside the spell's 30 m, on the side with the fewest enemies.
  defp press({world, _} = zone, guid, side, target) do
    %{entity: %{position: {x, y, z}}} = Enum.find(units(zone, side), &(&1.entity.guid == target))

    others =
      for c <- Instance.creatures_in_range(zone, {x, y, z}, 80.0, true), do: c.entity.position

    spot =
      0..15
      |> Enum.map(fn n ->
        {x + 25.0 * :math.cos(n * :math.pi() / 8), y, z + 25.0 * :math.sin(n * :math.pi() / 8)}
      end)
      |> Enum.filter(&BezgelorWorld.Sight.clear?(world, &1, {x, y, z}))
      |> Enum.max_by(fn spot -> others |> Enum.map(&distance(&1, spot)) |> Enum.min() end)

    drain_goes()
    Instance.update_entity_position(zone, guid, spot)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: side.spell,
      target_id: target,
      client_cast_id: 5
    })

    assert_receive {:sent, :server_spell_go, _, _}, 5_000
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  # A soldier counts again after his respawn period, 10 s here (300 s / 30) from the credit, which comes up to 2 s after
  # the press.
  @used_again_ms 13_000
  defp remember_use(guid, unit) do
    uses = Process.get({:uses, guid}, [])
    Process.put({:uses, guid}, [{unit, System.monotonic_time(:millisecond)} | uses])
  end

  defp just_used(guid) do
    since = System.monotonic_time(:millisecond) - @used_again_ms
    for {unit, at} <- Process.get({:uses, guid}, []), at > since, do: unit
  end

  defp target(zone, guid, side, used) do
    hidden = MapSet.union(Instance.hidden_units(zone, guid), MapSet.new(used ++ just_used(guid)))
    Enum.find(units(zone, side), &(not MapSet.member?(hidden, &1.entity.guid)))
  end

  defp units(zone, side),
    do: Enum.flat_map(side.targets, &creatures_of(zone, &1, Map.get(side, :field, @field)))

  # The client's own check (Spell4.prerequisiteIdCasterCast).
  defp ready?(zone, guid, side, timeout) do
    eventually(
      fn ->
        auras = Enum.map(Instance.spell_state(zone, guid).auras, & &1.spell4_id)
        Prerequisite.met?(side.prerequisite, %{auras: auras})
      end,
      timeout
    )
  end

  defp quest(id, side), do: get_in(MemoryStore.dump(id), [:quests, side.quest])
  defp progress(id, side), do: hd(quest(id, side).objectives)
end
