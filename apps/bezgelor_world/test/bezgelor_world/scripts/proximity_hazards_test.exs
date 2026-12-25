defmodule BezgelorWorld.Scripts.ProximityHazardsTest do
  @moduledoc """
  GitHub #1111 (report 472): Wigwalli Treasure (quest 9212, step 17651 "Find a Wigwalli Buried Shiny")
  showed no proximity meter and no dig button, so the buried treasure could not be found. Hazard 116
  "Wigwalli Treasure Proximity" now shows how near the nearest treasure (Creature2 45442) is, its
  threshold puts the "Dig for Treasure!" bar on the player (Spell4 44477, ActionBarShortcutSet 410)
  and a dig (Spell4 44479) within reach of a treasure gives the Wigwalli Buried Shiny (Item2 27373),
  which the step counts (`BezgelorWorld.Hazard.Proximity`, `BezgelorWorld.Scripts.ProximityHazards`,
  `BezgelorWorld.Scripts.ProximityDig`). Every packet is checked by the client oracle when it is there.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Hazard.Proximity
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.{ProximityDig, ProximityHazards}

  @hazard 116
  @quest 9_212
  @treasure 45_442
  @shiny 27_373
  @dig_bar_spell 44_477
  @dig 44_479

  describe "the meter (pure)" do
    test "Wigwalli Treasure is linked to its quest, treasure, dig and collected item" do
      assert [%{hazard: @hazard, quest: @quest, unit: @treasure, dig: @dig} = h] =
               Proximity.in_world(51)

      assert Proximity.item(h) == @shiny
      assert Proximity.for_dig(@dig) == h
    end

    # The threshold, 50, is a percentage of the meter's 75: its mark is at half of the client's bar.
    test "it appears within 75 m, fills as the player closes in and shows the dig bar from half of it on, within 37.5 m" do
      entry = Hazard.entry(@hazard)

      assert {nil, []} = Proximity.step(entry, nil, 80.0)
      assert {m1, [:enable, :update]} = Proximity.step(entry, nil, 40.0)
      assert m1.value == 35.0 and m1.tier == 0

      assert {m2, [{:start_spell, @dig_bar_spell}, :update]} = Proximity.step(entry, m1, 37.5)
      assert m2.value == 37.5 and m2.tier == 1

      # Standing still: nothing to send.
      assert {^m2, []} = Proximity.step(entry, m2, 37.5)

      assert {m3, [{:end_spell, @dig_bar_spell}, :update]} = Proximity.step(entry, m2, 38.0)
      assert m3.tier == 0

      # Out of reach, or the step done (no distance): the bar and the meter go.
      assert {nil, [{:end_spell, @dig_bar_spell}, :remove]} = Proximity.step(entry, m2, nil)
      assert {nil, [:remove]} = Proximity.step(entry, m3, 90.0)
    end

    test "a dig finds a treasure within 5 m only" do
      assert Proximity.dig_found?([{0.0, 0.0, 0.0}, {50.0, 0.0, 0.0}], {3.0, 0.0, 4.0})
      refute Proximity.dig_found?([{0.0, 0.0, 0.0}], {6.0, 0.0, 0.0})
      refute Proximity.dig_found?([], {0.0, 0.0, 0.0})
    end
  end

  describe "in Whitevale" do
    setup do
      zone = whitevale()

      # (after the zone: `start_zone/1` checks the database out)
      {_account, character} = account_with_character(%{})
      MemoryStore.reset(character.id)
      on_exit(fn -> MemoryStore.reset(character.id) end)

      {:ok, zone: zone, character: character, treasure: treasure_spot(zone)}
    end

    defp on_quest(character),
      do:
        MemoryStore.save_quest(character.id, %{
          id: @quest,
          state: 1,
          flags: 2,
          objectives: [0],
          reset: nil
        })

    defp pulse(zone, n \\ 1),
      do: for(_ <- 1..n, do: trigger(zone, "ProximityHazards", :on_timer, [:pulse, nil]))

    defp in_bags?(character),
      do:
        character.id
        |> BezgelorWorld.Inventory.load()
        |> BezgelorWorld.Inventory.has_item_count?(@shiny, 1)

    defp objectives(character),
      do: (character.id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

    # The press of the bar's one button, then the client's answers to the dig's client-side interaction
    # (ClientSideInteraction 807, a 3.5 s hold): started, then succeeded.
    defp dig(zone, guid) do
      collect_packets(100)

      assert Instance.bar_button(zone, guid, %{
               set: 7,
               index: 0,
               target: 0,
               position: nil,
               client_cast_id: 11
             }) == :cast

      r = BezgelorProtocol.PacketReader.new(await_packet(:server_spell_start, 3_000))
      {:ok, cast_id, _} = BezgelorProtocol.PacketReader.read_uint32(r)
      Instance.client_side_interaction(zone, guid, cast_id, 3)
      Instance.client_side_interaction(zone, guid, cast_id, 1)
    end

    test "near a treasure the meter and the dig bar appear, and a dig gives the Shiny", %{
      zone: zone,
      character: character,
      treasure: {x, y, z}
    } do
      on_quest(character)

      guid =
        enter(zone, connection(),
          id: character.id,
          position: {x + 3.0, y, z},
          character: [level: 28]
        )

      collect_packets(300)

      pulse(zone)
      await_packet(:server_hazard_list)
      await_packet(:server_hazard_action)
      assert eventually(fn -> has_aura?(zone, guid, @dig_bar_spell) end, 3_000)

      dig(zone, guid)
      assert eventually(fn -> in_bags?(character) end, 10_000)

      assert eventually(fn -> objectives(character) == [1] end, 5_000),
             inspect(objectives(character))

      # The step done, the meter and its bar go.
      collect_packets(200)
      pulse(zone)
      assert eventually(fn -> not has_aura?(zone, guid, @dig_bar_spell) end, 3_000)
    end

    test "a dig 10 m from the treasure finds nothing", %{
      zone: zone,
      character: character,
      treasure: {x, y, z}
    } do
      on_quest(character)

      guid =
        enter(zone, connection(),
          id: character.id,
          position: {x + 10.0, y, z},
          character: [level: 28]
        )

      collect_packets(300)
      pulse(zone)
      assert eventually(fn -> has_aura?(zone, guid, @dig_bar_spell) end, 3_000)

      dig(zone, guid)
      Process.sleep(3_000)
      refute in_bags?(character)
      assert objectives(character) == [0]
    end

    test "a player without the quest sees no meter", %{
      zone: zone,
      character: character,
      treasure: {x, y, z}
    } do
      guid =
        enter(zone, connection(),
          id: character.id,
          position: {x + 3.0, y, z},
          character: [level: 28]
        )

      collect_packets(300)
      pulse(zone, 3)
      Process.sleep(300)

      refute Enum.any?(collect_packets(300), &match?({:server_hazard_list, _}, &1))
      refute has_aura?(zone, guid, @dig_bar_spell)
    end
  end

  # A cold start of the world can outlast the helper's wait on a loaded machine: try again.
  defp whitevale(tries \\ 3) do
    start_zone(
      world_id: 51,
      instance_id: 846_000 + System.unique_integer([:positive]),
      scripts: [
        {:map, :all, ProximityHazards, nil},
        {:spell, [@dig], ProximityDig, nil}
      ]
    )
  catch
    :exit, {{:timeout, _}, _} when tries > 1 -> whitevale(tries - 1)
    :exit, {:timeout, _} when tries > 1 -> whitevale(tries - 1)
  end

  # The treasure nearest the middle of the quest's search area (WorldLocation2 43512).
  defp treasure_spot(zone) do
    spots =
      for c <- creatures_of(zone, @treasure, {3671.4, -937.3, -550.6}, 600.0),
          do: c.entity.position

    assert spots != []
    Enum.min_by(spots, fn {px, _, pz} -> (px - 3671.4) ** 2 + (pz + 550.6) ** 2 end)
  end

  defp has_aura?(zone, guid, spell4_id) do
    case Instance.spell_state(zone, guid) do
      %{auras: auras} -> Enum.any?(auras, &(&1.spell4_id == spell4_id))
      _ -> false
    end
  end
end
