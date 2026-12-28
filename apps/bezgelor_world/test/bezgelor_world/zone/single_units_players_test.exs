defmodule BezgelorWorld.Zone.SingleUnitsPlayersTest do
  @moduledoc """
  One rare at a time (`Zone.SingleUnits`) for more than one hunter: with a single Blisterbane left of
  six, everyone who helped to kill it must be paid, strangers and a group alike. The real Farside, and
  "Beastly Threats" (7746: "kill 16", objective 14225), which counts it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase,
    only: [
      connection: 0,
      creatures_of: 4,
      damage: 4,
      enter: 3,
      eventually: 2,
      script_errors: 1,
      start_zone: 1
    ]

  alias BezgelorCore.EntityId
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @farside 1_421
  @blisterbane 50_630
  @quest 7746

  setup do
    zone =
      start_zone(world_id: @farside, instance_id: 860_000 + System.unique_integer([:positive]))

    %{zone: zone}
  end

  defp units(zone), do: creatures_of(zone, @blisterbane, {0.0, 0.0, 0.0}, 100_000.0)

  # A player with the quest, `metres` from the rare.
  defp hunter(zone, rare, prefix, metres) do
    account = create_account(prefix)
    character = create_character!(account.id, %{level: 29, world_id: @farside})
    on_exit(fn -> MemoryStore.reset(character.id) end)

    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: [0],
      reset: nil
    })

    {x, y, z} = rare.entity.position
    at = {x + metres, y, z}

    guid =
      enter(zone, connection(),
        id: character.id,
        position: at,
        health: 1_000_000,
        character: [level: 29, name: character.name]
      )

    %{id: character.id, guid: guid, name: character.name, at: at}
  end

  defp group!({world_id, instance_id}, [leader, member] = members) do
    for m <- members do
      Groups.player_online(m.id, %{
        name: m.name,
        faction: 167,
        race: 1,
        class: 1,
        sex: 0,
        level: 29,
        path: 0,
        guid: EntityId.player(m.id),
        connection: self(),
        world_id: world_id,
        world_zone_id: 0,
        instance_id: instance_id,
        position: m.at,
        health: 1_000_000,
        health_max: 1_000_000
      })
    end

    Groups.sync()
    Groups.request(:invite, [leader.id, member.name, System.monotonic_time(:millisecond)])
    Groups.sync()
    Groups.request(:invite_response, [member.id, Groups.group_id(leader.id), true])
    Groups.sync()

    on_exit(fn ->
      Groups.request(:leave, [leader.id, Groups.group_id(leader.id) || 0, true])
      Groups.sync()
      for m <- members, do: Groups.player_offline(m.id)
    end)

    assert Enum.sort(Groups.members(leader.id)) == Enum.sort(Enum.map(members, & &1.id))
  end

  defp progress(%{id: id}),
    do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> hd()

  test "two strangers and a group on the one Blisterbane: all who helped are paid, and it moves on",
       %{zone: {world_id, instance_id} = zone} do
    assert [rare] = units(zone)
    first = hunter(zone, rare, "rarefirst", 3.0)
    second = hunter(zone, rare, "raresecond", 5.0)
    # The first one's groupmate, near and idle; and a stranger who only looks on from afar.
    mate = hunter(zone, rare, "raremate", 60.0)
    onlooker = hunter(zone, rare, "rareonlooker", 62.0)
    group!(zone, [first, mate])

    assert {:ok, :damaged, _} = damage(zone, rare.entity.guid, first.guid, 10)
    assert {:ok, :killed, _} = damage(zone, rare.entity.guid, second.guid, 100_000_000)

    assert eventually(fn -> Enum.all?([first, second, mate], &(progress(&1) > 0)) end, 5_000)
    assert progress(first) == progress(second)
    assert progress(mate) == progress(first)
    assert progress(onlooker) == 0

    # The kill is one kill: a second blow at the corpse finds nothing to kill.
    refute match?({:ok, :killed, _}, damage(zone, rare.entity.guid, first.guid, 100_000_000))

    # Its respawn timer, now: one again, alive, and at no hunter's side.
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    send(pid, {:respawn_creature, rare.entity.guid})
    :sys.get_state(pid)
    assert [%{ai: %{state: state}, entity: %{position: {x, y, z}}}] = units(zone)
    assert state != :dead

    for %{at: {hx, hy, hz}} <- [first, second, mate, onlooker],
        do: assert(:math.sqrt((x - hx) ** 2 + (y - hy) ** 2 + (z - hz) ** 2) > 15.0)

    assert script_errors(zone) == []
  end
end
