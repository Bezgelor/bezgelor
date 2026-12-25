defmodule BezgelorWorld.Spell.MendingProbesFlashTest do
  @moduledoc """
  GitHub #2911 (S38): from its fourth tier Mending Probes says that landing Flash detonates the probes. Flash's
  row 180600 (targetFlags 5: the caster and the area's allies) casts "Mending Probes - Detonate Holder" (70756) at
  each unit with this Medic's probes, and one of 70756's five Proxy rows (180595 to 180599, aimed at its primary
  target) casts the detonation of the probes' rank, 60221 to 60225 (a heal and the removal of the probes, aimed at
  the primary target too). On the Medic the detonation went out with no target: it healed no one and left the
  probes on.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Vital}

  @flash 41_926
  @first_tier_probes 41_334
  # The probes (the heal over time) of the fifth to ninth Spell4 rank => their detonation.
  @detonations %{
    60_173 => 60_221,
    60_174 => 60_222,
    60_175 => 60_223,
    60_176 => 60_224,
    60_177 => 60_225
  }
  @fourth_tier_probes 60_173

  @medic 0x2000_0001
  @ally 0x2000_0002
  @other_medic 0x2000_0003
  @foe 0x1000_0001
  @pos {100.0, 0.0, 100.0}

  # A Medic at `position` who holds `probes`: `[{spell4_id, caster}]`.
  defp player(guid, position, probes) do
    vitals =
      for v <- [6, 15, 18], {:ok, c} <- [Vital.canonical(v, 4)], into: %{}, do: {c, 1_000.0}

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      health: 10_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(4, 50) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
      alive?: true,
      class: 4,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: Enum.map(probes, &elem(&1, 0)),
      aura_casters: probes
    }
  end

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2, distance)

  # Every action of Flash, pressed by the first of `units` with `target` named, and of the casts it proxies.
  defp flash([medic | _] = units, target \\ @medic) do
    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    request = %{spell4_id: @flash, client_cast_id: 7, target_id: target}
    {state, actions} = Caster.cast(Caster.new(), request, medic, 0)
    run(state, actions, medic, world, 0)
  end

  defp run(_state, [], _medic, _world, _now), do: []

  defp run(state, [{:schedule, ms, id} | rest], medic, world, now) do
    {state, more} = Caster.execute(state, id, medic, now + ms, world)
    run(state, more ++ rest, medic, world, now + ms)
  end

  defp run(state, [{:delayed_cast, ms, request} | rest], medic, world, now) do
    {state, more} = Caster.cast(state, request, medic, now + ms)
    run(state, more ++ rest, medic, world, now + ms)
  end

  defp run(state, [action | rest], medic, world, now),
    do: [action | run(state, rest, medic, world, now)]

  # The units a detonation healed, one entry per heal: `[{detonation, unit}]`.
  defp detonated(actions) do
    ids = Map.values(@detonations)

    Enum.sort(
      for {:dealt_heal, @medic, unit, %{spell4_id: id}} <- actions, id in ids, do: {id, unit}
    )
  end

  # The units whose probes a detonation took off: `[{probes, unit}]`.
  defp taken_off(actions),
    do:
      Enum.sort(
        for {:remove_auras, unit, {:spell4, id}, :removed, _} <- actions,
            is_map_key(@detonations, id),
            do: {id, unit}
      )

  defp flash_healed(actions),
    do: Enum.sort(for {:dealt_heal, @medic, unit, %{spell4_id: @flash}} <- actions, do: unit)

  for {probes, detonation} <- @detonations do
    test "a Medic alone: Flash detonates the Medic's own probes #{probes} once" do
      actions = flash([player(@medic, @pos, [{unquote(probes), @medic}])])

      assert detonated(actions) == [{unquote(detonation), @medic}]
      assert taken_off(actions) == [{unquote(probes), @medic}]
      assert flash_healed(actions) == [@medic]
    end
  end

  test "with an ally: the probes of both detonate, each once, whoever Flash names" do
    probes = [{@fourth_tier_probes, @medic}]
    units = [player(@medic, @pos, probes), player(@ally, ahead(5.0), probes)]

    for target <- [0, @medic, @ally] do
      actions = flash(units, target)

      assert {target, detonated(actions)} == {target, [{60_221, @medic}, {60_221, @ally}]}
      assert {target, taken_off(actions)} == {target, [{60_173, @medic}, {60_173, @ally}]}
    end
  end

  test "only the unit that holds probes is healed by a detonation" do
    probes = [{@fourth_tier_probes, @medic}]

    ally_only = flash([player(@medic, @pos, []), player(@ally, ahead(5.0), probes)])
    assert flash_healed(ally_only) == [@medic, @ally]
    assert detonated(ally_only) == [{60_221, @ally}]

    medic_only = flash([player(@medic, @pos, probes), player(@ally, ahead(5.0), [])])
    assert flash_healed(medic_only) == [@medic, @ally]
    assert detonated(medic_only) == [{60_221, @medic}]
  end

  test "probes below the fourth tier, and another Medic's probes, do not detonate" do
    for held <- [{@first_tier_probes, @medic}, {@fourth_tier_probes, @other_medic}] do
      actions = flash([player(@medic, @pos, [held])])

      assert flash_healed(actions) == [@medic]
      assert detonated(actions) == []
      assert taken_off(actions) == []
    end
  end

  test "a foe in Flash's area is neither healed nor detonated" do
    probes = [{@fourth_tier_probes, @medic}]
    foe = %{player(@foe, ahead(5.0), probes) | type: :creature, entity_type: 0, faction: 218}
    assert Faction.can_attack?(foe.faction, 167)

    actions = flash([player(@medic, @pos, probes), foe])
    assert flash_healed(actions) == [@medic]
    assert detonated(actions) == [{60_221, @medic}]
  end

  # The rows the rule names, so a change of the tables shows here.
  test "70756 casts each rank's detonation at its primary target" do
    rows =
      for row <- Store.get_spell4_effects(70_756), do: {row.id, row.targetFlags, row.dataBits00}

    assert Enum.sort(rows) ==
             [
               {180_595, 2, 60_221},
               {180_596, 2, 60_222},
               {180_597, 2, 60_223},
               {180_598, 2, 60_224},
               {180_599, 2, 60_225}
             ]
  end
end
