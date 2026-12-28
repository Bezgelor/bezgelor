defmodule BezgelorProtocol.ClientOracle.UnitNamePacketsTest do
  @moduledoc """
  The entity-create packet of Frazzle 30923 ("A Fiery Escape"), whom a TargetGroup of type 9 lists,
  has its third unknown structure as type 1 with the creature id in the 18-bit value, which
  the client's parser stores at struct +0x110 (and the unit at +0x140, where the group is matched).
  A creature without a unit name id has type 0. Checked against the client's own parser.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorCore.Entity
  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerEntityCreate

  @frazzle 30_923

  defp state(creature_id) do
    %{
      entity: %Entity{
        guid: 0x4000_0001,
        type: :creature,
        level: 7,
        position: {1177.8, -933.2, -3078.6},
        rotation: {0.0, 0.0, 0.0},
        health: 100,
        max_health: 100,
        creature_id: creature_id,
        faction: 363
      },
      template: %{id: creature_id, display_info: 28_125, max_health: 100, level: 7},
      spawn_def: %{entity_type: 0, faction1: 363, faction2: 363}
    }
  end

  # The client's unpacked struct: the structure's type at +0x108 and its values at +0x10c, +0x110.
  defp c8(creature_id) do
    payload = ClientOracle.encode(ServerEntityCreate, ServerEntityCreate.from_creature(state(creature_id)))
    assert :ok = ClientOracle.accepts?(:server_entity_create, payload)
    assert {:ok, %{consumed_bits: consumed, struct: hex}} = ClientOracle.unpack(:server_entity_create, payload)
    assert consumed > byte_size(payload) * 8 - 8

    struct = Base.decode16!(hex, case: :mixed)
    <<_::binary-size(0x108), type::little-32, one::little-32, two::little-32, _::binary>> = struct
    {type, one, two}
  end

  test "Frazzle carries his id as the structure's 18-bit value" do
    assert {1, 0, @frazzle} = c8(@frazzle)
  end

  test "a creature no type 9 group lists keeps the structure at type 0" do
    assert {0, _, _} = c8(1)
  end
end
