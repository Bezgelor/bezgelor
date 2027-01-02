defmodule BezgelorWorld.BloodRitualPikesTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: 1}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.BloodRitualPikesTest do
  @moduledoc """
  Bloodfire Blood Ritual (PublicEvent 96, Deradune, Bloodfire Village; issue 1052): its one
  objective, "Place Skulls on Pikes" (PublicEventObjective 232, ActivateTargetGroup 2328, count
  40), counts activations of the Bloodfeast Head Pikes (Creature2 9993 and 10041, activate spell
  1817). The server side of the objective: a use of a pike advances the event.

  The client offers a pike only while its Creature2 `prerequisiteIdAnimState` (2281) holds: the
  player carries an Animal Skull (item 6167) or a Humanoid Skull (6200), or holds The Bloodfeast
  (quest 3320) Accepted. What drops the skulls is tested in `test/quest/creature_item_drops_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}

  @pike 9_993
  @other_pike 10_041
  @objective 232
  @bloodfeast 3_320

  defp zone(events),
    do:
      start_zone(
        public_events: events,
        scripts: [{:map, :all, BezgelorWorld.BloodRitualPikesTest.Spawner, nil}]
      )

  defp spawn_pike(zone, position) do
    before = creatures_of(zone, @pike, position, 5.0) |> Enum.map(& &1.entity.guid)
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {@pike, position}])

    [guid] =
      eventually(
        fn ->
          (creatures_of(zone, @pike, position, 5.0) |> Enum.map(& &1.entity.guid)) -- before
        end,
        2_000
      )

    guid
  end

  test "placing skulls on the pikes advances Place Skulls on Pikes" do
    d = Definitions.get(96)
    assert d, "event 96 has a definition"
    zone = zone([d])
    {ax, ay, az} = d.anchor

    pikes = for i <- 0..2, do: spawn_pike(zone, {ax + i * 2.0, ay, az + 1.0})
    player = enter(zone, connection(), position: {ax + 2.0, ay, az}, health: 100_000_000)

    await_packet(:server_public_event_start, 4_000)
    assert %{96 => %{status: :active, objectives: %{@objective => 0}}} = public_events(zone)

    for pike <- pikes do
      Instance.activate_unit(zone, player, pike, :cast)
      Process.sleep(1_200)
    end

    assert eventually(
             fn -> match?(%{96 => %{objectives: %{@objective => 3}}}, public_events(zone)) end,
             3_000
           ),
           "three pikes used, three skulls placed: #{inspect(public_events(zone)[96][:objectives])}"
  end

  test "four players who use Bloodfire Village's ten pikes finish the ritual and are paid" do
    d = Definitions.get(96)
    zone = start_zone(world_id: 22, instance_id: 839_600 + System.unique_integer([:positive]))

    players =
      for i <- 1..4 do
        enter(zone, connection(),
          id: 9_139_610 + i,
          position: d.anchor,
          health: 1_000_000,
          character: [faction_id: 166, level: 8, world_zone_id: 484]
        )
      end

    assert eventually(
             fn -> match?(%{96 => %{status: :active, members: 4}}, public_events(zone)) end,
             10_000
           )

    pikes =
      for id <- [@pike, @other_pike], c <- creatures_of(zone, id, d.anchor, 40.0), do: c.entity

    assert length(pikes) == 10

    # Each pike is one for each player: 4 times 10.
    for {pike, i} <- Enum.with_index(pikes), {player, j} <- Enum.with_index(players) do
      :ok = Instance.update_entity_position(zone, player, pike.position)
      n = i * 4 + j + 1

      assert place_skull(zone, player, pike.guid, n, 10),
             "skull #{n} did not count: #{inspect(public_events(zone)[96])}"
    end

    assert %{96 => %{status: :success}} = public_events(zone)
    for _ <- players, do: await_packet(:server_experience_gained, 10_000)
    assert script_errors(zone) == []
  end

  test "a pike pressed for The Bloodfeast counts for the quest and for the ritual" do
    d = Definitions.get(96)
    id = 9_139_620
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{id: @bloodfeast, state: 1, flags: 0, objectives: [0], reset: nil})

    zone = start_zone(world_id: 22, instance_id: 839_800 + System.unique_integer([:positive]))

    player =
      enter(zone, connection(),
        id: id,
        position: d.anchor,
        health: 1_000_000,
        character: [faction_id: 166, level: 8, world_zone_id: 484]
      )

    assert eventually(
             fn -> match?(%{96 => %{status: :active, members: 1}}, public_events(zone)) end,
             10_000
           )

    assert trophy_placed(zone, player) == 0

    [pike | _] = creatures_of(zone, @pike, d.anchor, 40.0)
    :ok = Instance.update_entity_position(zone, player, pike.entity.position)

    assert place_skull(zone, player, pike.entity.guid, 1, 10),
           "the trophy did not count for the ritual (quest: #{trophy_placed(zone, player)} of 1): " <>
             inspect(public_events(zone)[96])

    assert trophy_placed(zone, player) == 1
    assert script_errors(zone) == []
  end

  # "Place the trophy skull on a pike" (QuestObjective 4319), as the zone keeps it.
  defp trophy_placed({world_id, instance_id}, player) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
    QuestLog.objective_progress(state.player_info[player].quests, @bloodfeast, 0)
  end

  # Pressed again when the press did not take (a use has a cooldown); a pike counts once for a player.
  defp place_skull(_zone, _player, _pike, _n, 0), do: false

  defp place_skull(zone, player, pike, n, tries) do
    Instance.activate_unit(zone, player, pike, :cast)

    eventually(fn -> placed?(public_events(zone)[96], n) end, 1_500) ||
      place_skull(zone, player, pike, n, tries - 1)
  end

  defp placed?(%{status: :success}, 40), do: true
  defp placed?(%{objectives: %{@objective => n}}, n), do: true
  defp placed?(_event, _n), do: false
end
