defmodule BezgelorWorld.Zone.DisguiseAurasTest do
  @moduledoc """
  A Disguise aura (Spell4 effect 31) carries the Creature2 of its row's dataBits02, and a disguised player's visual
  update carries that creature and its display (`BezgelorWorld.Zone.DisguiseAuras`). The two Veggie disguises:
  "Q6665 - Veggie Disguise" (Spell4 34861, row 69417, until removed) is the Veggie Carrot Sprout 30453 (display
  group 25188, Creature2DisplayInfo 22601); "Veggie Disguise - Scientist Scan Galeras" (Spell4 39827, row 87652,
  60 s) is the Galeras Sprout 48451 (group 25187, display 22600).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Zone.DisguiseAuras

  defp aura(creature, applied_at, unique_id),
    do: %{spell4_id: 1, effect_unique_id: unique_id, applied_at: applied_at, disguise: creature}

  describe "without client data" do
    @describetag :no_client_data

    test "the newest disguise is the player's creature" do
      info = %{
        auras: %{
          1 => [aura(30_453, 100, 1)],
          2 => [aura(48_451, 200, 2)],
          3 => [%{spell4_id: 3, applied_at: 300}]
        }
      }

      assert DisguiseAuras.creature(info) == 48_451
    end

    test "no disguise aura, no creature" do
      assert DisguiseAuras.creature(%{auras: %{1 => [%{spell4_id: 1, applied_at: 1}]}}) == nil
      assert DisguiseAuras.creature(%{auras: %{}}) == nil
      assert DisguiseAuras.creature(nil) == nil
    end

    test "a look puts the creature and display on the update and takes the item visuals off" do
      update = %ServerEntityVisualUpdate{
        unit_id: 7,
        race: 1,
        sex: 0,
        item_visuals: [{2, 100, 0, 0}]
      }

      assert %ServerEntityVisualUpdate{
               creature_id: 30_453,
               display_info: 22_601,
               item_visuals: [],
               race: 1
             } =
               DisguiseAuras.dress_with(update, {30_453, 22_601})

      assert DisguiseAuras.dress_with(update, nil) == update
    end

    test "only a Disguise aura's coming or going is an event" do
      assert DisguiseAuras.disguise_event?({:added, aura(30_453, 1, 1)})
      assert DisguiseAuras.disguise_event?({:removed, aura(30_453, 1, 1), :expired})
      refute DisguiseAuras.disguise_event?({:added, %{spell4_id: 1}})
      refute DisguiseAuras.disguise_event?({:removed, %{outfit_info: 9286}, :expired})
    end
  end

  describe "with client data" do
    defp disguise_aura(spell4_id) do
      player = %{
        guid: 0x2000_0001,
        type: :player,
        unit_type: :player,
        properties: %{},
        auras: [],
        aura_casters: []
      }

      t = %{flags: 1, unit: player, effects: []}

      [row] =
        for %{effectType: 31} = row <- BezgelorData.Store.get_spell4_effects(spell4_id), do: row

      {_targets, actions, _} =
        AuraEffects.apply(row, row.id, t, 0, %{id: spell4_id}, player, {[t], [], []})

      [aura] = for {:apply_aura, _guid, aura} <- actions, do: aura
      aura
    end

    test "Q6665's Veggie Disguise aura is the Veggie Carrot Sprout, display 22601" do
      aura = disguise_aura(34_861)
      assert aura.disguise == 30_453

      assert DisguiseAuras.look(%{auras: %{1 => [Map.put(aura, :applied_at, 1)]}}) ==
               {30_453, 22_601}
    end

    test "the Galeras Scientist Scan's Veggie Disguise aura is the Galeras Sprout, display 22600" do
      aura = disguise_aura(39_827)
      assert aura.disguise == 48_451

      assert DisguiseAuras.look(%{auras: %{1 => [Map.put(aura, :applied_at, 1)]}}) ==
               {48_451, 22_600}
    end
  end
end
