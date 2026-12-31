defmodule BezgelorWorld.Zone.GatesOfFireFlankPointsTest.Hand do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:do, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Zone.GatesOfFireFlankPointsTest do
  @moduledoc """
  Issue 963: "Secure the Flank Points" in Gates of Fire (Exile 8054, QuestObjective 14573; Dominion 7664,
  14042) never advanced. Both are Unknown10 objectives with count 3 on TargetGroup 7796 / 7797, which
  hold only the Flank Point unit (40419 / 38456): a plain entity with no activate spell, prompt or
  gossip, so the client offers nothing on it. Players reached the points (reports 1539 and 2079 were
  filed 3.5 and 4 m from one) and got nothing, and the Monolith Mauler kill after it waited behind it.

  Coming up to a Flank Point in that side's Flank Tank secures it, as recordings show; on foot it does not
  (docs/design/designed-values.md, "Secure the Flank Points" listed).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{FlankTanks, MemoryStore}
  alias BezgelorWorld.Zone.Instance

  # designed_spawns.json, world 1061 (Southern Grimvault).
  @exile_points [
    {613.495, -919.65, -194.458},
    {640.345, -929.884, -280.174},
    {701.819, -930.691, -351.321}
  ]
  @dominion_points [
    {2698.025, -968.324, 29.691},
    {2726.162, -962.24, 194.386},
    {2856.445, -946.857, 171.062}
  ]
  # Where reports 1539 (Exile) and 2079 (Dominion) were filed.
  @exile_report {613.4, -919.4, -191.0}
  @dominion_report {2859.4, -947.4, 168.4}

  # Southern Grimvault's first start reads its spawns and data, which can take longer than a call's
  # 10 s; start it once here so each test's own zone starts warm.
  setup_all do
    instance_id = 790_000 + System.unique_integer([:positive])

    {:ok, _} =
      BezgelorWorld.Zone.InstanceSupervisor.start_instance(1061, instance_id, %{
        id: 1061,
        name: "warm",
        scripts: []
      })

    _ =
      GenServer.call(
        {:via, Registry, {BezgelorWorld.ZoneRegistry, {1061, instance_id}}},
        :info,
        120_000
      )

    BezgelorWorld.Zone.InstanceSupervisor.stop_instance(1061, instance_id)
    :ok
  end

  defp start(quest_id, faction, position, opts \\ []) do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # The tank ride (objective 0) done, the flank points and the Mauler at 0.
    MemoryStore.save_quest(id, %{
      id: quest_id,
      state: 1,
      flags: 2,
      objectives: opts[:objectives] || [1, 0, 0],
      reset: nil
    })

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [{:map, [1061], __MODULE__.Hand, nil}]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 46, faction_id: faction],
        health: 5_000
      )

    unless opts[:on_foot], do: seat(zone, guid, FlankTanks.tank(quest_id).vehicle)
    collect_packets(200)
    {id, zone, guid}
  end

  defp seat(zone, guid, vehicle) do
    trigger(zone, "Hand", :on_signal, [:do, [{:mount, guid, vehicle}]])
    assert eventually(fn -> match?(%{creature_id: ^vehicle}, riding(zone, guid)) end, 2_000)
  end

  defp riding(zone, guid),
    do: get_in(:sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))).player_info, [guid, :mount])

  defp objectives(id, quest_id),
    do: id |> MemoryStore.dump() |> get_in([:quests, quest_id, :objectives])

  # Position updates 0.875 m apart, as a running client sends them.
  defp walk(zone, guid, {fx, fy, fz}, {tx, ty, tz}) do
    steps = max(1, ceil(:math.sqrt((fx - tx) ** 2 + (fz - tz) ** 2) / 0.875))

    for i <- 1..steps do
      t = i / steps

      Instance.player_moved(
        zone,
        guid,
        {fx + t * (tx - fx), fy + t * (ty - fy), fz + t * (tz - fz)},
        nil
      )
    end

    _ = Instance.info(zone)
    :ok
  end

  defp away({x, y, z}), do: {x + 15.0, y, z + 15.0}

  test "Exile: reaching the three Flank Points secures them (8054, objective 14573)" do
    [first | _] = @exile_points
    {id, zone, guid} = start(8054, 167, away(first))

    walk(zone, guid, away(first), @exile_report)
    assert objectives(id, 8054) == [1, 1, 0], "the point beside report 1539 did not count"

    for {from, to} <- Enum.zip(@exile_points, tl(@exile_points)) do
      walk(zone, guid, from, to)
    end

    assert objectives(id, 8054) == [1, 3, 0]
  end

  test "Dominion: reaching the three Flank Points secures them (7664, objective 14042)" do
    [first | _] = @dominion_points
    {id, zone, guid} = start(7664, 166, away(first))

    walk(zone, guid, away(first), first)
    walk(zone, guid, first, Enum.at(@dominion_points, 1))
    walk(zone, guid, Enum.at(@dominion_points, 1), away(Enum.at(@dominion_points, 2)))
    walk(zone, guid, away(Enum.at(@dominion_points, 2)), @dominion_report)

    assert objectives(id, 7664) == [1, 3, 0]
  end

  test "coming back to a point already secured counts nothing more" do
    [first | _] = @exile_points
    {id, zone, guid} = start(8054, 167, away(first))

    walk(zone, guid, away(first), first)
    walk(zone, guid, first, away(first))
    walk(zone, guid, away(first), first)

    assert objectives(id, 8054) == [1, 1, 0]
  end

  # GitHub #4342: walking from point to point did the step without a tank.
  test "a point does not count on foot or in the other side's tank; getting into the tank beside it is enough" do
    [first | _] = @dominion_points
    {id, zone, guid} = start(7664, 166, away(first), on_foot: true)

    walk(zone, guid, away(first), first)
    assert objectives(id, 7664) == [1, 0, 0]

    seat(zone, guid, FlankTanks.tank(8054).vehicle)
    walk(zone, guid, first, away(first))
    walk(zone, guid, away(first), first)
    assert objectives(id, 7664) == [1, 0, 0]
    # (Nothing but its end puts the pilot out of a tank.)
    trigger(zone, "Hand", :on_signal, [:do, [{:hurt, guid, 50_000, nil}]])
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)

    seat(zone, guid, FlankTanks.tank(7664).vehicle)
    {x, y, z} = first
    walk(zone, guid, first, {x + 1.0, y, z})
    assert objectives(id, 7664) == [1, 1, 0]
  end

  test "a player with points from before goes on with the rest in the tank" do
    [first | _] = @dominion_points
    {id, zone, guid} = start(7664, 166, away(first), objectives: [1, 2, 0])

    walk(zone, guid, away(first), first)
    assert objectives(id, 7664) == [1, 3, 0]
  end
end
