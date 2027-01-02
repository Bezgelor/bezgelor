defmodule BezgelorWorld.Spell.ClassAbilityRequirementsTest do
  @moduledoc """
  What the client's tables ask of a class ability before it is cast: the conditions on the caster (a stance's
  aura, combat, a resource) and on the target, and its cost. Asked of every ability of the six classes on all
  its tiers, so a condition nobody has written a rule for shows here and not in the game (GitHub #3177).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellCastResult
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Prerequisite, Vital}

  # Warrior, Engineer, Esper, Medic, Stalker, Spellslinger.
  @classes [1, 2, 3, 4, 5, 7]
  @focus 15
  @overdrive_spells 19_750

  @warden 33_392
  @warden_tiers [@warden | Enum.to_list(55_797..55_804)]
  @warden_creature 28_559
  @restraint 32_815
  @target 0x4000_0001
  @prereq_target_cast 0x119

  # `{class, spell4_id}` of every tier of every ability a class learns.
  defp abilities do
    for class <- @classes,
        level <- Store.get_class_spell_levels(class),
        {:ok, spell} <- [Store.get(:spells, level.spell4Id)],
        id <- tiers(spell),
        uniq: true,
        do: {class, id}
  end

  defp tiers(%{id: id, base_spell_id: base}) do
    case Store.get_ability_tiers(base) do
      {:ok, tiers} -> for [_tier, spell4_id | _] <- tiers, do: spell4_id
      :error -> [id]
    end
  end

  test "the server has a rule for every condition on the caster and on the target" do
    abilities = abilities()
    # The list itself is there: six classes with some thirty abilities of nine tiers each.
    assert length(abilities) > 1_000

    missing =
      for {_class, id} <- abilities,
          key <- [:prerequisiteIdCasterCast, :prerequisiteIdTargetCast],
          prerequisite = Map.get(Store.get_spell4_casting(id), key) || 0,
          prerequisite > 0,
          not Prerequisite.handled?(prerequisite),
          do: {id, key, prerequisite}

    # 36455 is Spatial Shift's; its rule is a change of its own (GitHub #1650).
    assert Enum.reject(missing, &match?({_, _, 36_455}, &1)) == []
  end

  test "each ability's cost is asked in full, of a resource its class has" do
    costs =
      for {class, id} <- abilities(), costs = Vital.costs(id), costs != [], do: {class, id, costs}

    # The Esper and the Medic pay with Focus.
    for class <- [3, 4],
        do:
          assert(
            Enum.any?(costs, fn {c, _, list} ->
              c == class and Enum.any?(list, &(&1.vital == @focus))
            end)
          )

    for {class, id, list} <- costs, %{vital: vital, amount: amount} <- list, amount > 0 do
      assert {:ok, held} = Vital.canonical(vital, class), "#{id}: vital #{vital}"

      others =
        for c <- list,
            {:ok, v} <- [Vital.canonical(c.vital, class)],
            into: %{},
            do: {v, c.amount * 1.0}

      unit = %{class: class, vitals: others}

      assert Vital.check_costs(unit, list) == :ok, "#{id}"
      short = put_in(unit.vitals[held], amount - 0.5)
      assert Vital.check_costs(short, list) == {:error, vital}, "#{id}"
    end
  end

  test "the Warrior's five Overdrive abilities ask for Overdrive" do
    asking =
      for {class, id} <- abilities(),
          Map.get(Store.get_spell4_casting(id), :prerequisiteIdCasterCast) == @overdrive_spells,
          do: class

    assert Enum.uniq(asking) == [1]
    refute Prerequisite.met?(@overdrive_spells, %{auras: []})
    assert Prerequisite.met?(@overdrive_spells, %{auras: [42_908]})
  end

  test "an ability aimed at its caster asks the target's condition of the caster, on every tier" do
    # Target type 2, whatever unit is selected: a Warden for Warden's own condition, and a foe with the aura
    # that Restraint's condition excludes.
    for id <- @warden_tiers do
      assert %{prerequisiteIdTargetCast: 13_215} = Store.get_spell4_casting(id)
      refute refused?(id, %{creature_id: @warden_creature}), "#{id}"
    end

    refute refused?(@restraint, %{creature_id: 1_000, auras: [@restraint]})
  end

  # Is an Esper's cast of `spell4_id` with a creature selected refused for its target condition?
  defp refused?(spell4_id, selected) do
    esper = %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      faction: 167,
      level: 50,
      class: 3,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(3, 50),
      alive?: true,
      vitals: %{@focus => 1_000.0, 6 => 5.0},
      auras: []
    }

    target = %{
      guid: @target,
      type: :creature,
      entity_type: 0,
      position: {0.0, 0.0, -10.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 50,
      health: 5_000,
      max_health: 5_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{}
    }

    target = Map.merge(target, selected)
    request = %{spell4_id: spell4_id, client_cast_id: 1, target_id: @target}
    world = %{unit: fn guid -> if guid == @target, do: target end}
    {_caster, actions} = Caster.cast(Caster.new(), request, esper, 0, world)

    {:ok, writer} =
      ServerSpellCastResult.write(
        %ServerSpellCastResult{
          client_spell_cast_unique_id: 1,
          spell4_id: spell4_id,
          cast_result: @prereq_target_cast
        },
        PacketWriter.new()
      )

    {:to_caster, :server_spell_cast_result, PacketWriter.to_binary(writer)} in actions
  end
end
