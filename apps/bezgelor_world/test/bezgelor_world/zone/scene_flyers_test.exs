defmodule BezgelorWorld.Zone.SceneFlyersTest do
  @moduledoc """
  The Ultraform Reapers (58265, 58281) and the Ultraform Swooper (62825) that fly over Grimvault and
  Blighthaven (GitHub #2722, report 3268): the client refuses them as targets (Creature2 flags bit 0), but an area attack hit
  them. They are not attackable now (`BezgelorWorld.Zone.SceneProps.flyers/0`), and no quest or challenge needs them.
  Nor do they notice a player any more: a flyer's range is measured along the ground, so a Swooper high above attacked
  whoever stood under its round (GitHub #1467, report 1378). The Aloft Broadwing over Wilderrun (58290) and the
  Dominion Warblimps over Whitevale (34612) have the same flags and fly too.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, SceneProps}

  @flyers [58_265, 58_281, 62_825]
  @isigrol 1061
  # {creature, world, spawns}: the two of flavor.
  @flavor [{58_290, 22, 1}, {34_612, 51, 3}]

  # KillCreature 2, KillTargetGroup 8, KillTargetGroups 16, VirtualCollect 32, KillCreature2 46.
  @one_creature [2, 46]
  @a_group [8, 16]
  @collect 32

  setup_all do
    {:ok, zone} = Store.get_creature_spawns(@isigrol)
    {:ok, spawns: zone.creature_spawns}
  end

  defp spawned(spawn_def, world \\ @isigrol) do
    {1, cs} = Creatures.load_spawns(Creatures.new(world), spawns: [spawn_def])
    [c] = Map.values(cs.creatures)
    c
  end

  test "none of them can be attacked, and none attacks", %{spawns: spawns} do
    assert SceneProps.flyers() == @flyers ++ Enum.map(@flavor, &elem(&1, 0))

    for id <- @flyers do
      own = Enum.filter(spawns, &(&1.creature_id == id))
      assert length(own) >= 12

      # They fly: each has its round, and keeps it.
      for spawn <- own, do: assert(spawn.patrol_path_id)

      c = own |> hd() |> spawned()
      refute Unit.attackable?(Unit.from_creature(c)), "#{id}"

      player = %{
        alive?: true,
        position: c.entity.position,
        hit_radius: 0.5,
        level: 45,
        faction: 167
      }

      # With the player right at it: the same creature without the mark starts the fight.
      unmarked = %{c | spawn_def: Map.delete(c.spawn_def, :scene_prop)}

      assert CreatureCombat.aggro_target(unmarked, %{1 => player}, c.entity.position) == 1,
             "#{id}"

      assert CreatureCombat.aggro_target(c, %{1 => player}, c.entity.position) == nil, "#{id}"
    end
  end

  test "nor can the two of flavor be attacked, which no step and no challenge names" do
    for {id, world, n} <- @flavor do
      {:ok, zone} = Store.get_creature_spawns(world)
      own = Enum.filter(zone.creature_spawns, &(&1.creature_id == id))
      assert length(own) == n
      for spawn <- own, do: assert(spawn.patrol_path_id)

      c = own |> hd() |> spawned(world)
      unmarked = %{c | spawn_def: Map.delete(c.spawn_def, :scene_prop)}
      assert Unit.attackable?(Unit.from_creature(unmarked)), "#{id}"
      refute Unit.attackable?(Unit.from_creature(c)), "#{id}"
      assert BezgelorWorld.Quest.Relations.target_groups(id) == []
      refute Enum.any?(Store.list(:quest_objectives), &(id in targets(&1)))
    end
  end

  test "another Ultraform creature of the same steps still fights", %{spawns: spawns} do
    for id <- [58_278, 58_254] do
      c = spawns |> Enum.find(&(&1.creature_id == id)) |> spawned()
      assert Unit.attackable?(Unit.from_creature(c)), "#{id}"
    end
  end

  test "every step and challenge that names one has enough others that fight", %{spawns: spawns} do
    placed = Enum.frequencies_by(spawns, & &1.creature_id)

    steps =
      for o <- Store.list(:quest_objectives),
          targets = targets(o),
          Enum.any?(@flyers, &(&1 in targets)),
          do: {o.id, max(o.count, 1), targets}

    assert length(steps) >= 13

    {:ok, %{target: group}} = Store.get(:challenges, 656)
    challenge = {:challenge, 50, Paths.target_group_creatures(group)}

    for {id, count, targets} <- [challenge | steps] do
      others =
        for t <- Enum.uniq(targets) -- @flyers, reduce: 0, do: (n -> n + Map.get(placed, t, 0))

      assert others >= count, "#{inspect(id)}: #{others} others for a count of #{count}"
    end
  end

  defp targets(%{type: type, data: data}) when type in @one_creature, do: [data]

  defp targets(%{type: type, data: data} = o) when type in @a_group,
    do:
      Paths.target_group_creatures(data) ++
        Paths.target_group_creatures(Map.get(o, :targetGroupIdRewardPane) || 0)

  # (a VirtualCollect's data is the thing collected, its TargetGroup who has it)
  defp targets(%{type: @collect} = o),
    do: Paths.target_group_creatures(Map.get(o, :targetGroupIdRewardPane) || 0)

  defp targets(_objective), do: []
end
