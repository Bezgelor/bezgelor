defmodule BezgelorWorld.Tradeskills.DailyTalentPointTest do
  @moduledoc """
  A daily that completes a tech tree entry gives tradeskill XP and a talent point. Both must be in
  what the client is told last (#1872): "Brigade Technologist: Algoroc Volunteers" (1477), the
  dailies 6097, 6098 and 6099.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.Achievements
  alias BezgelorWorld.Quest.{DbStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @technologist 16
  @algoroc_volunteers 1477
  @exile 167

  setup do
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, DbStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    {account, character} = account_with_character(%{level: 13})
    cid = character.id
    Db.put_tradeskill(cid, @technologist, %{xp: 0, active: true})

    # the test process is the connection: it gets the tracker's packets as casts
    {:ok, _} =
      Progress.start_tracker(self(), %{
        id: cid,
        name: character.name,
        level: 13,
        race: character.race,
        class: character.class,
        faction_id: @exile
      })

    on_exit(fn -> Progress.stop(cid) end)

    info = %{
      character: %{
        id: cid,
        name: character.name,
        account_id: account.id,
        level: 13,
        total_xp: 0,
        rest_bonus_xp: 0,
        race: character.race,
        class: character.class,
        faction_id: @exile
      },
      quests: QuestLog.new(DbStore.load(cid)),
      guid: 1
    }

    %{cid: cid, info: info}
  end

  test "the client is told the talent point and the XP together", %{cid: cid, info: info} do
    for quest <- [6097, 6098], do: Progress.publish(cid, {:quest_complete, quest})
    {:ok, state} = Progress.state(cid)
    refute Achievements.completed?(state.achievements, @algoroc_volunteers)
    # "You became a Technologist" (1470)
    assert %{talent_points: 1, xp: 0} = stored(cid)
    from_tracker()

    out = turn_in(info, 6099)
    {:ok, state} = Progress.state(cid)
    assert Achievements.completed?(state.achievements, @algoroc_volunteers)
    assert %{talent_points: 2, xp: 275} = stored(cid)

    # The zone sends its messages while the tracker sends its own: none of the zone's may hold an
    # older state, and the tracker's last one holds everything.
    assert Enum.reject(updates(out), &(&1 == {2, 275})) == []
    assert List.last(from_tracker()) == {2, 275}
  end

  test "a daily that completes no entry tells the XP", %{cid: cid, info: info} do
    {:ok, _} = Progress.state(cid)
    from_tracker()

    out = turn_in(info, 6097)
    {:ok, _} = Progress.state(cid)
    assert %{talent_points: 1, xp: 100} = stored(cid)
    assert List.last(updates(out) ++ from_tracker()) == {1, 100}
  end

  defp turn_in(%{character: %{id: cid}} = info, quest) do
    DbStore.save_quest(cid, %{id: quest, state: 2, flags: 0, objectives: [12], reset: nil})
    {_info, out} = PlayerQuests.finish(%{info | quests: QuestLog.new(DbStore.load(cid))}, quest)
    out
  end

  defp stored(cid),
    do: cid |> Db.list_tradeskills() |> Enum.find(&(&1.tradeskill_id == @technologist))

  # `{talent points, XP}` of each ServerProfessionUpdate of the Technologist
  defp updates(out) do
    for {:player, :server_profession_update, bin} <- out, do: decode(bin)
  end

  defp from_tracker do
    receive do
      {:"$gen_cast",
       {:send_packet, :server_profession_update, <<@technologist::little-32, _::binary>> = bin}} ->
        [decode(bin) | from_tracker()]

      {:"$gen_cast", _} ->
        from_tracker()
    after
      0 -> []
    end
  end

  defp decode(
         <<@technologist::little-32, xp::little-32, _active::32, _flags::32, points::little-32,
           _::binary>>
       ),
       do: {points, xp}
end
