defmodule BezgelorWorld.Scripts.LoppsBeneathSandstonesTest.Placer do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:place, {creature_id, position}, _ctx),
    do: [{:spawn, creature_id, position, tag: :placed}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.LoppsBeneathSandstonesTest do
  @moduledoc """
  "Rocks Fall, Everyone Dies" (7143, GitHub #1405): "Recover Lopp remains from beneath Sandstones". No
  lopp lay under any stone (reports 727 and 3009). Destroying a Sandstone (34714) now uncovers a Dead Lopp
  (35204 or 35205) where it stood, and recovering the lopp is what counts.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Scripts.LoppsBeneathSandstones, as: Lopps
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 7143
  @objective 13_184
  @sandstone 34_714
  @at {5.0, 0.0, 5.0}

  defp player do
    %{
      character: %{id: nil, level: 41},
      guid: 1,
      quests: QuestLog.new([%{id: @quest, state: 1, objectives: [0]}])
    }
  end

  defp progress(player),
    do: Enum.find(QuestLog.active(player.quests), &(&1.id == @quest)).objectives

  defp objective do
    {:ok, info} = Info.get(@quest)
    Enum.find(info.objectives, &(&1.id == @objective))
  end

  defp start,
    do:
      start_zone(
        scripts: [{:map, :all, __MODULE__.Placer, nil}, {:creature, [@sandstone], Lopps, nil}]
      )

  # A Sandstone at `@at`, with the respawn time of the captured ones (the importer's placeholder).
  defp stone(zone) do
    :ok = trigger(zone, "Placer", :on_signal, [:place, {@sandstone, @at}])

    [stone] =
      eventually(fn -> (list = creatures_of(zone, @sandstone, @at)) != [] && list end, 2_000)

    :ok =
      Instance.update_creature(zone, stone.entity.guid, fn c ->
        %{c | spawn_def: Map.put(c.spawn_def, :respawn_time_ms, 300_000)}
      end)

    stone.entity.guid
  end

  defp uncover(zone, stone, player) do
    {:ok, _, _} = damage(zone, stone, player, 100_000_000)
    assert [lopp] = eventually(fn -> (list = lopps(zone)) != [] && list end, 2_000)
    lopp
  end

  # What the stone's respawn timer sends.
  defp comes_back({world, instance}, stone),
    do: send(GenServer.whereis(Instance.via_tuple(world, instance)), {:respawn_creature, stone})

  test "destroying a Sandstone uncovers one Dead Lopp where it stood" do
    zone = start()
    player = enter(zone, connection(), position: {6.0, 0.0, 6.0})
    stone = stone(zone)
    assert lopps(zone) == []

    lopp = uncover(zone, stone, player)
    assert lopp.entity.creature_id == Lopps.lopp(stone)
    {x, _, z} = lopp.entity.position
    assert_in_delta x, 5.0, 0.01
    assert_in_delta z, 5.0, 0.01

    # It is there to be recovered: no blow destroys it.
    damage(zone, lopp.entity.guid, player, 100_000_000)
    assert [%{entity: %{guid: guid}}] = lopps(zone)
    assert guid == lopp.entity.guid
    assert script_errors(zone) == []
  end

  test "the lopp lies there while its stone is gone, and goes when the stone is back" do
    zone = start()
    player = enter(zone, connection(), position: {6.0, 0.0, 6.0})
    stone = stone(zone)
    lopp = uncover(zone, stone, player)

    Process.sleep(2_500)
    assert [%{entity: %{guid: guid}}] = lopps(zone)
    assert guid == lopp.entity.guid

    comes_back(zone, stone)
    assert eventually(fn -> lopps(zone) == [] end, 3_000)

    # The next blow uncovers the next one.
    next = uncover(zone, stone, player)
    refute next.entity.guid == lopp.entity.guid
    assert script_errors(zone) == []
  end

  test "pressing the uncovered lopp gives each player the remains, once" do
    zone = start()
    [first, second] = for _ <- 1..2, do: quester(zone)
    lopp = uncover(zone, stone(zone), elem(first, 1)).entity.guid
    assert [recovered(first), recovered(second)] == [0, 0]

    for {_, guid} = player <- [first, second] do
      Instance.activate_unit(zone, guid, lopp, :cast, 1)

      # (the press takes the lopp's activateSpellCastTime, 2 s)
      assert eventually(fn -> recovered(player) == 1 end, 6_000), "no remains for #{guid}"
    end

    {_, guid} = first
    Instance.activate_unit(zone, guid, lopp, :cast, 2)
    Process.sleep(2_500)
    assert recovered(first) == 1
    assert script_errors(zone) == []
  end

  # A player beside the stone with the quest taken: {character id, guid}.
  defp quester(zone) do
    id = 9_405_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0],
      checklist: %{},
      reset: nil
    })

    {id, enter(zone, connection(), id: id, position: {6.0, 0.0, 6.0}, character: [level: 41])}
  end

  defp recovered({id, _guid}),
    do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> hd()

  test "both lopps are used" do
    assert 1..200 |> Enum.map(&Lopps.lopp/1) |> Enum.uniq() |> Enum.sort() == Lopps.lopps()
  end

  test "recovering a lopp counts once; the stone itself does not" do
    [lopp | _] = Lopps.lopps()

    {player, _} = PlayerQuests.creature_killed(player(), @sandstone)
    assert progress(player) == [0]

    {player, _} = PlayerQuests.activated(player, lopp, {{lopp, [1.0, 2.0, 3.0, 1]}, 300_000})
    assert progress(player) == [1]
    {player, _} = PlayerQuests.activated(player, lopp, {{lopp, [1.0, 2.0, 3.0, 1]}, 300_000})
    assert progress(player) == [1]
  end

  test "eight stones with their lopps finish the step" do
    player =
      Enum.reduce(1..8, player(), fn n, player ->
        lopp = Lopps.lopp(n)
        {player, _} = PlayerQuests.creature_killed(player, @sandstone)

        {player, _} =
          PlayerQuests.activated(player, lopp, {{lopp, [n / 1, 2.0, 3.0, 1]}, 300_000})

        player
      end)

    assert progress(player) == [8]
  end

  test "a Sandstone is still something to destroy, and the only unit of the step that covers another" do
    {:ok, %{factionId: faction}} = BezgelorData.Store.get_creature_full(@sandstone)
    stone = %{type: :creature, creature_id: @sandstone, faction: faction}

    # (A neutral thing: its kill credit goes to the lopp, so it is no quest's kill target, and a player can hit it.)
    for side <- [166, 167] do
      player = %{type: :player, faction: side, reputation: %{}}
      assert Faction.units_hostile?(player, stone), "faction #{side} can't destroy it"
    end

    assert ObjectiveRules.covers?(objective(), @sandstone)
    refute Enum.any?(Lopps.lopps(), &ObjectiveRules.covers?(objective(), &1))

    for lopp <- Lopps.lopps(),
        do:
          assert(
            ObjectiveRules.matches?(objective(), {:activate, lopp}, Relations.target_groups(lopp))
          )
  end

  defp lopps(zone), do: Enum.flat_map(Lopps.lopps(), &creatures_of(zone, &1, @at))
end
