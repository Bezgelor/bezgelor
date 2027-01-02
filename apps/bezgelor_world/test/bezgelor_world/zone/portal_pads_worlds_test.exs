defmodule BezgelorWorld.Zone.PortalPadsWorldsTest do
  @moduledoc """
  Every walk-in portal (`BezgelorWorld.Zone.PortalPads`) of the designed-spawn worlds, of both
  factions, over the data: each world is loaded as a zone, and each pad it indexes must lead
  somewhere a portal can take a player, at the portal's own minimum level, and must be used by
  a player who steps onto it.

  The day-one runs of 2026-10-22 (bot revision 5) stepped onto the Combat Training Room
  teleporters of both factions (71123 and 71124 in Algoroc, 71103 in Deradune) and none took
  them anywhere: the characters had reached level 6 in that world, and the portal was checked
  against their level at world entry (`BezgelorProtocol.Connection` `{:level_changed, level}`
  now keeps it). This test holds the rule for every pad, so that a pad missing from a world, one
  that fires for its neighbour, or one whose destination has no arrival is caught here.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.CombatTrainingRoom
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.{Creatures, InstanceSupervisor, PortalPads}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  # The Combat Training Room's teleporters: Exile Healing and Tanking (Algoroc, Celestion),
  # Dominion Healing and Tanking (Deradune, Ellevar).
  @training [71_123, 71_124, 71_122, 71_103]
  @training_room 3406

  setup_all do
    worlds = covered_worlds()

    pads =
      for world <- worlds, into: %{} do
        instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)

        {:ok, pid} =
          InstanceSupervisor.start_instance(world, instance_id, %{
            id: world,
            name: "world #{world}"
          })

        # The spawns (and the pads) are indexed in handle_continue, before any call is served.
        state = :sys.get_state(pid, 60_000)

        training =
          for c <- Creatures.list(state.zone_creatures),
              c.entity.creature_id in @training,
              do: {c.entity.creature_id, c.entity.guid}

        {world, %{zone: {world, instance_id}, pads: state.portal_pads, training: training}}
      end

    on_exit(fn ->
      for {world, %{zone: {_, id}}} <- pads, do: InstanceSupervisor.stop_instance(world, id)
    end)

    {:ok, worlds: worlds, pads: pads}
  end

  # The worlds the designed spawns cover (designed_spawns.json `worlds`), the Exile and
  # Dominion starting worlds and continents among them. The file's `max_level` is not matched:
  # it rises as the generator covers more quests, and every covered world's pads are held to
  # this rule.
  defp covered_worlds do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/designed_spawns.json")
    %{"worlds" => worlds} = path |> File.read!() |> Jason.decode!()
    # The starting worlds and both continents: a shorter list would check nothing.
    for world <- [22, 51, 870], do: true = world in worlds
    worlds
  end

  test "every spawn of a training teleporter in the covered worlds is a walk-in pad", %{
    pads: pads
  } do
    spawned =
      for {world, %{training: list}} <- pads,
          {creature_id, guid} <- list,
          do: {world, creature_id, guid}

    indexed =
      for {world, %{pads: list}} <- pads,
          pad <- list,
          into: MapSet.new(),
          do: {world, pad.creature_id, pad.guid}

    for spawn <- spawned,
        do: assert(MapSet.member?(indexed, spawn), "#{inspect(spawn)} is not a pad")

    # Both factions' teleporters, in both of each faction's zones (Algoroc and Celestion,
    # Deradune and Ellevar): two spawns of each, of the world data or (71103) the designed spawns.
    for creature_id <- @training do
      worlds = for {world, ^creature_id, _guid} <- spawned, do: world
      assert length(worlds) == 2, "#{creature_id}: #{length(worlds)} spawns, expected 2"
    end
  end

  test "every walk-in pad of the covered worlds leads into another world, with an arrival, at its minimum level",
       %{pads: pads} do
    all = for {world, %{pads: list}} <- pads, pad <- list, do: {world, pad}
    assert all != []

    # (A pad between two places of the open world, Morek Throg's Lair In and Out, is `walk_in` in
    # transport_ships.json: it travels within its world.)
    {within, all} =
      Enum.split_with(all, fn {_world, pad} ->
        BezgelorWorld.TransportShips.walk_in(pad.creature_id)
      end)

    # (The way out is a pad at each of the lair's two portals: morek_lair_out_test.exs.)
    assert Enum.sort(for {_world, pad} <- within, do: pad.creature_id) == [14_032, 17_855, 17_855]

    # (Doors the client offers no press for travel by their exit entry: walk_in_doors_test.exs.)
    {doors, all} =
      Enum.split_with(all, fn {_world, pad} -> PortalPads.walk_in_door?(pad.creature_id) end)

    for {_world, pad} <- doors do
      assert %{quest: nil, to: %{position: {_, _, _}}} =
               BezgelorWorld.ObjectiveTeleports.exit_unit(pad.creature_id, nil)
    end

    # (And one quest's door without a press, the Harmonious Portal of 9068, by its entry for that quest:
    # harmonious_portal_test.exs.)
    {quest_doors, all} =
      Enum.split_with(all, fn {_world, pad} -> PortalPads.walk_in_quest_door?(pad.creature_id) end)

    assert [{1061, 59_643}] = for({world, pad} <- quest_doors, do: {world, pad.creature_id})

    assert %{quest: 9068, to: %{position: {_, _, _}}} =
             BezgelorWorld.ObjectiveTeleports.exit_unit(
               59_643,
               BezgelorWorld.Quest.QuestLog.new([%{id: 9068, state: 1, objectives: [0, 0, 0]}])
             )

    for {world, pad} <- within do
      assert {:ok, %{direction: :travel, to: %{world_id: ^world}}} =
               Instances.portal(pad.creature_id)
    end

    # (The entrance of an instance the server does not have refuses with a line and leads nowhere. Riot in the
    # Void's in Illium is the only one: unbuilt_entrance_test.exs.)
    {unbuilt, all} =
      Enum.split_with(all, fn {_world, pad} ->
        match?({:ok, %{direction: :unbuilt}}, Instances.portal(pad.creature_id))
      end)

    assert [{22, 53_446}] = for({world, pad} <- unbuilt, do: {world, pad.creature_id})

    for {world, pad} <- all do
      where = "#{pad.creature_id} (unit #{pad.guid}) in world #{world}"
      assert {:ok, %{direction: :enter} = portal} = Instances.portal(pad.creature_id), where
      assert portal.world_id != world, where
      assert Rules.instanced?(portal.world_id), where

      # A character at the portal's minimum level is let through (the level checked is the
      # character's level now, not at its world entry).
      {min, _max} = portal.levels || {0, 0}
      assert Rules.level_ok?(portal.levels, max(min, 1)), where

      # The arrival the teleport takes (Instances.destination: the start for this portal).
      doc = BezgelorData.Instances.for_world(portal.world_id)
      assert %{position: {_, _, _}} = BezgelorData.Instances.start(doc, pad.creature_id), where

      if pad.creature_id in @training do
        assert portal.world_id == @training_room, where
        assert portal[:dialog] == false, "#{where} opens a game mode dialog"

        assert %{"for_portal" => _} =
                 Enum.find(doc["entrances"], &(&1["for_portal"] == pad.creature_id)),
               where
      end
    end
  end

  test "stepping onto each walk-in pad of the covered worlds uses that pad, and walking beside it does not",
       %{pads: pads} do
    # The Support Training quests taken, so the pads they show (71103: Creature2
    # prerequisiteIdVisibility 38061, 10037 or 10069) are in view.
    {_account, %{id: character_id}} =
      account_with_character(%{race: 1, faction_id: 167, level: 15})

    MemoryStore.reset(character_id)
    on_exit(fn -> MemoryStore.reset(character_id) end)

    # And 9960 done: the Augmentor's Teleporter of the Defile (70314) is lit only after it
    # (Creature2 prerequisiteIdPriority00 37335, 9960 completed; PortalPads.lit_rule/1).
    # And 3930 accepted: Morek Throg's Lair In (14032) shows only then (visibility prerequisite 7976).
    # And 6734 accepted: the Q6734 Outside Teleporter (59571) into the Tideborn tower is lit only then
    # (Creature2 prerequisiteIdPriority00 13048, 6734 not unknown).
    # And 9068 accepted: the Harmonious Portal (59643) is there, and moves a player, only then.
    # And 6882 with its panel used: the Exit Teleporter (33884) of the Recombination Chamber is lit only then
    # (Creature2 prerequisiteIdPriority00 12104, objective 2 of 6882 done).
    # And 7760 at its last step: the pad of the Strange Glade (40754) is lit only from then on
    # (Creature2 prerequisiteIdPriority00 28898; gatekeeper_pad_test.exs).
    # And 9501 and 9502 accepted: the teleporters of The Arkship Heist (62122 in the Enigma Chamber, 62121 in the
    # Secret Ops Center) are lit only then (Creature2 prerequisiteIdPriority00 30429; arkship_heist_test.exs). They are the
    # third step of a Genesis Key's imbuement, in the log only while that key is worn: 42222 for 9501, 42223 for 9502.
    for {key, slot} <- [{42_222, 9}, {42_223, 10}] do
      BezgelorDb.Repo.insert!(%BezgelorDb.Schema.InventoryItem{
        character_id: character_id,
        item_id: key,
        container_type: :equipped,
        slot: slot,
        imbuement_progress: 2
      })
    end

    BezgelorDb.WornCache.invalidate(character_id)

    # And 8993 defended to the end: the pad down into Exo-Lab Z42 (54200) is lit only from then on (Creature2
    # prerequisiteIdPriority00 24166, its fifth objective done; exo_lab_z42_pads_test.exs).
    # And 9003 defended to the end: the pad down into Exo-Lab Y23 (54201) is lit only from then on (Creature2
    # prerequisiteIdPriority00 24167, its fifth objective done; exo_lab_y23_pads_test.exs).
    seeds =
      for(
        quest_id <- CombatTrainingRoom.quests(),
        do: %{id: quest_id, state: 1, objectives: [0, 0, 0, 0]}
      ) ++
        [%{id: 9960, state: 3, objectives: [1, 1]}] ++
        [%{id: 3930, state: 1, objectives: [0, 0, 0, 0]}] ++
        [%{id: 6734, state: 1, objectives: [1, 0]}] ++
        [%{id: 6882, state: 1, objectives: [1, 1, 1, 0]}] ++
        [%{id: 9068, state: 1, objectives: [1, 0, 0]}] ++
        [%{id: 7760, state: 1, objectives: [1, 1, 4, 0]}] ++
        [%{id: 9003, state: 1, objectives: [1, 1, 5, 1, 1, 0]}] ++
        [%{id: 8993, state: 1, objectives: [1, 1, 5, 1, 1, 0]}] ++
        for(quest_id <- [9501, 9502], do: %{id: quest_id, state: 1, objectives: [0, 0, 0]})

    for quest <- seeds,
        do: MemoryStore.save_quest(character_id, Map.merge(quest, %{flags: 2, reset: nil}))

    log = BezgelorWorld.Quest.QuestLog.new(seeds)

    for {world, %{zone: zone, pads: list}} <- pads, list != [] do
      guid = enter(zone, approach(hd(list), list), character_id)

      for pad <- list do
        where = "#{pad.creature_id} (unit #{pad.guid}) in world #{world}"

        assert PortalPads.lit?(pad.lit, log),
               "#{where} is dim for the seeded quests: seed the quest its look names"

        beside = approach(pad, list)

        # Beside it (outside the trigger and its re-arm margin, clear of the others), walking
        # about: the zone sees a move only when the position changes, and its first sight of the
        # player arms the pads it is outside of.
        {bx, by, bz} = beside

        # From 100 m above: a step that long is never a crossing. (The pads come in map order, and the walk
        # from 71123 to the point beside 71124 goes 0.1 m from 71124's centre.)
        Instance.player_moved(zone, guid, {bx, by + 100.0, bz}, nil)
        Instance.player_moved(zone, guid, beside, nil)
        Instance.player_moved(zone, guid, {bx, by + 0.25, bz}, nil)
        refute_receive {:use_portal, _}, 100, where

        # Onto it: this pad, not a neighbour.
        Instance.player_moved(zone, guid, pad.position, nil)

        if PortalPads.walk_in_quest_door?(pad.creature_id) do
          # A quest's door makes its own move, with no press to run.
          assert_receive {:teleport_to, %{source: :objective}}, 2_000, where
        else
          assert_receive {:use_portal, unit}, 2_000, where
          assert unit == pad.guid, "#{where}: stepping onto it used unit #{unit}"
        end

        refute_receive {:use_portal, _}, 100, where
      end

      {:ok, _} = Instance.leave(zone, guid)
    end
  end

  # A point 6 units from `pad`, clear of every pad's trigger and re-arm sphere; further off for a pad
  # that is one of a row of wide triggers (the Ruins of Kel Voreth, 33528).
  defp approach(pad, pads) do
    {x, y, z} = pad.position

    directions = [
      {6.0, 0.0},
      {-6.0, 0.0},
      {0.0, 6.0},
      {0.0, -6.0},
      {4.3, 4.3},
      {-4.3, 4.3},
      {4.3, -4.3},
      {-4.3, -4.3}
    ]

    for(times <- [1, 2, 3], {dx, dz} <- directions, do: {x + times * dx, y, z + times * dz})
    |> Enum.find(fn point ->
      Enum.all?(pads, &(distance(&1.position, point) > &1.radius + Teleporters.rearm_margin()))
    end) ||
      flunk("no clear approach to #{pad.creature_id} at #{inspect(pad.position)}")
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))

  # The test process is the player's connection: it receives `{:use_portal, unit}`.
  defp enter(zone, position, character_id) do
    player = %Entity{
      guid: EntityId.player(character_id),
      type: :player,
      name: "Pathfinder",
      level: 15,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 2000,
      max_health: 2000
    }

    character = %{
      id: character_id,
      class: 3,
      race: 1,
      level: 15,
      total_xp: 60_000,
      faction_id: 167,
      name: "Pathfinder"
    }

    :ok = Instance.enter(zone, player, character, self())
    EntityId.player(character_id)
  end
end
