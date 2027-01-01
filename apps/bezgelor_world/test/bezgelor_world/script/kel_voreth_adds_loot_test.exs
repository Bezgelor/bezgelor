defmodule BezgelorWorld.Script.KelVorethAddsLootTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, _ctx),
    do: [{:spawn, creature_id, position, tag: :loose, level: 25, faction: 691}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.KelVorethAddsLootTest do
  @moduledoc """
  Slavemaster Drokk's adds come out of the dungeon's map script, and a map script's spawns drop loot, so each
  construct a player killed left something to loot in the middle of the fight (GitHub #3161). An add drops nothing
  (`Zone.Loot`); the archived pages of both constructs list no drop. The real dungeon script in a real zone, a real
  kill, and the same creature outside his fight to show that it has loot to drop.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.KelVorethAddsLootTest.Spawner
  alias BezgelorWorld.Scripts.RuinsOfKelVoreth, as: Dungeon

  @drokk 32_536
  @drokk_at {596.0, -882.83, 960.0}
  @construct 35_424
  @bombshell 35_538
  @enslavement 35_418
  @floor {596.0, -882.83, 930.0}
  @sturdy 100_000_000

  setup do
    zone =
      start_zone(
        scripts: [
          {:map, :all, Spawner, nil},
          {:map, :all, Dungeon, nil},
          {:public_event, [161], Dungeon.Event, nil}
        ],
        instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[161] end, 3_000)
    player = enter(zone, connection(), position: @floor, health: @sturdy, character: [level: 25])
    {:ok, zone: zone, player: player}
  end

  defp drops({world, instance}, guid) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    Enum.filter(Instance.loot_list(pid).drops, &(&1.owner == guid))
  end

  # The first living unit of a creature in the room, waited for
  defp out(zone, creature_id) do
    living = fn ->
      zone |> creatures_of(creature_id, @floor, 200.0) |> Enum.find(&(&1.entity.health > 0))
    end

    unit = eventually(living, 3_000)
    assert unit, "no #{creature_id}: #{inspect(script_errors(zone), limit: 3)}"
    unit.entity.guid
  end

  defp kill(zone, player, creature_id) do
    guid = out(zone, creature_id)
    assert {:ok, :killed, _} = damage(zone, guid, player, @sturdy)
    drops(zone, guid)
  end

  # The same creature, put there by a map script that says nothing about its loot
  defp kill_loose(zone, player, creature_id) do
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, @floor}})
    kill(zone, player, creature_id)
  end

  test "a Destructo Construct called out of Drokk's gate drops nothing", ctx do
    %{zone: zone, player: player} = ctx
    assert kill_loose(zone, player, @construct) != [], "the same unit outside his fight drops"

    Instance.scripts(zone, {:signal_maps, :spawn, {@drokk, @drokk_at}})
    out(zone, @drokk)
    Instance.scripts(zone, {:signal_maps, "drokk_away", %{"boss" => "constructs"}})
    trigger(zone, "RuinsOfKelVoreth", :on_timer, [{:drokk_gone, "constructs"}, nil])
    # (the stage's own timer brings the first one out)
    assert kill(zone, player, @construct) == []
  end

  test "neither does a Bombshell Construct", %{zone: zone, player: player} do
    assert kill_loose(zone, player, @bombshell) != [], "the same unit outside his fight drops"
    Instance.scripts(zone, {:signal_maps, "drokk_bombs", %{}})
    assert kill(zone, player, @bombshell) == []
  end

  test "neither does an Enslavement Unit", %{zone: zone, player: player} do
    assert kill_loose(zone, player, @enslavement) != [], "the same unit outside his fight drops"
    Instance.scripts(zone, {:signal_maps, "drokk_enslave", %{}})
    assert kill(zone, player, @enslavement) == []
  end
end
