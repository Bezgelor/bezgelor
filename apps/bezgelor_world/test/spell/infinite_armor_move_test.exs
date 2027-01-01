defmodule BezgelorWorld.Spell.InfiniteArmorMoveTest do
  @moduledoc """
  GitHub #3755: a creature with infinite interrupt armor, such as the Holo-Targets of Thayd and Illium, is not moved by
  a pull or push, also by one that comes without a crowd-control state: Portable Black Hole's Large Pull (88035).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @moduletag timeout: 60_000

  @pos {1_000.0, 10.0, 1_000.0}
  @black_hole 88_033
  # T-2 Group Holo-Target.
  @holo_target 65_806

  defp position(zone, guid), do: creature(zone, guid).entity.position

  # A creature that stands still and does not fight, `metres` in front of the player.
  defp standing(zone, world, metres, stats \\ []) do
    guid = spawn_creature(world, ahead(@pos, 0.0, metres), level: 50, health: 50_000_000)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> Map.merge(%{auto_attack: false, script_flags: %{stationary: true}})
        |> put_in([:spawn_def, :stat_overrides], stats)
      end)

    guid
  end

  test "the Holo-Target of Thayd stands with infinite interrupt armor" do
    {:ok, zone} = Store.get_creature_spawns(51)
    spawn_def = Enum.find(zone.creature_spawns, &(&1.creature_id == @holo_target))
    {1, cs} = Creatures.load_spawns(Creatures.new(51), spawns: [spawn_def])
    [target] = Map.values(cs.creatures)
    assert Unit.from_creature(target).interrupt_armor == -1
  end

  test "Portable Black Hole pulls a foe in, and leaves one with infinite interrupt armor where it stands" do
    {zone, world} = start_zone()
    player = enter_player(zone, 3_755, class: 2, level: 50, position: @pos, health: 1_000_000)
    center = standing(zone, world, 10.0)
    foe = standing(zone, world, -5.0)
    held = standing(zone, world, -4.0, [%{stat_id: 21, value: -1.0}])
    places = Map.new([foe, held], &{&1, position(zone, &1)})

    cast(zone, player, {:spell4, @black_hole}, center)
    # One cast takes its foes at once: the other would have moved with this one.
    eventually(fn -> position(zone, foe) != places[foe] end, 5_000, "the foe was not pulled")
    assert position(zone, held) == places[held]
  end
end
