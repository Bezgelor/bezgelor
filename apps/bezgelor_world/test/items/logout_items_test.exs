defmodule BezgelorWorld.Items.LogoutItemsTest do
  @moduledoc """
  Items with Item2 flag 0x40 (`Item:IsDestroyOnLogout()` in the client) are gone at the next login (#4211).
  """
  use BezgelorDb.DataCase

  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.CharacterSelectHandler
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Items.LogoutItems
  alias BezgelorWorld.Zone.InstanceSupervisor

  # A small real world without creature spawns.
  @world 625

  # The Soldier's Frag Grenade and Stun Grenade, and a drink a vendor sells (flag 0x80 only)
  @frag_grenade 37_223
  @stun_grenade 37_257
  @drink 31_810

  setup do
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)
  end

  defp give(character_id, item_id, count) do
    {:ok, model} = Inventory.create(Inventory.load(character_id), item_id, count)
    {:ok, _packets} = Inventory.commit(model)
  end

  defp count(character_id, item_id),
    do: Inventory.item_count(Inventory.load(character_id), item_id)

  test "the client's flag names the items" do
    for id <- [@frag_grenade, @stun_grenade], do: assert(LogoutItems.destroyed?(id))
    refute LogoutItems.destroyed?(@drink)
    refute LogoutItems.destroyed?(0)
  end

  test "a login takes the Soldier's grenades and leaves the rest" do
    {account, character} = account_with_character(%{world_id: @world, world_zone_id: 0})
    give(character.id, @frag_grenade, 1)
    give(character.id, @stun_grenade, 1)
    give(character.id, @drink, 3)
    assert count(character.id, @frag_grenade) == 1

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    assert {:reply_multi_world_encrypted, [_ | _], _state} =
             CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    assert count(character.id, @frag_grenade) == 0
    assert count(character.id, @stun_grenade) == 0
    assert count(character.id, @drink) == 3
  end
end
