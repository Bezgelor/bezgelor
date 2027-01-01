defmodule BezgelorWorld.Scripts.NooksWarmBrewTest do
  @moduledoc """
  Nooks' Warm Brew (Creature2 51019, Northern Wilds): drinking it did nothing. Once "Wreckage
  Refuge" (8961) is completed, drinking it now gives "Feeling Warm" (Spell4 50277)
  (`BezgelorWorld.Scripts.NooksWarmBrew`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.NooksWarmBrew

  @brew 51_019
  @brew_at {4205.607, -746.8351, -5591.334}
  @beside {4208.0, -746.8, -5591.3}
  @wreckage_refuge 8961

  setup do
    id = 73_100 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 426,
        instance_id: 855_000 + System.unique_integer([:positive]),
        scripts: [{:creature, [@brew], NooksWarmBrew, nil}]
      )

    [brew] = creatures_of(zone, @brew, @brew_at, 1.0)
    {:ok, id: id, zone: zone, brew: brew.entity.guid}
  end

  test "drinking the brew after Wreckage Refuge gives Feeling Warm", %{
    id: id,
    zone: zone,
    brew: brew
  } do
    guid =
      enter(zone, connection(), id: id, position: @beside, character: [level: 3, faction_id: 167])

    {:ok, _} = Instance.quest_command(zone, guid, {:add, @wreckage_refuge})
    {:ok, _} = Instance.quest_command(zone, guid, {:finish, @wreckage_refuge})
    collect_packets(200)

    Instance.activate_unit(zone, guid, brew)
    # The activate spell's 2 s cast, then the buff.
    assert_action(zone, {:apply_aura, ^guid, 50_277}, 5_000)
    _ = await_spell_start(NooksWarmBrew.buff())
  end

  test "without Wreckage Refuge completed, the brew gives nothing", %{
    id: id,
    zone: zone,
    brew: brew
  } do
    guid =
      enter(zone, connection(), id: id, position: @beside, character: [level: 3, faction_id: 167])

    collect_packets(200)

    Instance.activate_unit(zone, guid, brew)
    # Past the activate spell's 2 s cast.
    refute Enum.any?(collect_packets_for(3_000), &match?({:server_spell_go, _}, &1))
    refute Enum.any?(actions(zone), &match?({_, {:apply_aura, _, 50_277}}, &1))
  end
end
