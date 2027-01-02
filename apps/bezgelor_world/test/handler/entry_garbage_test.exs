defmodule BezgelorWorld.Handler.EntryGarbageTest do
  @moduledoc "A player's world entry asks its connection to collect the garbage of the login."
  use BezgelorDb.DataCase

  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.Zone.InstanceSupervisor

  # A small real world (a World table entry without creature spawns).
  @world 625

  test "a world entry is followed by one collection" do
    {account, character} =
      account_with_character(%{
        race: 1,
        class: 1,
        faction_id: 166,
        world_id: @world,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, _packets, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    refute_received :collect_garbage
    {:reply_multi_world_encrypted, entry, _state} = WorldEntryHandler.handle(<<>>, state)
    assert List.keymember?(entry, :server_player_entered_world, 0)

    assert_receive :collect_garbage, 5_000
    refute_receive :collect_garbage, 200
  end
end
