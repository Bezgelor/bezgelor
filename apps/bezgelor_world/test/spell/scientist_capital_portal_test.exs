defmodule BezgelorWorld.Spell.ScientistCapitalPortalTest do
  @moduledoc """
  The Scientist path ability "Create Portal - Capital City" (Spell4Base 38229; tiers 58860, 60703,
  60704). Each tier has two SummonCreature rows, one per side: "Scientist - Invis Unit - Portal to
  Illium" (68264) for the Dominion and "Scientist -Invis unit - Portal to Thayd" (68259) for the
  Exiles. Neither unit has an activate spell, so the portal could not be used (GitHub #2589, #2574:
  the ability went on cooldown and nothing came of it). The zones' own portal abilities put the
  usable portals, "Scientist - Portal to Illium" (53899, activate "Portal CSI Teleport - Illium"
  58846) and "Scientist - Portal to Thayd" (53902, activate 58851): the capital ability puts those.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @dominion 166
  @exile 167

  defp player(faction) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.25, 0.0, 0.0},
      hit_radius: 1.0,
      faction: faction,
      level: 30,
      health: 3000,
      max_health: 3000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(4, 30),
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end
    }
  end

  defp summoned(spell4_id, faction) do
    p = player(faction)
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id, client_cast_id: 7}, p, 1_000)

    for {:schedule, _, id} <- actions,
        {:summon_creature, _, summon} <- elem(Caster.execute(caster, id, p, 4_000, world([p])), 1),
        do: summon.creature_id
  end

  test "each tier puts the usable portal to the caster's own capital" do
    for spell4_id <- [58_860, 60_703, 60_704] do
      assert summoned(spell4_id, @dominion) == [53_899]
      assert summoned(spell4_id, @exile) == [53_902]
    end
  end

  test "the portals it puts are the ones a player can use: their activate spell takes them to the capital" do
    for {portal, teleport} <- [{53_899, 58_846}, {53_902, 58_851}] do
      {:ok, creature} = BezgelorData.get_creature(portal)
      assert hd(creature.spells) == teleport
    end
  end
end
