defmodule BezgelorWorld.Quest.StormTheGatesMapHutsTest do
  @moduledoc """
  "Storm the Gates" (4670, Galeras, GitHub #1735), objective 6540 "Use the rockets to destroy murgh huts in Mudraker
  Roost": the ten huts of the client's own map inside the objective's area count as the quest's four script units at
  its marker do (our choice, `tools/designed_spawns/generate.py` `MAP_PROP_TARGETS`). On the world's own spawns
  (world 51), with the rocket bike's Rocket Barrage (36177) as a player fires it: from the bike, at a wall of the hut.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.InstanceSupervisor

  @quest 4670
  @summon_bike 29_420
  @rocket_barrage 36_177
  # How far from its middle a hut's walls go (the collision mesh of PRP_Hut_MurgHutSmall_000 at its ten places):
  # 8.8 m at most, but for a few posts under 3 m high, 10.2 m out. The rocket counts within 9 m, whatever the height.
  @wall 8.8
  @hut_unit 17_333
  # The objective's marker (WorldLocation2 12818, radius 170).
  @marker {6335.719, -906.529, -2666.344}

  setup_all do
    instance_id = 842_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(51, instance_id, %{id: 51, name: "Galeras"})
    on_exit(fn -> InstanceSupervisor.stop_instance(51, instance_id) end)
    # (Galeras loads some 30,000 spawns before it answers.)
    _ = GenServer.call(pid, :info, :infinity)

    zone = {51, instance_id}

    {near, far} =
      zone
      |> creatures_of(@hut_unit, @marker, 175.0)
      |> Enum.map(& &1.entity)
      |> Enum.sort_by(&{&1.position, &1.guid})
      |> Enum.split_with(&(distance(&1.position, @marker) < 20.0))

    {:ok, zone: zone, pid: pid, ours: near, map_huts: far}
  end

  defp distance({a, b, c}, {x, y, z}),
    do: :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2)

  defp huts_done(id),
    do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> Enum.at(2)

  # A pilot on the rocket bike, 20 m from `hut`; on the quest's last step unless `quest: false`.
  defp pilot(zone, hut, opts \\ []) do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if Keyword.get(opts, :quest, true) do
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: [1, 12, 0],
        reset: nil
      })
    end

    guid =
      enter(zone, connection(),
        id: id,
        position: beside(hut),
        character: [level: 20, faction_id: 167],
        health: 1_000_000
      )

    Instance.cast_spell(zone, guid, %{spell4_id: @summon_bike, target_id: guid, client_cast_id: 1})

    %{id: id, guid: guid}
  end

  defp beside(%{position: {x, y, z}}), do: {x + 20.0, y, z}

  # Fire at the wall that faces the pilot, as far out as a wall goes, until the rocket has landed
  # (the barrage has a 2 s cooldown; a shot sooner is refused, and the next try is taken).
  defp fire(zone, pilot, %{position: {x, y, z}} = hut, n) do
    Instance.player_moved(zone, pilot.guid, beside(hut), nil)
    landed = {:landed, pilot.guid, n}
    test = self()
    handler = :"rockets_#{pilot.guid}_#{n}"

    :ok =
      :logger.add_handler(handler, __MODULE__.Landed, %{
        config: %{
          test: test,
          note: landed,
          line: "[Activate] player #{pilot.guid} used unit #{hut.guid} "
        }
      })

    try do
      assert Enum.any?(1..10, fn attempt ->
               Instance.cast_spell(zone, pilot.guid, %{
                 spell4_id: @rocket_barrage,
                 target_id: 0,
                 client_cast_id: 100 * n + attempt,
                 ground_position: {x + @wall, y, z}
               })

               receive do
                 ^landed -> true
               after
                 3_000 -> false
               end
             end),
             "no rocket landed on the hut at #{inspect(hut.position)}"
    after
      :logger.remove_handler(handler)
    end

    # The hit is credited in the message that logs it.
    _ = Instance.info(zone)
    :ok
  end

  # Tells the test when the zone logs a hit on one unit by one player.
  defmodule Landed do
    def log(%{msg: {:string, text}}, %{config: %{test: test, note: note, line: line}}) do
      if String.contains?(IO.chardata_to_string(text), line), do: send(test, note)
      :ok
    end

    def log(_event, _config), do: :ok
  end

  setup do
    # (The hit is an info line.)
    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)
  end

  test "ten huts of the map stand as targets in the objective's area, beside our four", ctx do
    assert length(ctx.ours) == 4
    assert length(ctx.map_huts) == 10
    assert Enum.all?(ctx.map_huts, &(distance(&1.position, @marker) <= 170.0))
  end

  test "each of the ten counts a rocket at its wall", %{zone: zone, map_huts: huts} do
    pilots = for hut <- huts, do: {hut, pilot(zone, hut)}
    assert length(pilots) == 10

    for {hut, pilot} <- pilots do
      fire(zone, pilot, hut, 1)
      assert eventually(fn -> huts_done(pilot.id) >= 1 end, 3_000), inspect(hut.position)
    end
  end

  test "two of ours and two of the map's do the objective, 4 of 4", ctx do
    %{zone: zone, ours: [a, b | _]} = ctx
    # (Two that one rocket cannot both reach.)
    [c | rest] = ctx.map_huts
    d = Enum.find(rest, &(distance(&1.position, c.position) > 50.0))
    pilot = pilot(zone, a)

    for {hut, n} <- Enum.with_index([a, c, b, d], 1) do
      fire(zone, pilot, hut, n)

      assert eventually(fn -> huts_done(pilot.id) == n end, 3_000),
             "hut #{n}: #{huts_done(pilot.id)}"
    end
  end

  test "the same hut counts once for a player, and another hut counts after it", ctx do
    %{zone: zone, map_huts: [hut | rest], ours: [our | _]} = ctx
    other = Enum.find(rest, &(distance(&1.position, hut.position) > 50.0))

    # A hut of the map, and one of ours: the rule is the same for both.
    for {first, second} <- [{hut, other}, {our, other}] do
      pilot = pilot(zone, first)
      fire(zone, pilot, first, 1)
      assert eventually(fn -> huts_done(pilot.id) == 1 end, 3_000)

      fire(zone, pilot, first, 2)
      fire(zone, pilot, first, 3)
      assert huts_done(pilot.id) == 1

      fire(zone, pilot, second, 4)
      assert eventually(fn -> huts_done(pilot.id) == 2 end, 3_000)
    end
  end

  test "a hit credits nobody else: not a shooter without the quest, nor a pilot who stands by",
       ctx do
    %{zone: zone, map_huts: [hut | _]} = ctx
    stranger = pilot(zone, hut, quest: false)
    bystander = pilot(zone, hut)

    fire(zone, stranger, hut, 1)
    assert huts_done(bystander.id) == 0
    assert get_in(MemoryStore.dump(stranger.id), [:quests, @quest]) == nil

    # The stranger's hit took nothing from the player who has the quest.
    fire(zone, bystander, hut, 2)
    assert eventually(fn -> huts_done(bystander.id) == 1 end, 3_000)
    assert get_in(MemoryStore.dump(stranger.id), [:quests, @quest]) == nil
  end

  # What every movement step of a player walks (`Zone.Instance`, `inert_units_moved/4`) holds none of
  # the hut units: they are looked for when a rocket lands, and at no other time.
  test "a hut target adds nothing to a movement step", %{pid: pid} do
    test = self()

    :sys.replace_state(
      pid,
      fn state ->
        send(test, {:walked, for({_at, {_unit, id, _}} <- state.inert_units, do: id)})
        state
      end,
      :infinity
    )

    assert_receive {:walked, ids}
    assert ids != []
    refute @hut_unit in ids
  end
end
