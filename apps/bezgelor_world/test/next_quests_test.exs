defmodule BezgelorWorld.NextQuestsTest do
  @moduledoc """
  `/c next` (`BezgelorWorld.NextQuests`): every quest it suggests is one the server gives this player, with a
  giver who stands where the answer says; a finished quest is no longer suggested, and the player who has
  outgrown a region is told of others (docs/design/player-commands.md).
  """
  use ExUnit.Case, async: true

  import BezgelorWorld.WhyFixtures

  alias BezgelorWorld.{CommandPermissions, NextQuests, PlayerCommands, TeleportShortcuts}
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}

  @exile 167
  @dominion 166

  # By the Ancient Tower in Northern Wilds (Deadeye Brightland).
  @tower {4185.6, -770.0, -5695.5}

  defp player(overrides \\ %{}), do: snap(Map.merge(%{position: @tower}, overrides))

  # The server's own answer, with the quest's givers in view.
  defp accepted?(id, snap) do
    ctx = %{
      level: snap.level,
      faction: snap.character.faction_id,
      race: snap.character.race,
      class: snap.character.class,
      meets_prerequisite: &BezgelorWorld.Spell.Prerequisite.met?(&1, snap.unit),
      visible_creatures: MapSet.new(Relations.givers(id))
    }

    match?({:ok, _, _}, QuestLog.accept(snap.log, id, ctx))
  end

  test "a new player in Northern Wilds is shown quests of that region the server would give, the nearest first" do
    snap = player()
    found = NextQuests.suggest(snap)

    assert found.here == "Northern Wilds"
    assert found.near != []

    for quest <- found.near do
      assert accepted?(quest.id, snap), "#{quest.id}"
      assert quest.level in NextQuests.levels(3), "#{quest.id}"
      assert quest.world_id == 426, "#{quest.id}"

      places = TeleportShortcuts.places(Relations.givers(quest.id))
      assert Enum.any?(places, &(&1.position == quest.position)), "#{quest.id}"
    end

    once = Enum.reject(found.near, & &1.repeats?)
    assert Enum.map(once, & &1.distance) == Enum.sort(Enum.map(once, & &1.distance))
  end

  test "a quest taken or finished is not suggested again" do
    [first | _] = NextQuests.suggest(player()).near
    {:ok, info} = Info.get(first.id)
    refute Info.take_again?(info)

    for state <- [1, 3] do
      near = NextQuests.suggest(player(%{log: log([{first.id, state, 0}])})).near
      refute first.id in Enum.map(near, & &1.id)
    end
  end

  test "a quest of the other side is never suggested" do
    for {faction, other} <- [{@exile, 1}, {@dominion, 0}], level <- [3, 10, 20, 35, 50] do
      snap = player(%{level: level, character: %{faction_id: faction}, unit: %{faction: faction}})
      found = NextQuests.suggest(snap)
      ids = Enum.map(found.near ++ Enum.map(found.regions, & &1.first), & &1.id)

      assert ids != [], "faction #{faction}, level #{level}"

      for id <- ids do
        {:ok, info} = Info.get(id)
        assert Info.field(info, :questPlayerFactionEnum) != other, "#{id}"
        assert accepted?(id, snap), "#{id}"
      end
    end
  end

  test "a player who has outgrown the region is told of others, the one with the most quests first" do
    found = NextQuests.suggest(player(%{level: 20}))

    assert found.regions != []
    refute found.here in Enum.map(found.regions, & &1.region)

    counts = Enum.map(found.regions, & &1.count)
    assert counts == Enum.sort(counts, :desc)

    for %{levels: {low, high}} <- found.regions do
      assert low in NextQuests.levels(20) and high in NextQuests.levels(20)
    end

    lines = NextQuests.lines(found)
    assert "Elsewhere:" in lines

    assert List.last(lines) =~
             ~r/^.+: \d+ quests?, levels? \d+( to \d+)?\. For example '.+' \(level \d+/
  end

  test "a finished quest comes first, with who takes it" do
    quest = handed_in_to_somebody()
    found = NextQuests.suggest(player(%{log: log([{quest, 2, 1}])}))

    assert [{title, [receiver | _]}] = found.hand_in
    assert found.in_progress == 0
    assert hd(NextQuests.lines(found)) == "Ready to hand in: '#{title}' (#{receiver})."
  end

  defp handed_in_to_somebody do
    {id, _title, _info} =
      find_quest(fn q, _info ->
        id = Map.get(q, :id) || Map.get(q, :ID)
        done = player(%{log: log([{id, 2, 1}])})
        match?({:ok, {:far, [_ | _]}}, BezgelorWorld.Why.Quest.hand_in(id, done))
      end)

    id
  end

  test "a full quest log is said, and no quest is suggested" do
    quests =
      quests()
      |> Stream.map(&(Map.get(&1, :id) || Map.get(&1, :ID)))
      |> Stream.filter(fn id ->
        {:ok, info} = Info.get(id)
        not Info.contract?(info)
      end)
      |> Enum.take(QuestLog.max_active())

    found = NextQuests.suggest(player(%{log: log(for id <- quests, do: {id, 1, 0})}))

    assert found.full? and found.near == [] and found.regions == []
    assert List.last(NextQuests.lines(found)) =~ "quest log is full"
  end

  test "the directions are the map's: north is -z and east is +x" do
    for {to, direction} <- [
          {{0, 0, -10}, "north"},
          {{10, 0, -10}, "north-east"},
          {{10, 0, 0}, "east"},
          {{10, 0, 10}, "south-east"},
          {{0, 0, 10}, "south"},
          {{-10, 0, 10}, "south-west"},
          {{-10, 0, 0}, "west"},
          {{-10, 0, -10}, "north-west"}
        ] do
      assert NextQuests.direction({0, 5, 0}, to) == direction
    end
  end

  test "it is a command for everyone, it explains itself, and outside the world it says so" do
    assert "next" in PlayerCommands.verbs()
    assert CommandPermissions.required(["next"]) == :public
    assert NextQuests.run("help", %{}) == NextQuests.help()
    assert NextQuests.run("", %{}) == ["You can only use /c next in the world."]

    lines = NextQuests.run("", %{character_id: 1}, snapshot: {:ok, player()})
    assert "Quests for level 3 in Northern Wilds:" in lines

    assert Enum.any?(
             lines,
             &(&1 =~ ~r/^1\. '.+' \(level \d+\) from .+, \d+ m (north|east|south|west)/)
           )
  end
end
