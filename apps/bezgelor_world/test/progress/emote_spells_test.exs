defmodule BezgelorWorld.Progress.EmoteSpellsTest do
  @moduledoc """
  "The Big Cheese" (Achievement 4245, type 12, zone 122: "You found the hidden shrine in Thayd and
  kneeled before it") was never awarded: /kneel before the cheese of Crooked Corners (Creature2
  52687, "Thayd Flavor - Cheese - DWS", spawned at 4159.2 -813.5 -1973.7) only reached the quest
  objectives and the achievement feed, and nothing cast the spell that advances it (Spell4 55422
  "Cheesy Goodness - Thayd - Flavor Buff - DWS", an AchievementAdvance effect for 4245). Player
  report: `/c teleport coordinates 4158.1 -815.1 -1972.1 51`, /kneel, no achievement.

  An emote played near a unit now casts the spells the rule names for that unit and emote on the
  player, within the spell's own range (`Progress.ScriptedAwards.for_emote/1`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Progress.ScriptedAwards

  @cheese 52_687
  @cheesy_goodness 55_422
  @big_cheese 4245
  @kneel 20
  @cheer 28
  @pos {4158.1, -815.1, -1972.1}

  describe "the rule" do
    test "the client data: /kneel is Emotes 20, the spell advances 4245, and 4245 asks for a kneel" do
      assert {:ok, %{universalCommand00: "kneel"}} = Store.get(:emotes, @kneel)

      assert Enum.any?(
               Store.get_spell4_effects(@cheesy_goodness),
               &(&1.effectType == 0x5C and &1.dataBits00 == @big_cheese)
             )

      assert {:ok, %{achievementTypeId: 12, worldZoneId: 122}} =
               Store.get_achievement(@big_cheese)

      assert {:ok, %{max_range: 10.0}} = Store.get(:spells, @cheesy_goodness)
    end

    test "/kneel before the cheese casts Cheesy Goodness; another emote casts nothing" do
      assert {@cheese, @cheesy_goodness} in ScriptedAwards.for_emote(@kneel)
      refute Enum.any?(ScriptedAwards.for_emote(@cheer), &match?({@cheese, _}, &1))
    end
  end

  # {emote, the word a player types, the unit, its place in the capital, the achievement}
  @famous [
    # (the text names no emote: any)
    {23, "wave", 40_628, 22, 4785},
    {20, "kneel", 40_628, 22, 4785},
    {23, "wave", 53_930, 51, 4778},
    {30, "salute", 54_065, 51, 4779},
    {28, "cheer", 47_562, 51, 4780},
    {27, "bow", 47_561, 51, 4781},
    {1, "sigh", 54_438, 22, 4784},
    {30, "salute", 45_495, 22, 4787},
    {32, "sleep", 40_636, 22, 4790},
    {28, "cheer", 52_054, 22, 4791}
  ]

  describe "the famous of the capitals" do
    test "each emote has the spell that advances the achievement named after it, and its unit stands there" do
      for {emote, word, creature, world, achievement} <- @famous do
        assert {:ok, %{universalCommand00: ^word}} = Store.get(:emotes, emote)
        assert {^creature, spell} = List.keyfind(ScriptedAwards.for_emote(emote), creature, 0)

        assert [%{effectType: 0x5C, dataBits00: ^achievement, dataBits01: 1}] =
                 Store.get_spell4_effects(spell)

        assert {:ok, %{achievementTypeId: 12, value: 1}} = Store.get_achievement(achievement)
        assert {:ok, %{max_range: range}} = Store.get(:spells, spell)
        assert range in [25.0, 30.0, 35.0, 60.0]

        # (what the zone puts there: Mondo Zax is one of the units we place in Illium)
        {:ok, units, _} = BezgelorWorld.Zone.Creatures.world_spawn_defs(world)
        assert Enum.any?(units, &(&1.creature_id == creature)), "#{creature} is not in world #{world}"
      end
    end
  end

  describe "in a zone" do
    defp at(dx), do: {elem(@pos, 0) + dx, elem(@pos, 1), elem(@pos, 2)}

    defp spawn_cheese(zone, position), do: spawn_unit(zone, @cheese, position)

    defp spawn_unit({w, _instance} = zone, creature_id, position) do
      {:ok, guid} = CreatureManager.spawn_creature(1, position, w)

      :ok =
        Instance.update_creature(zone, guid, fn c ->
          entity = %{c.entity | creature_id: creature_id, health: 100}

          c
          |> Map.put(:entity, entity)
          |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 0})
          |> Map.put(:spawn_position, position)
        end)

      guid
    end

    test "/kneel with no target beside the cheese casts Cheesy Goodness on the player" do
      zone = start_zone()
      _cheese = spawn_cheese(zone, at(1.5))
      guid = enter(zone, connection(), position: @pos)

      Instance.entity_emote(zone, guid, 0, @kneel)
      _ = await_spell_start(@cheesy_goodness)
    end

    test "a /wave at Dorian Walker casts the spell of Waving at Walker on the player" do
      zone = start_zone()
      dorian = spawn_unit(zone, 53_930, at(4.0))
      guid = enter(zone, connection(), position: @pos)

      Instance.entity_emote(zone, guid, dorian, 23)
      _ = await_spell_start(61_177)
    end

    test "any emote before the hologram of Artemis Zin casts her spell on the player" do
      zone = start_zone()
      _hologram = spawn_unit(zone, 40_628, at(12.0))
      guid = enter(zone, connection(), position: @pos)

      Instance.entity_emote(zone, guid, 0, @cheer)
      _ = await_spell_start(61_213)
    end

    test "another emote, or a kneel beyond the spell's 10 m, casts nothing" do
      zone = start_zone()
      _cheese = spawn_cheese(zone, at(15.0))
      guid = enter(zone, connection(), position: @pos)

      Instance.entity_emote(zone, guid, 0, @kneel)

      zone2 = start_zone()
      _near = spawn_cheese(zone2, at(1.5))
      guid2 = enter(zone2, connection(), position: @pos, id: 7_702)
      Instance.entity_emote(zone2, guid2, 0, @cheer)

      packets = collect_packets(1_000)

      refute Enum.any?(packets, fn {op, data} ->
               op == :server_spell_start and spell_id(data) == @cheesy_goodness
             end)
    end
  end

  defp spell_id(data) do
    r = BezgelorProtocol.PacketReader.new(data)
    {:ok, _cast, r} = BezgelorProtocol.PacketReader.read_uint32(r)
    {:ok, id, _} = BezgelorProtocol.PacketReader.read_bits(r, 18)
    id
  end
end
