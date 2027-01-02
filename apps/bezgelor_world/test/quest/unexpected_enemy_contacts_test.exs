defmodule BezgelorWorld.Quest.UnexpectedEnemyContactsTest do
  @moduledoc """
  "An Unexpected Enemy" (9069 Dominion, 9070 Exile): the contact to speak with has two markers, one in Malgrave and one
  in the faction's capital (objective 16351: 41859 and 41874 in Illium; 16352: 41860 and 41875 in Thayd). Only the
  Malgrave ones had a contact, so a player who followed the map in the capital found nobody (GitHub 1156, reports 3018
  and 3084).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests}

  @talk_to 3
  # The Illium marker is 4.8 m above the landing pad the contact stands on.
  @above 5.0
  # quest, talk objective, contact, its {world, marker}s, the player's faction
  @cases [
    {9069, 16_351, 53_238, [{1061, 41_859}, {22, 41_874}], 166},
    {9070, 16_352, 53_237, [{1061, 41_860}, {51, 41_875}], 167}
  ]

  for {quest, objective, contact, places, faction} <- @cases do
    test "quest #{quest}: the contact stands at each of the talk step's markers" do
      {:ok, info} = Info.get(unquote(quest))
      step = Enum.find(info.objectives, &(&1.id == unquote(objective)))
      assert step.type == @talk_to
      assert step.data == unquote(contact)

      for {world, marker} <- unquote(Macro.escape(places)) do
        {:ok, m} = Store.get_world_location(marker)
        assert m.worldId == world

        {:ok, defs, _designed} = Creatures.world_spawn_defs(world)

        assert [spawn] = for(d <- defs, d.creature_id == unquote(contact), do: d),
               "world #{world}: no contact #{unquote(contact)}, or more than one"

        [x, y, z] = spawn.position
        assert :math.sqrt((x - m.position0) ** 2 + (z - m.position2) ** 2) < 1.0
        assert y <= m.position1 + 0.5 and m.position1 - y < @above
      end
    end

    test "quest #{quest}: speaking with the contact does the step" do
      info = %{
        character: %{id: nil, level: 50, race: 1, class: 1, faction_id: unquote(faction)},
        quests:
          QuestLog.new([
            %{id: unquote(quest), state: 1, flags: 2, objectives: [0, 0, 0], reset: nil}
          ])
      }

      {info, _out} = PlayerQuests.interacted(info, unquote(contact))
      quest = info.quests |> QuestLog.active() |> Enum.find(&(&1.id == unquote(quest)))
      assert hd(quest.objectives) == 1
    end
  end
end
