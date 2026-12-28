defmodule BezgelorWorld.ItemFillerTest do
  @moduledoc """
  `/c item fill [free]` and `/c item clear-filler`: the tester's way to
  full bags. The filler is Failed Craft (Item2 81889): it does not stack, binds to nothing, needs no
  level and starts no quest. `fill` leaves exactly `free` bag slots empty; `clear-filler` takes out
  that item and no other. Through the chat handler, as the typed command runs.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Inventory, as: Stored
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Handler.ClientChatHandler

  @filler 81_889
  # Some other item (a stacking one in the bags), which clear-filler must leave alone.
  @other 987

  setup do
    previous = Application.get_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      if previous == nil,
        do: Application.delete_env(:bezgelor_world, :gm_commands_for_all),
        else: Application.put_env(:bezgelor_world, :gm_commands_for_all, previous)
    end)

    {_account, character} = account_with_character()
    {:ok, character: character, state: %{session_data: %{character_id: character.id}}}
  end

  # The chat lines of a command's reply.
  defp lines({packets, _state}) do
    for {:server_chat, payload} <- packets do
      {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
      {:ok, _id, r} = PacketReader.read_bits(r, 64)
      {:ok, _flags, r} = PacketReader.read_bits(r, 3)
      {:ok, _realm, r} = PacketReader.read_bits(r, 14)
      {:ok, _from, r} = PacketReader.read_bits(r, 64)
      {:ok, _name, r} = PacketReader.read_wide_string(r)
      {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
      {:ok, _presence, r} = PacketReader.read_bits(r, 3)
      {:ok, text, _r} = PacketReader.read_wide_string(r)
      text
    end
  end

  defp run(state, line), do: line |> ClientChatHandler.command(state) |> lines()

  defp bag(character), do: Stored.get_items(character.id, :bag)
  defp free(character), do: Stored.capacity(character.id, :bag) - length(bag(character))
  defp count(character, id), do: Enum.count(bag(character), &(&1.item_id == id))

  test "the filler is what the commands say it is" do
    {:ok, item} = BezgelorData.Store.get(:items, @filler)
    assert BezgelorData.get_text(item.name_text_id) == {:ok, "Failed Craft"}
    assert item.max_stack_count == 1
    assert item.required_level == 0
    assert item.class_required == 0 and item.race_required == 0 and item.faction_required == 0
    assert item.bind_flags == 0 and item.flags == 0 and item.quality_id == 1
    refute BezgelorWorld.Inventory.item_info(@filler).stackable?
    refute BezgelorWorld.Inventory.item_info(@filler).bag?
    assert BezgelorData.Store.item_quest_activation_required(@filler) in [nil, 0]
  end

  test "fill puts the filler in every free bag slot, and once more says there is nothing to fill",
       %{character: c, state: s} do
    assert free(c) == 16

    assert ["Filled 16 bag slots with Failed Craft (item 81889). Free bag slots: 0." <> _] =
             run(s, "item fill")

    assert free(c) == 0
    assert count(c, @filler) == 16
    # one item per slot: it does not stack
    assert Enum.all?(bag(c), &(&1.quantity == 1))

    assert ["Nothing to fill. Free bag slots: 0. Slots to leave free: 0."] = run(s, "item fill")
    assert count(c, @filler) == 16

    # `item add` now says what the player is told with full bags
    assert ["Your inventory is full."] = run(s, "item add #{@other}")
  end

  test "fill leaves exactly `free` slots empty, and asks for no more than there are", %{
    character: c,
    state: s
  } do
    assert ["Filled 13 bag slots with Failed Craft (item 81889). Free bag slots: 3." <> _] =
             run(s, "item fill 3")

    assert free(c) == 3
    assert count(c, @filler) == 13

    # three are free and three are asked for: nothing to do; four asked: nothing to do either
    assert ["Nothing to fill. Free bag slots: 3. Slots to leave free: 3."] = run(s, "item fill 3")
    assert ["Nothing to fill. Free bag slots: 3. Slots to leave free: 4."] = run(s, "item fill 4")
    assert free(c) == 3

    # fewer to leave free: the difference is filled
    assert ["Filled 2 bag slots with Failed Craft (item 81889). Free bag slots: 1." <> _] =
             run(s, "item fill 1")

    assert free(c) == 1
  end

  test "clear-filler removes the filler and nothing else", %{character: c, state: s} do
    assert ["Added item 987 x2."] = run(s, "item add #{@other} 2")
    assert [_] = run(s, "item fill 2")
    assert free(c) == 2

    others =
      bag(c) |> Enum.reject(&(&1.item_id == @filler)) |> Enum.map(&{&1.item_id, &1.quantity})

    assert others != []

    assert ["Removed 13 Failed Craft (item 81889). Free bag slots: 15."] =
             run(s, "item clear-filler")

    assert count(c, @filler) == 0
    assert bag(c) |> Enum.map(&{&1.item_id, &1.quantity}) == others
  end

  test "clear-filler with none to clear says so; bad arguments give the usage", %{state: s} do
    assert ["No Failed Craft (item 81889) in your bags."] = run(s, "item clear-filler")
    assert ["Usage: /c item fill [free]" <> _] = run(s, "item fill many")
    assert ["Usage: /c item fill [free]" <> _] = run(s, "item fill -1")
    assert ["Usage: /c item fill [free]" <> _] = run(s, "item fill 1 2")

    assert [
             "Usage: /c item add <itemId> [quantity] [level] [quality] | /c item fill [free] | /c item clear-filler"
           ] =
             run(s, "item")
  end

  test "outside the world there is no character to fill" do
    state = %{session_data: %{}}
    assert ["Usage: /c item fill" <> _] = run(state, "item fill")
    assert ["You can only do this in the world."] = run(state, "item clear-filler")
  end

  test "the help text lists both commands", %{state: s} do
    [help] = run(s, "help")
    assert help =~ "/c item fill [free]"
    assert help =~ "/c item clear-filler"
  end
end
