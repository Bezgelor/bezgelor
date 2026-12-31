defmodule BezgelorWorld.Scripts.MessageInABottleTest do
  @moduledoc """
  The three bottles of Algoroc (GitHub #4382, #4108, #4104, #3990) could be collected and gave nothing. Each holds one of the
  client's three "Cryptic Message" items (`BezgelorWorld.Scripts.MessageInABottle`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorData.{Names, Store}
  alias BezgelorProtocol.Packets.World.ServerGenericError
  alias BezgelorWorld.{Inventory, Vendor}
  alias BezgelorWorld.Scripts.MessageInABottle

  @algoroc 51
  @vendor 51_882

  test "each bottle stands in Algoroc once, and the three messages are three texts" do
    texts =
      for {bottle, item} <- MessageInABottle.messages() do
        assert [%{position: [_, _, _]}] = Store.get_spawns_for_creature(bottle)
        assert {:ok, %{name_text_id: name, tooltip_text_id: text}} = Store.get(:items, item)
        assert Names.text(name) == "Cryptic Message"
        Names.text(text)
      end

    assert length(Enum.uniq(texts)) == 3
  end

  # Prerequisite 6535 and 6536: the item (type 14) beside the quest that is gone.
  test "two of the bottles name their message themselves" do
    for {bottle, item} <- [{19_556, 12_767}, {19_834, 12_814}] do
      assert {:ok, %{prerequisiteIdAnimState: id}} = Store.get_creature_full(bottle)
      assert {:ok, %{prerequisiteTypeId0: 14, value0: ^item}} = BezgelorData.get_prerequisite(id)
      assert MessageInABottle.messages()[bottle] == item
    end
  end

  test "no vendor buys a message" do
    refused = ServerGenericError.vendor_i_wont_buy_that()

    for item <- Map.values(MessageInABottle.messages()) do
      {:ok, _} = Vendor.open(@vendor, 1)
      {:ok, model} = Inventory.create(Inventory.new(1, []), item, 1)
      [%{location: location, index: index}] = Inventory.items(model)

      assert {:error, %ServerGenericError{error: ^refused}} =
               Vendor.sell(model, %{location: location, bag_index: index}, 1)
    end
  end

  describe "a bottle" do
    @describetag :database

    setup do
      :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
      Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
      :ok
    end

    for {bottle, item} <- [{19_245, 12_653}, {19_556, 12_767}, {19_834, 12_814}] do
      test "#{bottle} gives message #{item} once" do
        {_account, character} = account_with_character(%{world_id: @algoroc})
        [%{position: [x, y, z]}] = Store.get_spawns_for_creature(unquote(bottle))

        zone =
          start_zone(
            world_id: @algoroc,
            instance_id: 877_000 + System.unique_integer([:positive]),
            load_timeout: 60_000,
            scripts: [{:creature, Map.keys(MessageInABottle.messages()), MessageInABottle, nil}]
          )

        player =
          enter(zone, connection(),
            id: character.id,
            position: {x + 1.0, y, z},
            character: [name: character.name]
          )

        [unit] = creatures_of(zone, unquote(bottle), {x, y, z}, 3.0)
        held = fn -> Inventory.item_count(Inventory.load(character.id), unquote(item)) end
        assert held.() == 0

        Instance.activate_unit(zone, player, unit.entity.guid)
        assert eventually(fn -> held.() == 1 end, 10_000), "the bottle is empty"
        assert script_errors(zone) == []

        # (whatever becomes of the bottle after a use: the script alone, asked again)
        ctx = %BezgelorWorld.Script.Context{z: :sys.get_state(zone_pid(zone), 30_000)}

        assert MessageInABottle.on_activate(
                 %{guid: player},
                 %{creature_id: unquote(bottle)},
                 :activate,
                 ctx
               ) == :ok
      end
    end
  end

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
end
