defmodule BezgelorWorld.Spell.EngineerExosuitLookTest do
  @moduledoc """
  The Engineer wears the ExoSuit while Mode: Eradicate (Spell4 47866, its aura 47860) or Mode: Provoke (47881, its aura
  51513) lasts. Each aura has two DisguiseOutfit rows (effect 112) that name an ItemDisplay in dataBits02: 4807 for an
  Exile (prerequisite 30100, faction 167) and 7221 for a Dominion character (30101, faction 166). Both displays go in
  ItemSlot EngineerMechSuit (64). The client draws them from ServerEntityVisualUpdate.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import BezgelorWorld.DefensiveEffectsCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.Ability.Persistence

  @player_id 47_412
  @suit_slot 64

  setup do
    Persistence.reset(@player_id)
    on_exit(fn -> Persistence.reset(@player_id) end)
    :ok
  end

  for {mode, spell4_id, aura_id} <- [{"Eradicate", 47_866, 47_860}, {"Provoke", 47_881, 51_513}],
      {side, faction, display} <- [{"an Exile", 167, 4807}, {"a Dominion", 166, 7221}] do
    test "Mode: #{mode} puts #{side} Engineer in the suit until it ends" do
      {zone, _} = start_zone()
      engineer = enter_player(zone, @player_id, class: 2, level: 15, faction: unquote(faction))

      cast(zone, engineer, {:spell4, unquote(spell4_id)})
      assert await_suit(engineer, &(&1 != [])) == [unquote(display)]

      expire_spell_auras(zone, engineer, unquote(aura_id))
      assert await_suit(engineer, &(&1 == [])) == []
    end
  end

  # The displays in the suit's slot of the first visual update of the player that `wanted?` holds for.
  defp await_suit(guid, wanted?) do
    receive do
      {:sent, @player_id, :server_entity_visual_update, data} ->
        {:ok, update, _} = ServerEntityVisualUpdate.read(PacketReader.new(data))
        suit = for {@suit_slot, display, _, _} <- update.item_visuals, do: display
        if update.unit_id == guid and wanted?.(suit), do: suit, else: await_suit(guid, wanted?)
    after
      2_000 -> flunk("no visual update of the player showed the suit's slot as expected")
    end
  end
end
