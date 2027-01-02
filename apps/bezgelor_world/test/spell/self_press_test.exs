defmodule BezgelorWorld.Spell.SelfPressTest do
  @moduledoc """
  The press of an ability whose target mechanic is "self" and whose rows go to the primary target alone names its
  caster, whatever unit is selected (`Caster.self_press?/1`, GitHub #2288): Field Probes and Nullifier lay their field
  ahead of the Medic. With a foe selected beyond their range, or no unit, their Proxy rows had no target and laid none.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Paths, Store}
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @field_probes 25_595
  @nullifier 47_675
  @nullifier_field 58_868

  @effect_summon_mount 0x24
  @effect_summon_vanity_pet 0x89

  # {name, the press, what the field puts on a foe, on an ally and the Medic}
  @presses [
    {"Field Probes T0", 41_398, 77_085, 77_068},
    {"Field Probes T4", 60_441, 77_089, 77_072},
    {"Field Probes T8", 60_453, 77_093, 77_076},
    {"Nullifier T0", 70_757, 77_099, nil},
    {"Nullifier T4", 70_761, nil, nil},
    {"Nullifier T8", 70_765, nil, nil}
  ]

  for {name, spell, on_foe, on_ally} <- @presses,
      selected <- [:foe_at_40_m, :no_unit, :dead_foe, :ally] do
    test "#{name} lays its field ahead of the Medic with #{selected} selected" do
      field_strikes(unquote(spell), unquote(on_foe), unquote(on_ally), unquote(selected))
    end
  end

  defp field_strikes(spell, on_foe, on_ally, selected) do
    {zone, world} = start_zone()
    id = 5_400_000 + System.unique_integer([:positive])

    medic =
      enter_player(zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)

    ally =
      enter_player(zone, id + 1,
        class: 4,
        level: 50,
        position: ahead(@pos, 0.0, 6.0),
        health: 1_000_000
      )

    [foe, far, dead] =
      for distance <- [8.0, 40.0, 10.0] do
        foe = spawn_creature(world, ahead(@pos, 0.0, distance), health: 50_000_000, level: 50)
        :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
        foe
      end

    {:ok, :killed, _} = Instance.damage_creature(zone, dead, medic, 900_000_000)
    for vital <- 0..20, do: Instance.change_vital(zone, medic, vital, 1000)

    target = %{foe_at_40_m: far, no_unit: 0, dead_foe: dead, ally: ally}[selected]
    cast(zone, medic, {:spell4, spell}, target)

    on_foe = on_foe || affliction(spell)

    eventually(
      fn -> on_foe in ids(Instance.get_creature(zone, foe)) end,
      3_000,
      "nothing on the foe 8 m ahead"
    )

    if on_ally do
      for {who, guid} <- [{"the Medic", medic}, {"the ally 6 m ahead", ally}] do
        eventually(fn -> on_ally in player_ids(zone, guid) end, 3_000, "no Beacon on #{who}")
      end
    else
      refute Enum.any?(player_ids(zone, ally), &nullifier_field?/1), "the field took the ally"
    end

    refute on_foe in ids(Instance.get_creature(zone, far)), "the field reached the foe at 40 m"
  end

  # What a rank of Nullifier's field casts at each tick.
  defp affliction(press) do
    [field] =
      for %{effectType: 26, targetFlags: 2, dataBits00: id} <- Store.get_spell4_effects(press),
          do: id

    [tick | _] =
      for %{effectType: 26, dataBits01: id} when id > 0 <- Store.get_spell4_effects(field), do: id

    tick
  end

  defp nullifier_field?(id) do
    {:ok, %{base_spell_id: field}} = Store.get(:spells, @nullifier_field)
    match?({:ok, %{base_spell_id: ^field}}, Store.get(:spells, id))
  end

  defp ids(creature), do: aura_ids(Map.get(creature, :auras))
  defp player_ids(zone, guid), do: aura_ids(Map.get(zone_state(zone).player_info[guid], :auras))
  defp aura_ids(auras), do: for({_, %{spell4_id: id}} <- auras || %{}, do: id)

  # Two boards and a toy have such rows too: what they summon is the presser's, not the selected unit's.
  @boards [44_974, 77_256]
  @kite 87_413

  test "a board and the toy kite are the presser's, whatever unit is selected" do
    for spell <- @boards ++ [@kite], selected <- [:foe_at_40_m, :no_unit, :ally] do
      {zone, world} = start_zone()
      id = 5_500_000 + System.unique_integer([:positive])
      presser = enter_player(zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)
      ally = enter_player(zone, id + 1, class: 4, level: 50, position: ahead(@pos, 0.0, 6.0))
      far = spawn_creature(world, ahead(@pos, 0.0, 40.0), health: 50_000_000, level: 50)

      cast(zone, presser, {:spell4, spell}, %{foe_at_40_m: far, no_unit: 0, ally: ally}[selected])

      eventually(
        fn -> summoned(zone, presser, spell) != nil end,
        5_000,
        "#{spell} summoned nothing for its presser with #{selected} selected"
      )

      assert summoned(zone, ally, spell) == nil
    end
  end

  defp summoned(zone, guid, spell) when spell in @boards,
    do: zone_state(zone).player_info[guid][:mount]

  defp summoned(zone, guid, @kite), do: zone_state(zone).player_info[guid][:vanity_pet]

  test "it changes the presses of Field Probes, Nullifier, two boards and a toy, and of no other ability" do
    spells = Store.list(:spells)
    by_base = Enum.group_by(spells, & &1.base_spell_id)
    base = fn id -> with({:ok, %{base_spell_id: base}} <- Store.get(:spells, id), do: base) end

    classes =
      for class <- Store.list(:classes),
          character = %{class: class.id, level: 50},
          b <-
            AbilityPackets.class_abilities(character, []) ++
              AbilityPackets.locked_abilities(character, []),
          do: b

    paths = for path <- 0..3, id <- Paths.ability_spells(path, 30), do: base.(id)

    mounts_and_pets =
      for %{id: id, base_spell_id: b} <- spells,
          Enum.any?(
            Store.get_spell4_effects(id),
            &(Map.get(&1, :effectType) in [@effect_summon_mount, @effect_summon_vanity_pet])
          ),
          do: b

    teleports =
      AbilityPackets.system_abilities() ++ AbilityPackets.transmat_abilities_for([70_864, 70_865])

    for {what, list} <- [
          classes: classes,
          paths: paths,
          mounts: mounts_and_pets,
          teleports: teleports
        ],
        do: assert(list != [], "no #{what}")

    # (every tier, and the spell the class mechanic casts instead: Spell Surge's)
    pressed =
      for b <- Enum.uniq(classes ++ paths ++ mounts_and_pets ++ teleports),
          spell <- Map.get(by_base, b, []),
          alternate =
            Map.get(Store.get_spell4_aura(spell.id), :spell4IdMechanicAlternateSpell) || 0,
          s <- [spell | Enum.filter(spells, &(alternate > 0 and &1.id == alternate))],
          uniq: true,
          do: s

    touched = for spell <- pressed, Caster.self_press?(spell), do: spell

    assert touched |> Enum.map(& &1.id) |> Enum.sort() ==
             Enum.sort(
               ranks(by_base, @field_probes) ++ ranks(by_base, @nullifier) ++ @boards ++ [@kite]
             )

    assert length(touched) == 9 + 9 + 3
  end

  defp ranks(by_base, base), do: Enum.map(by_base[base], & &1.id)

  test "a quest's ability and an item go to the unit they name" do
    {:ok, spell4} = Store.get(:spells, 41_398)
    assert Caster.self_press?(spell4)
    unit = %{type: :player, guid: 1}
    request = %{spell4_id: 41_398, target_id: 7}

    assert Caster.with_self_target(request, spell4, unit).target_id == 1

    for used <- [
          %{objective_ability: true},
          %{item_use: %{}},
          %{activate_unit: 7},
          %{user_initiated: false}
        ],
        do: assert(Caster.with_self_target(Map.merge(request, used), spell4, unit).target_id == 7)
  end

  # "SWAT: Lightning Strike" (1723) and "SWAT: Field Zapper 2000" (1188).
  @self_tools [39_140, 51_752]

  test "two of the Soldiers' tools are used on the Soldier, the others on the unit they are aimed at" do
    tools = for spell <- Store.list(:spells), Paths.swat_tool_spell?(spell.id), do: spell
    assert length(tools) > 40
    assert Enum.sort(for(tool <- tools, Caster.self_tool?(tool), do: tool.id)) == @self_tools

    for %{id: id} = tool <- tools, target <- [0, 7] do
      request = %{spell4_id: id, target_id: target, objective_ability: true}
      expected = if id in @self_tools, do: 1, else: target

      assert Caster.with_self_target(request, tool, %{type: :player, guid: 1}).target_id ==
               expected,
             "#{id} at #{target}"
    end
  end
end
