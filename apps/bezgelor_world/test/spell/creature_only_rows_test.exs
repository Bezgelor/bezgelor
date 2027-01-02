defmodule BezgelorWorld.Spell.CreatureOnlyRowsTest.Hand do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:do, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Spell.CreatureOnlyRowsTest do
  @moduledoc """
  Five creatures' attacks have a damage row for players and one more for one to three kinds of creature, named by the row's
  target prerequisite (IsCreature, type 38). The second is a large share of the target's health or a large flat amount:
  the Strain Mauler's Gorge eats his Regurgitated Spawn, the Bunker Buster's bomb breaks the Generator. The condition
  was not checked, so a player took both rows (GitHub #2595).

  A player, and a player's pet, takes the row meant for players, at the strength it had, and not the other. The creatures
  the other names pass its condition. In the world the server spares them all the same, before and after: they are
  friends of who casts it. Here they are of a faction the caster may hurt, so that the row can be seen.

  The second test of each group holds with and without the check: it guards against a rule that keeps a row from
  those it is meant for.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DamageCalculator}

  @gorge 57_675
  @gorge_hit 57_676
  @ram_bomb 29_248
  @time_bomb 29_218
  @lance 82_212
  @lance_cast 81_943
  @poison 45_194

  @mauler 37_969
  @spawn_of_his 53_457
  @buster 22_253
  @charge 22_105
  @generator 21_642
  @laser_target 22_062
  @turrets [21_633, 30_746]
  @super 71_209
  @botherbots [68_101, 71_213]
  @growth 46_387
  @housing_mobs [23_176, 34_264, 34_312]
  # The Repairbot.
  @bot 42_682
  # The unseen unit that casts Mordechai's lasers.
  @hazard 56_572

  # Every condition checked for the five attacks, and every row that names one of them.
  @conditions [23_680, 7_233, 18_225, 28_033, 38_311, 14_046]
  @rows [50_921, 50_922, 50_976, 87_505, 104_979, 138_596, 163_630, 216_258, 216_259]

  # The casters, each with the faction it has in the world.
  @factions %{@mauler => 978, @buster => 170, @charge => 219, @super => 1322, @growth => 218}

  @pos {0.0, 0.0, 0.0}
  @health 10_000

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2, distance)

  defp unit(attrs) do
    Map.merge(
      %{
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        level: 50,
        # Every share is of `max_health`; the health itself is large, so that no hit is cut short by a death.
        health: 1_000_000_000,
        max_health: @health,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true,
        abilities: [],
        action_set: [],
        vitals: %{},
        auras: [],
        class: nil
      },
      attrs
    )
  end

  defp caster(creature_id, faction \\ nil) do
    unit(%{
      guid: 0x4000_0001,
      type: :creature,
      entity_type: 0,
      creature_id: creature_id,
      position: @pos,
      faction: faction || Map.fetch!(@factions, creature_id),
      # Assault power, for the rows that hit by the creature's strength.
      properties: %{35 => 1_000.0}
    })
  end

  defp player, do: unit(%{guid: 0x2000_0001, type: :player, entity_type: 20, position: ahead(5.0), faction: 167})

  # An Engineer's bot beside its player: neither a player nor one of the creatures named.
  defp pet, do: Map.merge(creature(@bot), %{faction: 167, owner_guid: 0x2000_0001})

  # (Of a faction every caster here may hurt. In the world the Regurgitated Spawn, the Botherbots, the Generator, the
  # turrets and the fungus's kin are friends of who casts the attack, which spares them whatever the row says.)
  defp creature(creature_id) do
    unit(%{
      guid: 0x4000_0002,
      type: :creature,
      entity_type: 0,
      creature_id: creature_id,
      position: ahead(5.0),
      faction: 171
    })
  end

  # No deflect, no critical hit, the whole of each hit.
  defp random(95, 103), do: 100
  defp random(_low, high), do: high - 1

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: &random/2,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # Everything a whole cast of `spell4_id` does, the spells it proxies included.
  defp cast(spell4_id, caster, target, at \\ nil) do
    at = at || target
    request = %{spell4_id: spell4_id, target_id: at.guid, target_position: at.position, user_initiated: false}
    {state, _} = Caster.cast(Caster.new(), request, caster, 0)
    assert map_size(state.pending) == 1, "Spell4 #{spell4_id} did not start"
    state |> drain(caster, world([caster, target]), 0, 20) |> Enum.flat_map(&landed/1)
  end

  defp drain(state, caster, world, now, left) do
    case Map.keys(state.pending) do
      [id | _] when left > 0 ->
        {state, actions} = Caster.execute(state, id, caster, now, world)
        actions ++ drain(state, caster, world, now + 1_000, left - 1)

      _ ->
        []
    end
  end

  defp landed({:impact, _ms, _guid, actions, _blocked}), do: Enum.flat_map(actions, &landed/1)
  defp landed(action), do: [action]

  # The hits `target` takes, in the order of the spell's rows.
  defp hits(actions, %{guid: guid}), do: for({:damage, ^guid, amount, _} <- actions, do: amount)

  # The hit of one Spell4Effects row alone, by the same rolls.
  defp hit_of(row_id, caster, target) do
    {:ok, row} = Store.get(:spell4_effects, row_id)
    {:hit, %{adjusted_damage: amount}} = DamageCalculator.calculate(caster, target, row, random: &random/2)
    amount
  end

  # Does one row land on `target`? (As the caster runs each row of an execution.)
  defp lands?(row_id, caster, target) do
    {:ok, row} = Store.get(:spell4_effects, row_id)
    {:ok, spell4} = Store.get(:spells, row.spellId)
    acc = {[%{flags: row.targetFlags, unit: target, effects: []}], [], []}
    {[%{effects: effects}], _, _} = Caster.run_effect(row, spell4, caster, acc, world([caster, target]))
    effects != []
  end

  # The damage over time put on `target`: `{row, hit of one tick, ms between ticks, ms}`.
  defp ticks(actions, %{guid: guid} = target) do
    for {:apply_aura, ^guid, %{periodic: %{tick_ms: tick_ms}} = aura} <- actions do
      [amount] = for {:damage, ^guid, n, _} <- Caster.periodic_tick(aura, target, random: &random/2), do: n
      {aura.effect_id, amount, tick_ms, aura.duration}
    end
  end

  describe "Gorge (the Strain Mauler)" do
    test "takes a player's health by its own hit, not by the fifty times meant for his Regurgitated Spawn" do
      own = hit_of(137_968, caster(@mauler), player())
      assert hits(cast(@gorge_hit, caster(@mauler), player()), player()) == [own]
      # The whole attack casts that hit twice on who stands in the circle.
      assert hits(cast(@gorge, caster(@mauler), player()), player()) == [own, own]
    end

    test "the hit meant for players is as strong as it was, and his spawn passes the other's condition" do
      own = hit_of(137_968, caster(@mauler), player())
      assert own > 0
      assert own in hits(cast(@gorge_hit, caster(@mauler), player()), player())
      assert hits(cast(@gorge_hit, caster(@mauler), creature(@spawn_of_his)), creature(@spawn_of_his)) == [own, 50 * @health]
    end
  end

  describe "Battering Ram Bomb (the Bunker Busters)" do
    test "takes 3,000 and 30% of a player's health, not the 100,000 meant for the Generator" do
      assert hits(cast(@ram_bomb, caster(@buster), player()), player()) == [6_000]
    end

    test "the hit meant for players is as strong as it was, and the Generator and the Laser Target take both" do
      assert 6_000 in hits(cast(@ram_bomb, caster(@buster), player()), player())

      for id <- [@generator, @laser_target],
          do: assert(hits(cast(@ram_bomb, caster(@buster), creature(id)), creature(id)) == [6_000, 100_000])
    end
  end

  describe "Kinetic Lance (Super-Invulnotron, veteran)" do
    test "takes a player's health by its own hit, not by the twice meant for his Botherbots" do
      own = hit_of(216_256, caster(@super), player())
      assert hits(cast(@lance, caster(@super), player()), player()) == [own]
      assert hits(cast(@lance_cast, caster(@super), player()), player()) == [own]
    end

    test "the hit meant for players is as strong as it was, and a Botherbot passes the other's condition" do
      own = hit_of(216_256, caster(@super), player())
      assert own > 0
      assert own in hits(cast(@lance, caster(@super), player()), player())

      for id <- @botherbots do
        bot = creature(id)
        assert hits(cast(@lance, caster(@super), bot), bot) == [hit_of(216_256, caster(@super), bot), 2 * @health]
      end
    end
  end

  describe "Agitated Fungal Poison (the Agitated Fungal Growth)" do
    test "takes 2.5% of a player's health a second, not the 5% meant for three creatures of housing as well" do
      assert ticks(cast(@poison, caster(@growth), player()), player()) == [{104_977, 250, 1_000, 10_000}]
    end

    test "the poison meant for players is as strong as it was, and those creatures take theirs" do
      assert {104_977, 250, 1_000, 10_000} in ticks(cast(@poison, caster(@growth), player()), player())

      for id <- @housing_mobs,
          do:
            assert(
              ticks(cast(@poison, caster(@growth), creature(id)), creature(id)) == [{104_979, 500, 1_000, 10_000}]
            )
    end
  end

  describe "Time Bomb (the Saboteur's Explosive Charge)" do
    test "takes 3,000 of a player's health, not half of it too as of the Generator's" do
      charge = caster(@charge)
      assert hits(cast(@time_bomb, charge, player(), charge), player()) == [3_000]
      refute lands?(163_630, charge, player())
    end

    # (The charge is Friendly To All, 219, and hurts no creature in the world. One of the Dominion's side shows which row
    # is whose.)
    test "the hit meant for players is as strong as it was; the Generator's half and the turrets' row are still theirs" do
      assert 3_000 in hits(cast(@time_bomb, caster(@charge), player(), caster(@charge)), player())
      charge = caster(@charge, 170)

      for id <- [@generator, @laser_target],
          do: assert(5_000 in hits(cast(@time_bomb, charge, creature(id), charge), creature(id)))

      for id <- @turrets, do: assert(lands?(163_630, charge, creature(id)))
    end

    test "the Generator takes its half in place of the 3,000, not on top of it" do
      charge = caster(@charge, 170)
      assert hits(cast(@time_bomb, charge, creature(@generator), charge), creature(@generator)) == [5_000]
    end
  end

  test "a player's pet is not one of the creatures named either" do
    assert hits(cast(@gorge_hit, caster(@mauler), pet()), pet()) == [hit_of(137_968, caster(@mauler), pet())]
    assert hits(cast(@lance, caster(@super), pet()), pet()) == [hit_of(216_256, caster(@super), pet())]
    assert hits(cast(@ram_bomb, caster(@buster), pet()), pet()) == [hit_of(50_975, caster(@buster), pet())]
    # (its row for players, 104977, is for players alone)
    assert ticks(cast(@poison, caster(@growth), pet()), pet()) == []
  end

  # Attacks whose prerequisites are not on the list: `{spell, the row for a creature, that creature, a row for players}`.
  for {name, row, creature_id, players_row} <- [
        {"Molten Torrent (Mordechai's turrets)", 159_649, 26_236, nil},
        {"Rupture (the Logic Essence)", 101_566, 31_170, 101_764},
        {"Corruption Globule (the Web Spire)", 150_265, 56_113, 150_146},
        {"Explode (the Jabbit)", 186_432, 62_595, 186_428},
        {"Explode (the Rowsdower)", 189_211, 62_598, 186_428},
        {"Incinerate (the tanks)", 197_590, 62_543, 187_529},
        {"Pity Punt (the Medic)", 102_461, 21_553, 102_460}
      ] do
    test "#{name}: the creature's row is not a player's or a player's pet's" do
      from = caster(@hazard, 978)
      refute lands?(unquote(row), from, player())
      refute lands?(unquote(row), from, pet())
      assert lands?(unquote(row), from, creature(unquote(creature_id)))
      if unquote(players_row), do: assert(lands?(unquote(players_row), from, player()))
    end
  end

  # Row 86183 is a normal instance's (Prerequisite 14409), 159252 a veteran one's (14893); Molten Torrent proxies them.
  for {difficulty, players_row} <- [{0, 86_183}, {1, 159_252}] do
    test "Molten Torrent at difficulty #{difficulty}: a player takes the player's row and nothing more" do
      from = @hazard |> caster(978) |> Map.put(:difficulty, unquote(difficulty))

      landing =
        for spell4_id <- [39_391, 39_394],
            %{effectType: 8, id: id} <- Store.get_spell4_effects(spell4_id),
            lands?(id, from, player()),
            do: id

      assert landing == [unquote(players_row)]
      own = hit_of(unquote(players_row), from, player())
      assert own > 0
      assert Enum.uniq(hits(cast(39_394, from, player()), player())) == [own]
      assert Enum.all?(hits(cast(39_391, from, player()), player()), &(&1 == own))
    end
  end

  test "Molten Torrent takes twice the health of each of Mordechai's turrets" do
    from = caster(@hazard, 978)
    for id <- [26_236, 26_238], do: assert(Enum.uniq(hits(cast(39_391, from, creature(id)), creature(id))) == [2 * @health])
  end

  # Left out of the rule until the three hits Grund Smash has for players (39559) reach them.
  test "Grund Smash still lands on a player" do
    assert lands?(86_754, caster(@hazard, 978), player())
  end

  test "no other spell row names one of the conditions, on its target or its caster" do
    named =
      for row <- Store.list(:spell4_effects),
          Enum.any?([:prerequisiteIdTargetApply, :prerequisiteIdCasterApply], &(Map.get(row, &1) in @conditions)),
          do: row.id

    assert Enum.sort(named) == @rows
  end

  # A Strain Mauler in a zone casts the whole attack at a player beside him.
  test "a player in the Strain Mauler's Gorge lives through it" do
    zone = start_zone(scripts: [{:map, :all, __MODULE__.Hand, nil}])
    health = 1_000_000
    guid = enter(zone, connection(), position: {0.0, 0.0, -4.0}, health: health, luck: false, character: [level: 48])
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    act = fn actions -> trigger(zone, "Hand", :on_signal, [:do, actions]) end

    act.([{:spawn, @mauler, @pos, tag: :mauler, level: 48, faction: 978}])
    mauler = eventually(fn -> List.first(creatures_of(zone, @mauler, @pos, 5.0)) end, 3_000)
    assert mauler, "no Strain Mauler: #{inspect(script_errors(zone), limit: 3)}"
    act.([{:cast, mauler.entity.guid, @gorge, guid}])

    left = fn ->
      {:ok, entity} = Instance.get_entity(zone, guid)
      entity.health
    end

    assert eventually(fn -> left.() < health end, 6_000), "Gorge did not land"
    # (time for the second hit of the same attack)
    Process.sleep(500)
    assert left.() > div(health, 2), "Gorge took #{health - left.()} of #{health}"
    assert script_errors(zone) == []
  end
end
