defmodule BezgelorWorld.Scripts.MessageInABottleTest do
  @moduledoc """
  The three bottles of Algoroc (GitHub #4382, #4108, #4104, #3990) could be collected and gave nothing. Each holds one of the
  client's three "Cryptic Message" items (`BezgelorWorld.Scripts.MessageInABottle`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorData.{Names, Store}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerGenericError
  alias BezgelorWorld.{Inventory, Vendor}
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.MessageInABottle

  @algoroc 51
  @vendor 51_882

  test "each bottle stands in Algoroc once, and the three messages are three texts" do
    texts =
      for {bottle, item} <- MessageInABottle.messages() do
        assert [%{position: [_, _, _]}] = placed(bottle)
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

  # Prerequisite 5963 asks for the third message in the same words, and no creature names it any more.
  test "the message left for the bottle near Demonclaw Pass had a prerequisite of its own, too" do
    assert {:ok, %{prerequisiteTypeId0: 14, value0: 12_653, objectId1: 5047}} =
             BezgelorData.get_prerequisite(5963)

    assert MessageInABottle.messages()[19_245] == 12_653
  end

  # The client stops offering a bottle once its prerequisite fails. The one near Demonclaw Pass has the prerequisite of the
  # one in Halsen's Claim, so the message from there may not come first.
  test "the two bottles of prerequisite 6536 ask for the same message" do
    for bottle <- [19_245, 19_834],
        do: assert({:ok, %{prerequisiteIdAnimState: 6536}} = Store.get_creature_full(bottle))
  end

  test "a zone runs the script for each bottle" do
    for bottle <- Map.keys(MessageInABottle.messages()),
        do:
          assert(
            MessageInABottle in for(
              {module, _args} <- Registry.lookup(:creature, bottle),
              do: module
            )
          )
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
    # Algoroc is a large zone: loading it may take the minute ExUnit gives a whole test.
    @describetag timeout: 180_000

    setup do
      :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
      Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
      :ok
    end

    for {bottle, item, before} <- [
          {19_245, 12_653, []},
          {19_556, 12_767, []},
          {19_834, 12_814, [12_653]}
        ] do
      test "#{bottle} gives message #{item} once" do
        c = at_bottle(unquote(bottle))
        for id <- unquote(before), do: give(c.character, id)
        assert held(c, unquote(item)) == 0

        Instance.activate_unit(c.zone, c.player, c.unit.entity.guid)
        assert eventually(fn -> held(c, unquote(item)) == 1 end, 10_000), "the bottle is empty"
        assert script_errors(c.zone) == []

        # (whatever becomes of the bottle after a use: the script alone, asked again)
        assert [{:packet, _, %ServerChat{text: "You already have the message from this bottle."}}] =
                 asked(c, unquote(bottle))
      end
    end

    test "the one in Halsen's Claim gives nothing before the one near Demonclaw Pass, and says where to go" do
      c = at_bottle(19_834)
      player = c.player
      Instance.activate_unit(c.zone, player, c.unit.entity.guid)

      assert_action(
        c.zone,
        {:packet, ^player,
         %ServerChat{text: "Collect the Message in a Bottle near Demonclaw Pass" <> _}},
        10_000
      )

      assert held(c, 12_814) == 0

      # The other bottle is still to be had, and after it this one is.
      assert [{:give_item, ^player, 12_653, 1}] = asked(c, 19_245)
      give(c.character, 12_653)
      assert [{:give_item, ^player, 12_814, 1}] = asked(c, 19_834)
    end
  end

  # Where the captured world has it: among the objects, as what is picked up is.
  defp placed(bottle),
    do: for(s <- Store.get_object_spawns(@algoroc), s.creature_id == bottle, do: s)

  defp at_bottle(bottle) do
    {_account, character} = account_with_character(%{world_id: @algoroc})
    [%{position: [x, y, z]}] = placed(bottle)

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

    [unit] = creatures_of(zone, bottle, {x, y, z}, 3.0)
    %{zone: zone, player: player, unit: unit, character: character}
  end

  defp held(c, item), do: Inventory.item_count(Inventory.load(c.character.id), item)

  defp give(character, item) do
    {:ok, model} = character.id |> Inventory.load() |> Inventory.create(item, 1)
    {:ok, _} = Inventory.commit(model)
  end

  # What the script answers when the player uses `bottle` now.
  defp asked(c, bottle) do
    ctx = %Context{z: :sys.get_state(zone_pid(c.zone), 30_000)}
    MessageInABottle.on_activate(%{guid: c.player}, %{creature_id: bottle}, :activate, ctx)
  end

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
end
