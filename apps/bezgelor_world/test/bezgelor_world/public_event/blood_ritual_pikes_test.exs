defmodule BezgelorWorld.BloodRitualPikesTest do
  @moduledoc """
  The Bloodfire Blood Ritual (PublicEvent 96, Deradune, Bloodfire Village; issues 1052 and 3735) in the real zone: a
  Draken Pike takes four skulls, each used up; ten pikes are the forty of "Place Skulls on Pikes" (232). A pike counted
  once in five minutes for each player before, so one player stopped at 10 of 40 for that time. Then the rite, and the event again with bare pikes.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias Bezgelor.Events.TestHelpers, as: Events
  alias BezgelorProtocol.CreatureView
  alias BezgelorProtocol.Packets.World.ServerScheduledEvent
  alias BezgelorWorld.{CreatureViewers, Inventory, Progress}
  alias BezgelorWorld.Progress.{Achievements, Reputation}
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.BloodfireBloodRitual

  @moduletag :database
  # (world 22 loads for each test, and the last waits out the event's 26 s)
  @moduletag timeout: 300_000

  @event 96
  @objective 232
  @pikes [9_993, 10_041]
  @animal_skull 6_167
  @humanoid_skull 6_200
  @quest 3_320
  @village 484
  @altar 1_174
  @spire {-5_596.9, -966.0, -706.0}
  @script "BloodfireBloodRitual"

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo, ownership_timeout: 300_000)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})

    zone =
      start_zone(
        world_id: 22,
        instance_id: 22_000 + System.unique_integer([:positive]),
        public_events: [Definitions.get(@event)],
        scripts: [{:map, :all, BloodfireBloodRitual, nil}],
        load_timeout: 240_000
      )

    %{zone: zone}
  end

  defp villager(zone, opts \\ []) do
    {faction, race} = opts[:people] || {166, 12}

    {_account, character} =
      account_with_character(%{
        world_id: 22,
        world_zone_id: @village,
        faction_id: faction,
        race: race
      })

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    for {item, n} <- opts[:items] || [], do: give(character.id, item, n)

    conn = connection()

    guid =
      enter(zone, conn,
        id: character.id,
        position: @spire,
        health: 100_000_000,
        character: [
          world_zone_id: @village,
          faction_id: faction,
          race: race,
          level: 8,
          name: character.name
        ]
      )

    {:ok, _} =
      Progress.start_tracker(
        conn,
        %{character | faction_id: faction} |> Map.from_struct() |> Map.put(:title, 0)
      )

    Progress.attach_zone(character.id, zone, guid)
    Instance.zone_entered(zone, guid, @village)

    assert eventually(
             fn ->
               match?(%{@event => %{status: :active, members: m}} when m > 0, public_events(zone))
             end,
             10_000
           )

    %{guid: guid, id: character.id, conn: conn}
  end

  defp give(character_id, item, n) do
    {:ok, model} = character_id |> Inventory.load() |> Inventory.create(item, n, :loot)
    {:ok, _packets} = Inventory.commit(model, reason: :loot)
  end

  defp held(player, item), do: player.id |> Inventory.load() |> Inventory.item_count(item)
  defp placed(zone), do: public_events(zone)[@event].objectives[@objective]

  defp pikes(zone), do: Enum.flat_map(@pikes, &creatures_of(zone, &1, @spire, 30.0))
  defp pike(zone, guid), do: Enum.find(pikes(zone), &(&1.entity.guid == guid))

  defp place(zone, player, pike) do
    Instance.activate_unit(zone, player.guid, pike, :cast)
    Process.sleep(1_200)
  end

  test "a pike takes four skulls, each used up, and then nobody can use it", %{zone: zone} do
    player = villager(zone, items: [{@animal_skull, 2}, {@humanoid_skull, 4}])
    assert length(pikes(zone)) == 10
    assert Enum.all?(pikes(zone), &(CreatureView.lasting_effects(&1) == []))
    [%{entity: %{guid: pike}} | _] = pikes(zone)
    CreatureViewers.add(pike, player.conn)

    # The spire stands in State0 from the start: only from it does the client play the smoke before the lightning.
    assert [spire] = creatures_of(zone, 10_042, @spire, 30.0)
    assert %{value: 3} = Enum.find(spire.spawn_def.stat_overrides, &(&1.stat_id == 12))

    for n <- 1..4 do
      _ = collect_packets(100)
      place(zone, player, pike)
      assert eventually(fn -> placed(zone) == n end, 3_000), "skull #{n}: #{placed(zone)}"
      sent = for {op, _} <- packets_so_far(zone, player.guid), do: op
      assert :server_spell_visual_list_add in sent
      refute :server_spell_visual_effect_remove_list in sent
      assert :server_unit_in_use in sent == (n == 4)
      assert length(CreatureView.lasting_effects(pike(zone, pike))) == if(n == 4, do: 5, else: n)
    end

    assert held(player, @animal_skull) == 0
    assert held(player, @humanoid_skull) == 2
    assert [5_555, 5_556, 5_575, 5_576, 8_086] = CreatureView.lasting_effects(pike(zone, pike))
    assert pike(zone, pike).unit_in_use
    assert_action(zone, {:keep_stand_state, ^pike, 4})

    # A fifth is refused, by the same player and by another, and takes nothing.
    place(zone, player, pike)
    other = villager(zone, items: [{@humanoid_skull, 1}])
    place(zone, other, pike)
    assert placed(zone) == 4
    assert {held(player, @humanoid_skull), held(other, @humanoid_skull)} == {2, 1}

    # Each skull is reputation with The Deradune Watch, one more for "Headhunter" and the player's share of the event.
    {:ok, progress} = Progress.state(player.id)
    assert progress.reputation[609] == Reputation.starting_amount(609, 166) + 80
    assert Achievements.completed?(progress.achievements, 342)
    assert progress.achievements.rows[1_899].data0 == 4
    assert public_events(zone)[@event].contributions[player.id] == 40

    assert script_errors(zone) == []
  end

  test "an Exile's skull counts for the event and earns no favor of the Dominion", %{zone: zone} do
    player = villager(zone, items: [{@animal_skull, 1}], people: {167, 1})
    [%{entity: %{guid: pike}} | _] = pikes(zone)
    place(zone, player, pike)
    assert eventually(fn -> placed(zone) == 1 end, 3_000)
    assert held(player, @animal_skull) == 0
    {:ok, progress} = Progress.state(player.id)
    refute Map.has_key?(progress.reputation, 609)
    refute Achievements.completed?(progress.achievements, 342)
  end

  test "two players at one pike, one of them an Exile, share its four skulls", %{zone: zone} do
    dominion = villager(zone, items: [{@humanoid_skull, 4}])
    exile = villager(zone, items: [{@animal_skull, 4}], people: {167, 1})
    [%{entity: %{guid: pike}} | _] = pikes(zone)
    place(zone, dominion, pike)
    assert eventually(fn -> placed(zone) == 1 end, 3_000)

    # Both press at once. The second time one place is left for the two of them, and then none.
    for _ <- 1..3 do
      Instance.activate_unit(zone, dominion.guid, pike, :cast)
      Instance.activate_unit(zone, exile.guid, pike, :cast)
      Process.sleep(1_200)
    end

    assert eventually(fn -> pike(zone, pike).unit_in_use end, 3_000)
    assert placed(zone) == 4
    assert length(CreatureView.lasting_effects(pike(zone, pike))) == 5

    # Who came too late keeps the skull; each has the share of the event of the skulls they placed.
    {ours, theirs} = {4 - held(dominion, @humanoid_skull), 4 - held(exile, @animal_skull)}
    assert ours + theirs == 4 and ours >= 2 and theirs >= 1
    shares = public_events(zone)[@event].contributions
    assert {shares[dominion.id], shares[exile.id]} == {ours * 10, theirs * 10}

    {:ok, progress} = Progress.state(dominion.id)
    assert progress.reputation[609] == Reputation.starting_amount(609, 166) + 20 * ours
    {:ok, progress} = Progress.state(exile.id)
    refute Map.has_key?(progress.reputation, 609)
    assert script_errors(zone) == []
  end

  test "a stack the player's connection changed meanwhile is left alone", %{zone: zone} do
    player = villager(zone, items: [{@humanoid_skull, 5}])
    _ = BezgelorDb.WriteBehind.open_session(player.id)
    assert held(player, @humanoid_skull) == 5
    import Ecto.Query, only: [from: 2]

    row =
      from(i in BezgelorDb.Schema.InventoryItem,
        where: i.character_id == ^player.id and i.item_id == @humanoid_skull
      )

    {1, _} = BezgelorDb.Repo.update_all(row, set: [quantity: 9])
    [%{entity: %{guid: pike}} | _] = pikes(zone)
    place(zone, player, pike)
    assert eventually(fn -> placed(zone) == 1 end, 3_000)
    assert BezgelorDb.Repo.one!(row).quantity == 9
  end

  test "without a skull nothing is placed", %{zone: zone} do
    player = villager(zone)
    [%{entity: %{guid: pike}} | _] = pikes(zone)
    place(zone, player, pike)
    assert placed(zone) == 0
    assert CreatureView.lasting_effects(pike(zone, pike)) == []
  end

  test "the trophy of The Bloodfeast is a skull too, shows its panel and leaves the pike in view",
       %{zone: zone} do
    player = villager(zone, items: [{@humanoid_skull, 1}])
    Instance.quest_command(zone, player.guid, {:add, @quest})
    [%{entity: %{guid: pike}} | _] = pikes(zone)
    _ = collect_packets(500)
    place(zone, player, pike)

    assert_action(zone, {:packet, _, %{text_id: 262_188, panel_type: 3, duration_ms: 10_000}})
    assert eventually(fn -> placed(zone) == 1 end, 3_000)
    assert held(player, @humanoid_skull) == 1
    {world, instance} = zone
    log = :sys.get_state(Instance.via_tuple(world, instance)).player_info[player.guid].quests
    assert log.quests[@quest].state == QuestLog.state(:achieved)

    # The next use of the same pike is the skull's.
    place(zone, player, pike)
    assert eventually(fn -> placed(zone) == 2 end, 3_000)
    assert held(player, @humanoid_skull) == 0
    refute_receive {:connection_message, {:hide_creature, ^pike}}, 300
  end

  test "the fortieth skull ends the event: the rite, then the buff and bare pikes", %{zone: zone} do
    player = villager(zone, items: [{@humanoid_skull, 5}])
    [%{entity: %{guid: pike}}, %{entity: %{guid: second}} | _] = pikes(zone)
    CreatureViewers.add(pike, player.conn)
    for _ <- 1..3, do: place(zone, player, pike)
    Instance.activity(zone, {:advance, @event, @objective, 36})
    hold_timers(zone, script(zone, @script).id)
    Events.subscribe([:public_event_finished])
    place(zone, player, pike)

    assert eventually(fn -> public_events(zone)[@event].status == :success end, 3_000)
    # (the event pays nothing at its end)
    refute_receive {:event, :public_event_finished, %{public_event_id: @event}}, 300

    assert_action(zone, {:timer, :rite, 2_500})
    assert_action(zone, {:award, _, 346})
    assert Enum.all?(pikes(zone), & &1.unit_in_use)

    # Nobody places a skull while the rite is held.
    place(zone, player, second)
    assert held(player, @humanoid_skull) == 1

    trigger(zone, @script, :on_timer, [:rite, nil])
    assert_action(zone, {:keep_stand_state, {:creature_id, 10_042}, 4})
    assert_action(zone, {:packet, :players, %ServerScheduledEvent{event_id: 37, ended: false}})

    # Who comes to the map while the rite lasts is told of it; the Bloodfire Altar is in the village.
    guest = guest(zone, @altar)
    assert_action(zone, {:packet, ^guest, %ServerScheduledEvent{event_id: 37, ended: false}})

    # Who leaves the map under the red sky is told that it is over, or it would follow them.
    leaver = guest(zone, @altar)
    {:ok, _} = Instance.leave(zone, leaver)
    assert_action(zone, {:packet, ^leaver, %ServerScheduledEvent{event_id: 37, ended: true}})

    trigger(zone, @script, :on_timer, [:spire_clears, nil])
    assert_action(zone, {:keep_stand_state, {:creature_id, 10_042}, 3})
    trigger(zone, @script, :on_timer, [:sky_clears, nil])
    assert_action(zone, {:packet, :players, %ServerScheduledEvent{event_id: 37, ended: true}})
    late = guest(zone, 1_530)
    assert_action(zone, {:packet, ^late, %ServerScheduledEvent{event_id: 37, ended: true}})

    _ = collect_packets(300)
    trigger(zone, @script, :on_timer, [:again, nil])
    for guid <- [player.guid, guest], do: assert_action(zone, {:apply_aura, ^guid, 8_310})
    refute Enum.any?(actions(zone), &(elem(&1, 1) == {:apply_aura, late, 8_310}))

    assert :server_spell_visual_effect_remove_list in for(
             {op, _} <- packets_so_far(zone, player.guid),
             do: op
           )

    assert Enum.all?(
             pikes(zone),
             &(not &1.unit_in_use and CreatureView.lasting_effects(&1) == [])
           )

    # The event is back (26 s after its end), and a pike takes a skull again.
    assert eventually(fn -> public_events(zone)[@event].status == :active end, 40_000)
    place(zone, player, pike)
    assert eventually(fn -> placed(zone) == 1 end, 3_000)
    assert script_errors(zone) == []
  end

  defp guest(zone, world_zone) do
    {_account, character} =
      account_with_character(%{
        world_id: 22,
        world_zone_id: world_zone,
        faction_id: 166,
        race: 12
      })

    guid =
      enter(zone, connection(),
        id: character.id,
        position: @spire,
        character: [world_zone_id: world_zone, faction_id: 166, race: 12, name: character.name]
      )

    Instance.zone_entered(zone, guid, world_zone)
    guid
  end
end
