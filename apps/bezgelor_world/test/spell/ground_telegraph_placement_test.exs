defmodule BezgelorWorld.Spell.GroundTelegraphPlacementTest do
  @moduledoc """
  Where a ground-targeted spell's telegraphs are placed (`Spell.Caster.telegraphs/3`). The client files a
  spell's TelegraphDamage rows by targetTypeFlags (0x1 the caster, 0x2 the target, 0x8 the field position)
  and places a row with no flag nowhere (WildStar64.exe 0x14056259e, 0x140541130).

    * Rocket Barrage (36177, "Storm the Gates" 4670, GitHub #1735): its one row (9327, a 5 m circle) has no
      flag, which the client draws nowhere; the server took it under the pilot, so the Murgh it was aimed
      at took nothing. A ground cast's row with no flag is now at the point too (designed).
    * Concussion Grenade (28562): its row has flag 0x8, so its circle is at the point, not under the thrower.
    * The Omni-Plasmic Grenade (35177), the soldier's Frag Grenade (60793) and 115 other spells: their row is the
      ground reticle (telegraphDamageFlags 0x100) with the caster's flag. The client shows it at the aimed point
      (0x14053a210); the server had it round the thrower, who hit what stood beside them.

  The harness is `Spell.AoeTargetLimitTest`'s.

  An area spell takes at most its AoE target count (Spell4AoeTargetConstraints `targetCount`, the
  tooltips' `$(spell=N.aoeTc)`), the units it is for, by its `targetSelection`
  (`BezgelorWorld.Spell.AoeTargets`), with the client's tables: Mending Probes (41333: "yourself
  and 4 allies", Closest, preferred: no probes of this Medic yet), Atomic Surge (32351: 5 closest
  foes in a 12 m circle), Nullifier (70757: no constraints), and every level 1-15 class ability
  and creature spell that has a limit.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorData.{CreatureAbilities, DataDir, Store}
  alias BezgelorWorld.Spell.{AoeTargets, Caster, PlayerProperties, Unit, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @pos {100.0, 0.0, 100.0}
  @exile 167
  # A Dominion creature: hostile to Exile players (167); 171 is friendly to them (M.A.C.).
  @hostile 166

  defp player(guid, class, position, attrs \\ %{}) do
    vitals =
      for v <- [15, 18], {:ok, c} <- [Vital.canonical(v, class)], into: %{}, do: {c, 1_000.0}

    Map.merge(
      %{
        guid: guid,
        type: :player,
        entity_type: 20,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: @exile,
        level: 15,
        health: 1_000,
        max_health: 1_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(class, 15) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
        alive?: true,
        class: class,
        vitals: vitals,
        abilities: [],
        action_set: [],
        auras: [],
        aura_casters: []
      },
      attrs
    )
  end

  defp creature(guid, position, faction, cid \\ 70_967) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: cid,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 15,
        health: 1_000,
        max_health: 1_000
      },
      spawn_def: %{faction1: faction, faction2: faction, entity_type: 0},
      ai: AI.new(position)
    })
  end

  # `distance` m from the caster, `degrees` round from its facing.
  defp at(distance, degrees \\ 0.0),
    do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2 + degrees * :math.pi() / 180, distance)

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        lo, hi when hi <= 103 -> div(lo + hi, 2)
        _lo, hi -> hi
      end
    }
  end

  # Cast and execute `spell4_id` from `caster` among `units`: the execution's actions.

  defp run(spell4_id, caster, units, point) do
    request = %{spell4_id: spell4_id, client_cast_id: 7, target_id: 0, ground_position: point}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 1_000)

    case for({:schedule, _, id} <- actions, do: id) do
      [cast_id | _] -> Caster.execute(state, cast_id, caster, 1_000, world([caster | units]))
      [] -> {state, actions}
    end
  end

  # The units an aimed cast of `spell4_id` lands an effect on, its proxies' executions included.
  defp hit(spell4_id, caster, units, point) do
    {state, actions} = run(spell4_id, caster, units, point)

    later =
      for {:schedule, ms, id} <- actions,
          do: elem(Caster.execute(state, id, caster, 1_000 + ms, world([caster | units])), 1)

    (actions ++ List.flatten(later))
    |> Enum.flat_map(fn
      {:impact, _ms, guid, _effects, _} -> [guid]
      {:damage, guid, _, _} -> [guid]
      {:cc, guid, _} -> [guid]
      {:spell_success, _, guids} -> guids
      _ -> []
    end)
    |> Enum.uniq()
  end

  test "Rocket Barrage lands where it is aimed, 20 m off, on the Murgh and the hut script unit there" do
    pilot = player(0x2000_0001, 1, @pos)
    murgh = creature(0x4000_0011, at(20.5), @hostile, 22_373)
    hut = creature(0x4000_0012, at(19.0, 3.0), @hostile, 17_333)
    near_pilot = creature(0x4000_0013, at(2.0), @hostile, 22_374)

    targets = hit(36_177, pilot, [murgh, hut, near_pilot], at(20.0))
    assert murgh.guid in targets and hut.guid in targets
    refute near_pilot.guid in targets
  end

  test "placed at a point: flag 0x8 rows and rows with no flag at the point; elsewhere as before" do
    {:ok, grenade} = Store.get(:spells, 28_562)
    {:ok, barrage} = Store.get(:spells, 36_177)
    thrower = player(0x2000_0001, 1, @pos)
    point = at(15.0)

    # Concussion Grenade (28562): its row has flag 0x8.
    assert [%{position: ^point}] = Caster.telegraphs(grenade, thrower, point)
    # Without a point (a cast the server places itself) it stays on the caster.
    assert [%{position: @pos}] = Caster.telegraphs(grenade, thrower)
    # Rocket Barrage (36177): its one row has no flag.
    assert [%{position: ^point}] = Caster.telegraphs(barrage, thrower, point)
    assert [%{position: @pos}] = Caster.telegraphs(barrage, thrower)
  end

  test "the GOOP Cannon's circles are at the point, not at the feet of who fires it (#1446)" do
    # Its rows: 11173, the reticle, with no flag (under the caster until #1735), and 2120, with the target's.
    {:ok, cannon} = Store.get(:spells, 36_528)
    thrower = player(0x2000_0001, 1, @pos)
    point = at(15.0)

    assert [%{position: ^point}, %{position: ^point}] = Caster.telegraphs(cannon, thrower, point)
  end

  # TelegraphDamage.telegraphDamageFlags 0x100: the ground reticle, shown while the player aims.
  @reticle 0x100
  @ground_spell 4

  defp rows(spell4_id), do: Store.get_spell4_telegraphs(spell4_id)

  defp flags(row), do: Map.get(row, :targetTypeFlags) || 0
  defp reticle?(row), do: Bitwise.band(Map.get(row, :telegraphDamageFlags) || 0, @reticle) != 0

  # A row that is placed at the point whether it is a reticle or not: the target's flag, the field's, or none.
  defp point_row?(row), do: flags(row) == 0 or Bitwise.band(flags(row), 0xA) != 0

  # The ground spells the reticle rule moves: a reticle row with the caster's flag.
  defp reticle_spells do
    for spell <- Store.list(:spells),
        Enum.any?(rows(spell.id), &(reticle?(&1) and not point_row?(&1))),
        Store.spell4_target_type(spell) == @ground_spell,
        do: spell
  end

  test "every ground spell's reticle rows are at the point (117 spells), its other rows where they were" do
    thrower = player(0x2000_0001, 1, @pos)
    point = at(15.0)
    spells = reticle_spells()
    assert length(spells) == 117

    # Potions, soldier grenades, Voidspring, Tether Mine, Rotten Eggs, the Orbital Laser (39 m circles, range
    # 100 m) and the Eldan Beacon (a 40 m circle, range 40 m: the client shows it at the aimed point as any other).
    listed = [
      35_169,
      35_177,
      35_181,
      35_182,
      60_793,
      60_832,
      39_134,
      38_860,
      72_383,
      72_636,
      40_557,
      56_441
    ]

    assert listed -- Enum.map(spells, & &1.id) == []

    wrong =
      for spell <- spells,
          {row, t} <- Enum.zip(rows(spell.id), Caster.telegraphs(spell, thrower, point)),
          expected = if(reticle?(row) or point_row?(row), do: point, else: @pos),
          t.position != expected,
          do: {spell.id, row.id, t.position}

    assert wrong == [], "#{length(wrong)} rows misplaced: #{inspect(Enum.take(wrong, 8))}"

    # Without a point (a cast the server places itself) they stay on the caster.
    for spell <- spells,
        t <- Caster.telegraphs(spell, thrower),
        do: assert(t.position == @pos, "Spell4 #{spell.id}")
  end

  test "creatures' ground spells: none has a reticle row, and each row lies where it did" do
    caster = creature(0x4000_0031, @pos, @hostile)
    target = at(12.0)
    moved = {elem(target, 0) - elem(@pos, 0), elem(target, 2) - elem(@pos, 2)}

    spells =
      for {_creature, {_source, ids}} <-
            CreatureAbilities.build(DataDir.resolve("creature_abilities.json")),
          id <- ids,
          {:ok, spell} <- [Store.get(:spells, id)],
          Store.spell4_target_type(spell) == @ground_spell,
          uniq: true,
          do: spell

    assert length(spells) > 100

    # A row's own offset moves with it: compared with the same row placed on the creature.
    for spell <- spells do
      placed =
        Enum.zip(Caster.telegraphs(spell, caster), Caster.telegraphs(spell, caster, target))

      for {row, {%{position: {x0, _, z0}}, %{position: {x, _, z}}}} <-
            Enum.zip(rows(spell.id), placed) do
        refute reticle?(row), "Spell4 #{spell.id}, row #{row.id} is a reticle"
        {dx, dz} = if point_row?(row), do: moved, else: {0.0, 0.0}
        message = "Spell4 #{spell.id}, row #{row.id}: moved #{inspect({x - x0, z - z0})}"
        assert_in_delta x - x0, dx, 0.001, message
        assert_in_delta z - z0, dz, 0.001, message
      end
    end
  end

  # What a client is shown of a cast: the entries of its ServerSpellGo that name `guid` with an effect on it
  # (a damage result, a Fluff or a signal row).
  defp go_entries(actions, guid) do
    for {:to_all, :server_spell_go, bin} <- actions,
        entry <- Decode.go(bin).targets,
        entry.unit_id == guid,
        entry.effects != [],
        do: entry
  end

  # The same, as a short text for a failure: every Go's unit and effect ids, and the kinds of the other actions.
  defp go_summary(actions) do
    gos =
      for {:to_all, :server_spell_go, bin} <- actions,
          do:
            for(
              t <- Decode.go(bin).targets,
              do: {t.unit_id, Enum.map(t.effects, & &1.spell4_effect_id)}
            )

    inspect(%{
      gos: gos,
      others: for(a <- actions, is_tuple(a), do: elem(a, 0)) |> Enum.frequencies()
    })
  end

  test "a unit inside two of a ground cast's circles at the point is hit exactly once" do
    caster = player(0x2000_0001, 1, @pos)
    target = creature(0x4000_0021, at(15.0), @hostile, 22_373)

    # Tether Mine (38860: rows 1962, flag 2, and 1961, the reticle, both 5 m at the point) and Eldan EMP (31906:
    # 2766 and 2767, 4 m). Before the reticle row moved, only one of them held a unit at the point.
    for id <- [38_860, 31_906] do
      {:ok, spell} = Store.get(:spells, id)
      {_state, actions} = run(id, caster, [target], at(15.0))

      at_point =
        Enum.filter(Caster.telegraphs(spell, caster, at(15.0)), &(&1.position == at(15.0)))

      assert length(at_point) >= 2, "Spell4 #{id}: fewer than two circles at the point"

      assert length(go_entries(actions, target.guid)) == 1, "Spell4 #{id}: #{go_summary(actions)}"
    end
  end

  # {spell, what it is, metres from the point that are outside its circle}: 5 m circles, 10 m for the soldier's.
  @thrown [
    {35_169, "potion grenade", 8.0},
    {35_177, "Omni-Plasmic Grenade", 8.0},
    {35_181, "Noxious Charge", 8.0},
    {35_182, "Discombobulator Charge", 8.0},
    {60_793, "soldier's Frag Grenade", 12.0},
    {60_832, "soldier's Stun Grenade", 12.0}
  ]

  for {id, name, outside} <- @thrown do
    test "#{name} (#{id}) thrown 20 m away hits the foe at the point once, not one beside the thrower or past the circle" do
      # (a WorldZone: the soldier's grenades may not be thrown in zone 140, Prerequisite 29235)
      caster = player(0x2000_0001, 1, @pos, %{world_zone_id: 1})
      at_point = creature(0x4000_0021, at(20.0), @hostile, 22_373)
      beside = creature(0x4000_0022, at(2.0), @hostile, 22_374)
      past = creature(0x4000_0023, at(20.0 + unquote(outside)), @hostile, 22_375)
      units = [at_point, beside, past]

      {_state, actions} = run(unquote(id), caster, units, at(20.0))
      hits = for unit <- units, do: length(go_entries(actions, unit.guid))

      assert hits == [1, 0, 0],
             "at the point, beside the thrower, past the circle: #{inspect(hits)} #{go_summary(actions)}"

      # The effects land on that foe alone.
      assert hit(unquote(id), caster, units, at(20.0)) == [at_point.guid]
      # Thrown at empty ground, nothing is hit: the foe beside the thrower is not in the circle.
      assert hit(unquote(id), caster, [beside], at(20.0)) == []
    end
  end
end
