defmodule BezgelorWorld.Combat.RallyNoticeTest do
  @moduledoc """
  A creature notices a player by the level they play at (GitHub #3808). A normal expedition or a dungeon from the
  Group Finder scales a level 50 player down to its own level (`BezgelorWorld.LevelScaling`), and its creatures went on
  reading level 50: four levels above them nobody is noticed (`CreatureCombat.level_factor/2`), so they all stood still
  until they were hit.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase,
    only: [enter_player: 3, ahead: 3, zone_state: 1, eventually: 3]

  alias BezgelorCore.AI
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # Stormtalon's Lair: a level 20 dungeon (normal_creature_level 20).
  @stormtalon 382
  # Far from the dungeon's own spawns.
  @pos {-3000.0, 0.0, -3000.0}
  # A Famished Boreal Snowstalker, set to level 20.
  @snowstalker 11_441
  # Within the 12 m a creature notices an equal from.
  @metres 9.0

  test "a level 50 player in a rallied run is noticed like one of the run's level" do
    zone = start_dungeon(41, true)
    player = enter_player(zone, 41, level: 50, position: @pos, health: 100_000, report: false)
    assert Instance.combat_players(zone_state(zone))[player].level == 20

    mob = spawn_mob(zone)
    eventually(fn -> fighting?(zone, mob) end, 8_000, "the creature did not notice the player")
  end

  test "a level 50 player who is not scaled is left alone by a creature of level 20" do
    zone = start_dungeon(42, false)
    player = enter_player(zone, 42, level: 50, position: @pos, health: 100_000, report: false)
    assert Instance.combat_players(zone_state(zone))[player].level == 50

    mob = spawn_mob(zone)
    Process.sleep(2_500)
    refute fighting?(zone, mob)
  end

  defp start_dungeon(instance_id, rally?) do
    instance = %{kind: :dungeon, owner: nil, difficulty: 0, rally: rally?, defeated: []}
    zone_data = %{id: @stormtalon, name: "Rally notice", instance: instance}
    {:ok, _} = InstanceSupervisor.start_instance(@stormtalon, instance_id, zone_data)
    on_exit(fn -> InstanceSupervisor.stop_instance(@stormtalon, instance_id) end)
    zone = {@stormtalon, instance_id}
    _ = Instance.info(zone)
    zone
  end

  defp spawn_mob(zone) do
    position = ahead(@pos, 0.0, @metres)
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity = %{
          c.entity
          | creature_id: @snowstalker,
            level: 20,
            health: 100_000,
            max_health: 100_000
        }

        %{c | entity: entity, ai: AI.new(position, wander_enabled: false)}
        |> Map.put(:spawn_position, position)
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 0, stat_overrides: []})
        |> Map.delete(:profile)
      end)

    guid
  end

  defp fighting?(zone, mob), do: AI.in_combat?(Instance.get_creature(zone, mob).ai)
end
