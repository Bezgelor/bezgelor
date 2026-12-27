defmodule BezgelorWorld.Appearance.ItemColoursTest do
  @moduledoc """
  An item with default colours of its own (Item2 `itemColorSetId`) is sent with them, in the world and
  in the character list: the client takes the colour set from the message, which names no item, and
  the item's ItemDisplay row has none.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.{Costumes, Inventory}
  alias BezgelorProtocol.{Appearance, PacketReader}
  alias BezgelorProtocol.Handler.CharacterListHandler
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityVisualUpdate}
  alias BezgelorWorld.EquipmentRefresh

  # A chest and legs of colour set 319 (client table Item2), and feet without a set. The chest 13398
  # has none of its own, its display (1336) has 261.
  @chest 447
  @legs 545
  @feet 1129
  @display_chest 13_398
  @display_colours 261
  @colours 319
  # ItemColorSet 319: the DyeColorRamp ids stand for these ramp indexes.
  @ramps [155, 105, 115]

  setup do
    for item_id <- [@chest, @legs],
        do: put_row(:items, item_id, &Map.put(&1, :color_set_id, @colours))

    realm = ensure_realm()
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)
    account = create_account("colours")
    character = create_character!(account.id, realm_id: realm.id)

    for {item_id, index} <- [{@chest, 0}, {@legs, 1}, {@feet, 4}] do
      {:ok, [item]} = Inventory.add_item(character.id, item_id, 1)
      {:ok, _} = Inventory.move_item(item, :equipped, 0, index)
    end

    {:ok, account: account, character: character}
  end

  test "the store names an item's colour set and its ramps" do
    put_ramps()
    assert Store.get_item_color_set_id(@chest) == @colours
    assert Store.get_item_color_set_id(@feet) == 0
    assert Store.get_item_color_set_id(999_999_999) == 0
    assert Store.get_color_set_ramps(@colours) == @ramps
    assert Store.get_color_set_ramps(0) == [0, 0, 0]
  end

  test "worn items go out with their own colour set, on entry and on a visual update", ctx do
    shown = [
      {1, display(@chest), @colours, 0},
      {2, display(@legs), @colours, 0},
      {5, display(@feet), 0, 0}
    ]

    for default_gear <- [true, false] do
      assert gear(ServerEntityCreate.player_visuals(ctx.character, default_gear: default_gear)) ==
               shown
    end

    assert %ServerEntityVisualUpdate{item_visuals: visuals} =
             EquipmentRefresh.visual_update(1, ctx.character)

    assert gear(visuals) == shown
  end

  test "a costume piece brings its own colour set, a dyed one too", ctx do
    dye = Appearance.pack_dye_data([0, 7, 0])
    # the legs in the leg slot; the chest's slot is empty and dyes the worn chest
    pieces = %{0 => %{item2_id: 0, dye_data: dye}, 1 => %{item2_id: @legs, dye_data: 0}}
    {:ok, _} = Costumes.save(ctx.character.id, 0, 0xFFFFFFFF, pieces)
    Costumes.set_active(ctx.character.id, 0)

    assert gear(ServerEntityCreate.player_visuals(ctx.character)) == [
             {1, display(@chest), @colours, dye},
             {2, display(@legs), @colours, 0},
             {5, display(@feet), 0, 0}
           ]
  end

  test "the character list sends the set, and fills the undyed channels of a dyed piece", ctx do
    assert listed(ctx) == [
             {1, display(@chest), @colours, 0},
             {2, display(@legs), @colours, 0},
             {5, display(@feet), 0, 0}
           ]

    put_ramps()
    dye = Appearance.pack_dye_data([0, 7, 0])
    pieces = for slot <- [0, 4], into: %{}, do: {slot, %{item2_id: 0, dye_data: dye}}
    {:ok, _} = Costumes.save(ctx.character.id, 0, 0xFFFFFFFF, pieces)
    Costumes.set_active(ctx.character.id, 0)

    [first, _second, third] = @ramps

    assert listed(ctx) == [
             {1, display(@chest), @colours, Appearance.pack_dye_data([first, 7, third])},
             {2, display(@legs), @colours, 0},
             # without a set nothing is filled in
             {5, display(@feet), 0, dye}
           ]
  end

  test "the player's own dyes win over a worn item's colours, in the world and in the list", ctx do
    put_ramps()
    dye = Appearance.pack_dye_data([7, 8, 9])
    {:ok, _} = Costumes.save(ctx.character.id, 0, 0xFFFFFFFF, %{0 => %{item2_id: 0, dye_data: dye}})
    Costumes.set_active(ctx.character.id, 0)

    dyed = {1, display(@chest), @colours, dye}
    assert dyed in ServerEntityCreate.player_visuals(ctx.character)
    assert dyed in listed(ctx)
  end

  test "the player's own dyes win over a costume piece's colours, in the world and in the list", ctx do
    put_ramps()
    dye = Appearance.pack_dye_data([7, 8, 9])
    # the legs as a costume piece over the same slot's worn legs
    {:ok, _} = Costumes.save(ctx.character.id, 0, 0xFFFFFFFF, %{1 => %{item2_id: @legs, dye_data: dye}})
    Costumes.set_active(ctx.character.id, 0)

    dyed = {2, display(@legs), @colours, dye}
    assert dyed in ServerEntityCreate.player_visuals(ctx.character)
    assert dyed in listed(ctx)
  end

  test "The Defile's chest and sword have one model and one set of colours in the world and in the list, " <>
         "worn and as costume pieces",
       ctx do
    # Protector of The Defile (own display 4516) and Battleblade of The Defile (3036); their source's rows
    # are 4541 and 3492
    put_row(:items, 47_875, &Map.put(&1, :color_set_id, @colours))
    look = [{1, 4516, @colours, 0}, {20, 3036, 0, 0}]

    pieces = %{0 => %{item2_id: 47_875, dye_data: 0}, 6 => %{item2_id: 47_857, dye_data: 0}}
    {:ok, _} = Costumes.save(ctx.character.id, 0, 0xFFFFFFFF, pieces)
    Costumes.set_active(ctx.character.id, 0)
    assert look -- gear(ServerEntityCreate.player_visuals(ctx.character)) == []
    assert look -- listed(ctx) == []

    # The same two worn, by a character without a costume.
    worn = create_character!(ctx.account.id, realm_id: ctx.character.realm_id)

    for {item_id, index} <- [{47_875, 0}, {47_857, 16}] do
      {:ok, [item]} = Inventory.add_item(worn.id, item_id, 1)
      {:ok, _} = Inventory.move_item(item, :equipped, 0, index)
    end

    assert look -- gear(ServerEntityCreate.player_visuals(worn)) == []
  end

  test "an item without a set of its own has its display's, which fills in a partly dyed piece",
       ctx do
    put_display_colours()
    assert Store.get_item_color_set_id(@display_chest) == @display_colours

    dye = Appearance.pack_dye_data([0, 7, 0])
    pieces = %{0 => %{item2_id: @display_chest, dye_data: dye}}
    {:ok, _} = Costumes.save(ctx.character.id, 0, 0xFFFFFFFF, pieces)
    Costumes.set_active(ctx.character.id, 0)

    assert {1, display(@display_chest), @display_colours, dye} in ServerEntityCreate.player_visuals(
             ctx.character
           )
  end

  test "a value without the flag is no dye and stays as it is" do
    assert Appearance.fill_dye(0, @colours) == 0
    assert Appearance.fill_dye(5, @colours) == 5
  end

  defp display(item_id) do
    display = Store.get_item_display_id(item_id)
    assert display > 0
    display
  end

  # The gear among the visuals, by ItemSlot.
  defp gear(visuals),
    do: visuals |> Enum.filter(&(elem(&1, 0) in [1, 2, 3, 4, 5, 6, 20])) |> Enum.sort()

  # The gear of the one character of the list, read from its bytes.
  defp listed(ctx) do
    assert {:reply_multi_world_encrypted, packets, _state} =
             CharacterListHandler.handle(<<>>, %{session_data: %{account_id: ctx.account.id}})

    {:server_character_list, payload} = List.keyfind(packets, :server_character_list, 0)
    reader = PacketReader.new(payload)
    # server time, count, id, name, then sex, race, class, faction, level
    {_time, reader} = bits(reader, 64)
    {1, reader} = bits(reader, 32)
    {_id, reader} = bits(reader, 64)
    {:ok, _name, reader} = PacketReader.read_wide_string(reader)

    reader =
      Enum.reduce([2, 5, 5, 32, 32], reader, fn width, r -> r |> bits(width) |> elem(1) end)

    {_body, reader} = visuals(reader)
    {gear, _reader} = visuals(reader)
    Enum.sort(gear)
  end

  defp visuals(reader) do
    {count, reader} = bits(reader, 32)

    Enum.map_reduce(List.duplicate(:visual, count), reader, fn :visual, r ->
      {slot, r} = bits(r, 7)
      {display, r} = bits(r, 15)
      {colour_set, r} = bits(r, 14)
      {dye, r} = bits(r, 32)
      {{slot, display, colour_set, dye}, r}
    end)
  end

  defp bits(reader, count) do
    {:ok, value, reader} = PacketReader.read_bits(reader, count)
    {value, reader}
  end

  # Tables that were extracted before the server read them lack the items' `color_set_id` and
  # ItemColorSet: the rows of this test are put in and what was there comes back afterwards.
  defp put_display_colours do
    put_row(
      :item_display_dyes,
      display(@display_chest),
      &Map.put(&1, :itemColorSetId, @display_colours)
    )
  end

  defp put_ramps do
    [first, second, third] = for index <- @ramps, do: ramp_id(index)

    put_row(:item_color_sets, @colours, fn _row ->
      %{id: @colours, dyeColorRampId00: first, dyeColorRampId01: second, dyeColorRampId02: third}
    end)
  end

  defp ramp_id(index) do
    assert %{id: id} = Enum.find(Store.list(:dye_color_ramps), &(&1.rampIndex == index))
    id
  end

  defp put_row(table, id, change) do
    ets = :"bezgelor_data_#{table}"
    kept = :ets.lookup(ets, id)

    row =
      case kept do
        [{^id, row}] -> row
        [] -> %{}
      end

    on_exit(fn -> if kept == [], do: :ets.delete(ets, id), else: :ets.insert(ets, kept) end)
    :ets.insert(ets, {id, change.(row)})
  end
end
