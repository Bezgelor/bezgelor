defmodule BezgelorWorld.Spell.UsedUnitLookTest do
  @moduledoc """
  A timed Disguise row (Spell4Effects 31) of a unit's own activate spell changes the look of the unit a player used: the
  robbed Drunkard of "So, Ye Wanna Be a Pirate" (GitHub #2962) lies without his coat for 4 s, as the recording shows
  (youtube 0PnJ8oTtf8Y 1:18). The client does not draw the row by itself, so the unit's viewers are sent its display.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Zone.Creatures

  @me 0x2000_0001
  @drunkard 75_496
  @own 39_872
  # The display of Creature2 75499, "Deadstar Drunkard - Disguise NPC".
  @stripped 23_723

  defp player, do: %{guid: @me, type: :player, entity_type: 20, health: 100, faction: 167, level: 50, alive?: true, auras: []}

  defp unit(creature, attrs \\ %{}) do
    Map.merge(
      %{
        guid: 0x4000_0001,
        type: :creature,
        entity_type: 0,
        health: 100,
        creature_id: creature,
        faction: 219,
        level: 50,
        alive?: true
      },
      attrs
    )
  end

  # The looks of the Disguise rows of `spell4_id` that land on `target`.
  defp looks(spell4_id, target, caster \\ player()) do
    for %{effectType: 31} = row <- BezgelorData.Store.get_spell4_effects(spell4_id),
        t = %{flags: 2, unit: target, effects: []},
        {_, actions, _} = AuraEffects.apply(row, row.id, t, 0, %{id: spell4_id}, caster, {[t], [], []}),
        {:apply_aura, _, aura} <- actions,
        do: {aura[:look], aura.duration}
  end

  test "the looks of the quest's units, one for each side" do
    assert looks(87_572, unit(@drunkard)) == [{@stripped, 4_000}]
    assert looks(87_572, unit(75_487)) == [{36_510, 4_000}]
    assert looks(87_571, unit(75_489)) == [{36_511, 4_000}]
    # The Exile Pugilist's row names another creature: he keeps his gloves.
    assert looks(87_571, unit(75_497)) == []
  end

  test "a Soulrot Elixir is unseen for the 3 s until it is despawned; a row that lasts until removed changes no look" do
    assert [{display, 3_000}] = looks(39_242, unit(22_362))
    assert is_integer(display)
    assert [{nil, 0}] = looks(34_867, unit(30_839))
  end

  test "a used unit does not keep the outfit of a row that lasts until removed; another cast at it dresses it" do
    outfits = fn spell4_id, target ->
      for %{effectType: 112} = row <- BezgelorData.Store.get_spell4_effects(spell4_id),
          t = %{flags: 2, unit: target, effects: []},
          {_, actions, _} = AuraEffects.apply(row, row.id, t, 0, %{id: spell4_id}, player(), {[t], [], []}),
          {:apply_aura, _, aura} <- actions,
          do: aura[:outfit_info]
    end

    # The Wounded Alchemist (6412) and the Wounded Researcher (8841), healed; the squirg's helm.
    assert outfits.(66_484, unit(28_572)) == [nil]
    assert outfits.(66_599, unit(47_444)) == [nil]
    assert outfits.(45_290, unit(28_572)) == [9_486]
  end

  test "no look for a unit in a fight, another creature or a player" do
    assert looks(39_242, unit(22_362, %{fighting?: true})) == [{nil, 3_000}]
    assert looks(39_242, unit(@drunkard)) == [{nil, 3_000}]
    assert looks(39_242, Map.put(player(), :guid, 0x4000_0001)) == [{nil, 3_000}]
  end

  describe "what the unit's viewers see" do
    setup do
      guid = 0x4000_0000 + System.unique_integer([:positive])
      CreatureViewers.add(guid, self())
      on_exit(fn -> CreatureViewers.remove(guid, self()) end)
      position = {3393.0, -1033.5, -4367.3}

      creature = %{
        entity: %BezgelorCore.Entity{
          guid: guid,
          type: :creature,
          level: 50,
          position: position,
          rotation: {0.0, 0.0, 0.0},
          health: 100,
          max_health: 100,
          creature_id: @drunkard,
          faction: 219
        },
        template: %{display_info: @own, max_health: 100, level: 50, faction: :neutral},
        ai: BezgelorCore.AI.new(position, wander_enabled: false),
        spawn_def: %{entity_type: 0, creature_id: @drunkard, display_info: @own, faction1: 219, faction2: 219, stat_overrides: []},
        auras: %{}
      }

      {:ok, guid: guid, cs: %Creatures{creatures: %{guid => creature}}}
    end

    defp robbed(cs, guid, now, cast \\ 1) do
      aura = %{
        effect_unique_id: cast,
        effect_id: 229_224,
        spell4_id: 87_572,
        type: 31,
        cc_state: nil,
        caster_guid: @me,
        cast_id: cast,
        duration: 4_000,
        persistence: [],
        look: @stripped
      }

      Creatures.apply_aura(cs, guid, aura, now)
    end

    # The displays shown and the lasting effects sent since the last call, in order.
    defp seen(acc \\ []) do
      receive do
        {:"$gen_cast", {:send_packet, :server_entity_visual_update, data}} ->
          {:ok, packet, _} = data |> PacketReader.new() |> ServerEntityVisualUpdate.read()
          seen([packet.display_info | acc])

        {:"$gen_cast", {:send_packet, :server_spell_visual_list_add, _}} ->
          seen([:effects | acc])

        {:"$gen_cast", _} ->
          seen(acc)

        # The zone's clock, 500 ms later (`Zone.Instance` handles it): his lasting effects again.
        {:lasting_effects, _guid} ->
          seen([:effects_due | acc])
      after
        0 -> Enum.reverse(acc)
      end
    end

    # What a player who comes into view is sent.
    defp newcomer(cs, guid) do
      state = Creatures.view_state(cs.creatures[guid])
      {CreatureView.look(state), Enum.any?(CreatureView.packets_for(state), &match?({:server_spell_visual_list_add, _}, &1))}
    end

    test "the look, then his own again with his lasting effects", %{cs: cs, guid: guid} do
      assert newcomer(cs, guid) == {nil, true}
      cs = robbed(cs, guid, 0)
      assert seen() == [@stripped]
      assert newcomer(cs, guid) == {@stripped, false}

      cs = Creatures.expire_auras(cs, 3_900)
      assert seen() == []
      cs = Creatures.expire_auras(cs, 4_000)
      assert seen() == [@own]
      Process.sleep(600)
      assert seen() == [:effects_due]
      assert newcomer(cs, guid) == {nil, true}

      Creatures.show_lasting_effects(cs, guid)
      assert seen() == [:effects]
      # Robbed again before they are due: not under the other look.
      cs = robbed(cs, guid, 4_100, 2)
      assert seen() == [@stripped]
      Creatures.show_lasting_effects(cs, guid)
      assert seen() == []
    end

    test "a second robbing while it lasts holds it for its own time", %{cs: cs, guid: guid} do
      cs = cs |> robbed(guid, 0, 1) |> robbed(guid, 2_000, 2) |> Creatures.expire_auras(4_000)
      refute @own in seen()
      Creatures.expire_auras(cs, 6_000)
      assert seen() == [@own]
    end

    test "taken off early; a dead unit gets no effects", %{cs: cs, guid: guid} do
      robbed = robbed(cs, guid, 0)
      seen()
      cs = Creatures.remove_auras(robbed, guid, :all, :removed)
      assert seen() == [@own]

      cs = update_in(cs.creatures[guid].ai, &BezgelorCore.AI.set_dead/1)
      Creatures.show_lasting_effects(cs, guid)
      assert seen() == []
    end

    test "a unit with another display of its own gets that one back", %{cs: cs, guid: guid} do
      cs = put_in(cs.creatures[guid][:node_display], 27_356)
      cs = robbed(cs, guid, 0)
      Creatures.expire_auras(cs, 4_000)
      assert [@stripped, 27_356 | _] = seen()
    end
  end
end
