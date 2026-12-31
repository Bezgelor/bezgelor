defmodule BezgelorWorld.Progress.CrimsonIsleShipControlsTest do
  @moduledoc """
  The Ship Controls of Crimson Isle (Creature2 39962), the last step of "Last Resistance" (quest 5594,
  objective 8366 "Launch the Transport Ship"). Production reports 7, 9, 38, 40, 48, 50, 56, 154, 200,
  473, 486, 488, 521, 693 and 699: the console cannot be clicked; 53 characters are held at the step and
  the journal has no activation of the unit on any release.

  What the real client needs before it offers the click (WildStar64.exe, see
  `BezgelorWorld.Progress.ScriptedAwards`): the unit's AnimState prerequisite (10053: achievement 1730,
  "That's One Mega Tech!") must pass against the achievements the server has sent it. When it fails,
  0x14046c4d0 sets the unit's state to 1 and 0x140479560 adds no activation: no cursor, no prompt, no
  ClientActivateUnit. A bot that sends ClientActivateUnit itself skips that check, which is why the
  levelling runs passed.

  These tests follow the client's path, not the bots': they start from the quest log the stuck
  characters have (steps 8249 and 8365 done), let the server react as it does to their next zone change
  or the Warbot's death, feed what it publishes to the character's progress tracker, and check the
  ServerAchievementUpdate the client receives and the prerequisite the client evaluates with it.
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerAchievementUpdate
  alias BezgelorWorld.Progress.{Achievements, Engine, ScriptedAwards}
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.PlayerQuests

  @now ~U[2026-12-03 01:00:00Z]
  @character_id 486
  @quest 5594
  @controls 39_962
  @anim_prerequisite 10_053
  @achievement 1730
  @warbot 31_792
  # Crimson Isle (world 870): the WorldZone of Megatech Station's dock (1225) and the station (1219).
  @world 870
  @dock_zone 1225

  defp tracker do
    Engine.new(
      @character_id,
      "Stuck",
      %{level: 5, race: 1, class: 1, faction_id: 166, active_path: 0, world_id: @world},
      %{achievements: [], titles: [], active_title: 0, reputations: %{}}
    )
  end

  # The quest log of the stuck characters (report 486's capture): 8249 and 8365 done, 8366 open.
  defp stuck_info do
    %{
      character: %{id: @character_id, level: 5},
      quests:
        QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [1, 1, 0], reset: nil}]),
      guid: 1
    }
  end

  # What a PlayerQuests call publishes to the character's tracker (Progress.publish/2).
  defp published(fun) do
    {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, @character_id, nil)
    fun.()
    Registry.unregister(BezgelorWorld.Progress.Registry, @character_id)
    # (That the zone was entered is told each time.)
    Enum.reject(received(), &(elem(&1, 0) == :zone_entered))
  end

  defp received do
    receive do
      {:progress, event} -> [event | received()]
    after
      0 -> []
    end
  end

  defp feed(tracker, events) do
    Enum.reduce(events, {tracker, []}, fn event, {t, effects} ->
      {t, more} = Engine.handle(t, event, @now)
      {t, effects ++ more}
    end)
  end

  # The client's own check of the unit's AnimState prerequisite, with the achievements it was sent.
  defp client_offers_click?(tracker) do
    unit = %{achievements: MapSet.new(Achievements.completed_ids(tracker.achievements))}
    Prerequisite.met?(@anim_prerequisite, unit)
  end

  defp sent_achievements(effects) do
    for {:send, %ServerAchievementUpdate{deleted: false, achievements: rows}} <- effects,
        %{achievement_id: id, date_completed: %DateTime{}} <- rows,
        do: id
  end

  test "the controls are gated on achievement 1730, a scripted one the event stream never completes" do
    {:ok, controls} = Store.get_creature_full(@controls)
    assert controls.prerequisiteIdAnimState == @anim_prerequisite

    # uiFlags 0xAF: with 0x80 the client adds the activate spell only while the prerequisite passes.
    assert (controls.uiFlags &&& 0x80) != 0
    assert controls.spell4IdActivate00 == 41_721

    {:ok, prerequisite} = Store.get_prerequisite(@anim_prerequisite)
    assert %{prerequisiteTypeId0: 7, objectId0: @achievement} = prerequisite

    assert {:ok, %{achievementTypeId: 12, worldZoneId: 622}} = Store.get_achievement(@achievement)

    refute client_offers_click?(tracker())
    {t, _} = feed(tracker(), [{:kill, 1, 0}])
    refute client_offers_click?(t)
  end

  test "a stuck character is sent 1730 at its next zone change, and the client then offers the click" do
    refute client_offers_click?(tracker())

    events =
      published(fn -> PlayerQuests.zone_entered(stuck_info(), @world, @dock_zone) end)

    {t, effects} = feed(tracker(), events)

    assert @achievement in sent_achievements(effects),
           "the client must receive ServerAchievementUpdate with 1730 completed"

    assert client_offers_click?(t)
  end

  test "killing the Megatech Warbot sends 1730" do
    {t, effects} = feed(tracker(), [{:kill, @warbot, 0}])
    assert @achievement in sent_achievements(effects)
    assert client_offers_click?(t)
  end

  test "a character before the Warbot step is not given 1730, and one with it is not sent it again" do
    early =
      put_in(
        stuck_info().quests,
        QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: [0, 0, 0], reset: nil}])
      )

    assert published(fn -> PlayerQuests.zone_entered(early, @world, @dock_zone) end) == []

    {t, _} = feed(tracker(), [{:kill, @warbot, 0}])
    events = published(fn -> PlayerQuests.zone_entered(stuck_info(), @world, @dock_zone) end)
    {_, again} = feed(t, events)
    assert sent_achievements(again) == []
  end

  test "the ship controls of Crimson Isle and Camp Icefury each have a rule awarding their achievement" do
    awarded = MapSet.new(ScriptedAwards.achievement_ids())

    missing =
      for unit <- [@controls, 27_196],
          {:ok, c} = Store.get_creature_full(unit),
          {:ok, p} = Store.get_prerequisite(c.prerequisiteIdAnimState),
          i <- 0..2,
          Map.get(p, :"prerequisiteTypeId#{i}") == 7,
          id = Map.get(p, :"objectId#{i}"),
          match?({:ok, %{achievementTypeId: 12}}, Store.get_achievement(id)),
          not MapSet.member?(awarded, id),
          do: {unit, id}

    assert missing == []
  end
end
