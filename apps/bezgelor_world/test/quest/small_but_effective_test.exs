defmodule BezgelorWorld.Quest.SmallButEffectiveTest do
  @moduledoc """
  "Small But Effective" (7618, Algoroc, Rockridge Hollow; GitHub #3778, player report 4131) and the challenge "Bull's-Eye!"
  (621): the XAS Retrofitted Cannon (`BezgelorWorld.Scripts.XasCannon`). Two recordings of the live game show both:
  https://www.youtube.com/watch?v=OQuXy0yw_fA&t=404 and https://www.youtube.com/watch?v=sVtq91ypp1s&t=1650.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [move: 3]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{Challenge, Scripts}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @quest 7618
  @cannon 37_346
  @enter 40_526
  @rockets 40_471
  @challenge 621
  @camp {3718.0, -931.2, -3308.8}
  @beside {3708.5, -927.6, -3326.5}
  # Over the drain, and on the water's height there.
  @over {3640.0, -900.0, -3220.0}
  @drain {3623.0, -942.5, -3192.4}

  setup_all do
    BezgelorWorld.Quest.Relations.warm()
    :ok
  end

  setup do
    # As the registry binds them, so that a wrong id in a script shows here.
    scripts =
      for(
        {Scripts.XasCannon, args} <- Registry.lookup(:map, 51),
        do: {:map, [51], Scripts.XasCannon, args}
      ) ++
        for(
          {Scripts.XasCannon.Near, args} <- Registry.lookup(:creature, @cannon),
          do: {:creature, [@cannon], Scripts.XasCannon.Near, args}
        )

    assert length(scripts) == 2

    zone =
      start_zone(
        world_id: 51,
        instance_id: 830_000 + System.unique_integer([:positive]),
        scripts: scripts,
        load_timeout: 240_000
      )

    assert [%{entity: %{guid: cannon}}] = creatures_of(zone, @cannon, @beside, 10.0)
    %{zone: zone, cannon: cannon}
  end

  defp player(zone, state, at) do
    id = 78_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    if state,
      do:
        MemoryStore.save_quest(id, %{
          id: @quest,
          state: state,
          flags: 2,
          objectives: [state - 1],
          reset: nil
        })

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        health: 100_000,
        character: [level: 11, world_zone_id: 27]
      )

    {id, guid}
  end

  defp state(zone),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))

  defp at(zone, guid), do: state(zone).entities[guid].position
  defp steps(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  defp held?(zone, guid),
    do:
      Enum.any?(state(zone).player_info[guid][:auras] || %{}, fn {_, a} ->
        a.spell4_id == @enter
      end)

  defp use_cannon(%{zone: zone, cannon: cannon}, guid) do
    Instance.activate_unit(zone, guid, cannon, :cast, 7)
    assert eventually(fn -> held?(zone, guid) end, 8_000), "the player is not held in the cannon"
  end

  defp calls(packets) do
    for {:server_communicator_message, data} <- packets do
      {:ok, id, _} = PacketReader.read_bits(PacketReader.new(data), 15)
      id
    end
  end

  # The marks of the cannon's use a player's client is sent.
  defp in_use(packets, cannon) do
    for {:server_unit_in_use, data} <- packets,
        {:ok, ^cannon, reader} = PacketReader.read_uint32(PacketReader.new(data)),
        {:ok, bit, _} = PacketReader.read_bits(reader, 1),
        do: bit == 1
  end

  defp panels(packets),
    do: Enum.count(packets, &match?({:server_story_panel_custom_show, _}, &1))

  # A shot: into the cannon, the wait, then the place the player's client says it has come down at.
  defp shot(ctx, guid, landing) do
    use_cannon(ctx, guid)
    packets = collect_packets_for(7_400)
    move(ctx.zone, guid, @over)
    Process.sleep(200)
    move(ctx.zone, guid, landing)
    packets ++ collect_packets_for(800)
  end

  # Long enough for the script to look more than once.
  defp hold_at(zone, guid, position) do
    move(zone, guid, position)
    Process.sleep(500)
  end

  defp count(zone, guid) do
    case activity(zone, {:player_challenges, guid}).challenges.active[@challenge] do
      nil -> nil
      run -> {run.count, run.tier}
    end
  end

  test "the player sits in the cannon behind a black picture, facing as it does, and three panels count down",
       ctx do
    {_id, guid} = player(ctx.zone, 1, @beside)
    collect_packets(200)
    use_cannon(ctx, guid)
    assert_action(ctx.zone, {:fade, ^guid})
    # (0.1 s after the cast the hold is on)
    assert_receive {:connection_message, {:server_carried, place, opts}}, 2_000
    {inside, yaw} = Scripts.XasCannon.inside()
    assert place == inside
    assert_in_delta opts[:yaw], yaw, 0.001
    refute Keyword.has_key?(opts, :flight)
    assert_action(ctx.zone, {:fade_end, ^guid})

    assert panels(collect_packets_for(5_000)) == 3
    # The launch is the client's own: the player's place is the one its client last named.
    refute_receive {:connection_message, {:server_carried, _, _}}, 2_000
    assert at(ctx.zone, guid) == inside
  end

  test "report 4131: the rockets work in the flight and finish the step at once", ctx do
    {id, guid} = player(ctx.zone, 1, @beside)
    use_cannon(ctx, guid)
    # (held until 7.6 s after the cast)
    assert eventually(
             fn ->
               not Enum.any?(state(ctx.zone).player_info[guid][:auras] || %{}, fn {_, a} ->
                 a[:cc_state] == 12
               end)
             end,
             10_000
           )

    move(ctx.zone, guid, {3690.0, -870.0, -3300.0})
    move(ctx.zone, guid, {3680.0, -865.0, -3284.0})
    assert steps(id) == [0]
    Instance.cast_spell(ctx.zone, guid, %{spell4_id: @rockets, client_cast_id: 9})
    assert eventually(fn -> steps(id) == [1] end, 2_000)
  end

  test "the cannon offers no use to who sits in it, until the launch", ctx do
    {_id, guid} = player(ctx.zone, 1, @beside)
    collect_packets(200)
    use_cannon(ctx, guid)
    assert in_use(collect_packets_for(6_000), ctx.cannon) == [true]
    assert in_use(collect_packets_for(2_000), ctx.cannon) == [false]
  end

  test "who dies in the cannon is offered its use again", ctx do
    {_id, guid} = player(ctx.zone, 1, @beside)
    use_cannon(ctx, guid)
    collect_packets_for(1_500)
    Instance.death_admin(ctx.zone, guid, :kill)
    assert List.last(in_use(collect_packets_for(7_000), ctx.cannon)) == false
  end

  test "two players in the cannon at once each get their own flight", ctx do
    guids = for _ <- 1..2, {_id, guid} = player(ctx.zone, 1, @beside), do: guid
    for guid <- guids, do: Instance.activate_unit(ctx.zone, guid, ctx.cannon, :cast, 7)
    for guid <- guids, do: assert(eventually(fn -> held?(ctx.zone, guid) end, 8_000))
    {inside, _} = Scripts.XasCannon.inside()
    for guid <- guids, do: assert(eventually(fn -> at(ctx.zone, guid) == inside end, 3_000))
    for guid <- guids, do: assert_action(ctx.zone, {:fade_end, ^guid})
  end

  test "who logs out in the countdown comes back beside the cannon, with nothing of the old use running",
       ctx do
    {id, guid} = player(ctx.zone, 1, @beside)
    use_cannon(ctx, guid)
    # The first panel comes 2 s after the cast, the second would 1.5 s later.
    await_packet(:server_story_panel_custom_show, 4_000)
    {inside, _} = Scripts.XasCannon.inside()
    assert at(ctx.zone, guid) == inside
    {:ok, _} = Instance.leave(ctx.zone, guid)

    ^guid =
      enter(ctx.zone, connection(),
        id: id,
        position: inside,
        health: 100_000,
        character: [level: 11, world_zone_id: 27]
      )

    assert eventually(fn -> at(ctx.zone, guid) != inside end, 1_000)
    beside = at(ctx.zone, guid)
    assert panels(collect_packets_for(4_500)) == 0
    assert at(ctx.zone, guid) == beside
  end

  test "who leaves the world behind the black picture does not keep it", ctx do
    {_id, guid} = player(ctx.zone, 1, @beside)
    Instance.activate_unit(ctx.zone, guid, ctx.cannon, :cast, 7)
    await_packet(:server_cinematic_white_out, 8_000)
    Instance.remove_entity(ctx.zone, guid)
    await_packet(:server_cinematic_end, 1_000)
    assert panels(collect_packets_for(3_000)) == 0
    assert script_errors(ctx.zone) == []
  end

  test "who drops the quest and takes it again hears Lulu again", ctx do
    {_id, guid} = player(ctx.zone, 1, @camp)
    move(ctx.zone, guid, @beside)
    assert calls(collect_packets_for(1_500)) == [3739]
    move(ctx.zone, guid, @camp)
    Process.sleep(500)
    # (told as a dropped and a taken quest tell it: the hook the script hears)
    for {new, old} <- [{nil, 1}, {1, nil}],
        do:
          trigger(ctx.zone, "XasCannon", :on_quest_state_change, [%{guid: guid}, @quest, new, old])

    move(ctx.zone, guid, @beside)
    assert calls(collect_packets_for(1_500)) == [3739]
  end

  test "Lulu calls as the player comes to the cannon, and once after the first landing in the pond",
       ctx do
    {_id, guid} = player(ctx.zone, 1, @camp)
    assert calls(collect_packets_for(600)) == []
    move(ctx.zone, guid, @beside)
    assert calls(collect_packets_for(1_500)) == [3739]

    assert calls(shot(ctx, guid, @drain)) == [3745]
    move(ctx.zone, guid, @beside)
    assert calls(collect_packets_for(500)) == []
    assert calls(shot(ctx, guid, @drain)) == []
  end

  test "Bull's-Eye!: a landing adds its points and one medal at most, being in the pond adds nothing",
       ctx do
    {_id, guid} = player(ctx.zone, nil, @beside)
    activity(ctx.zone, {:challenge, guid, :unlock, @challenge, 0})
    activity(ctx.zone, {:challenge, guid, :activate, @challenge, 0})
    assert {0, 0} = count(ctx.zone, guid)

    # Swum there, not shot.
    move(ctx.zone, guid, @drain)
    Process.sleep(2_500)
    assert {0, 0} = count(ctx.zone, guid)

    move(ctx.zone, guid, @beside)
    shot(ctx, guid, @drain)
    assert {50, 1} = count(ctx.zone, guid)
  end

  @tag :terrain
  test "Bull's-Eye!: who comes down beside the pond has missed, also when they swim in at once",
       ctx do
    {_id, guid} = player(ctx.zone, 1, @beside)
    activity(ctx.zone, {:challenge, guid, :unlock, @challenge, 0})
    activity(ctx.zone, {:challenge, guid, :activate, @challenge, 0})
    use_cannon(ctx, guid)
    collect_packets_for(7_400)

    for x <- [3600.0, 3599.0],
        do: hold_at(ctx.zone, guid, {x, BezgelorData.Terrain.height_at(51, x, -3190.0), -3190.0})

    move(ctx.zone, guid, @drain)
    assert calls(collect_packets_for(1_000)) == []
    assert {0, 0} = count(ctx.zone, guid)
  end

  @tag :terrain
  test "Bull's-Eye!: one look low over the bank does not end the shot", ctx do
    {_id, guid} = player(ctx.zone, 1, @beside)
    activity(ctx.zone, {:challenge, guid, :unlock, @challenge, 0})
    activity(ctx.zone, {:challenge, guid, :activate, @challenge, 0})
    use_cannon(ctx, guid)
    collect_packets_for(7_400)

    hold_at(
      ctx.zone,
      guid,
      {3600.0, BezgelorData.Terrain.height_at(51, 3600.0, -3190.0), -3190.0}
    )

    move(ctx.zone, guid, @drain)
    assert calls(collect_packets_for(1_000)) == [3745]
    assert {50, 1} = count(ctx.zone, guid)
  end

  @tag :terrain
  test "Bull's-Eye!: a slow fall into the shallows is a landing", ctx do
    {_id, guid} = player(ctx.zone, 1, @beside)
    activity(ctx.zone, {:challenge, guid, :unlock, @challenge, 0})
    activity(ctx.zone, {:challenge, guid, :activate, @challenge, 0})
    use_cannon(ctx, guid)
    collect_packets_for(7_400)
    for y <- [-940.0, -940.4], do: hold_at(ctx.zone, guid, {3608.0, y, -3195.0})
    move(ctx.zone, guid, {3608.0, -941.6, -3195.0})
    assert calls(collect_packets_for(1_000)) == [3745]
    assert {5, 0} = count(ctx.zone, guid)
  end

  test "the points of the recorded landings: 5, 50, 10, 50 are 5, 55 (bronze), 65 (silver) and gold" do
    now = 1_000
    {s, _} = Challenge.unlock(%Challenge{}, @challenge, now)
    {s, _} = Challenge.activate(s, @challenge, now, %{force: true})

    {_s, tiers} =
      Enum.reduce([5, 50, 10, 50], {s, []}, fn points, {s, tiers} ->
        {s, _out} = Challenge.progress(s, @challenge, points, now)
        run = s.active[@challenge]
        {s, tiers ++ [run && {run.count, run.tier}]}
      end)

    assert tiers == [{5, 0}, {55, 1}, {65, 2}, nil]
  end

  test "the closer to the drain, the more points" do
    {x, _, z} = @drain
    assert Scripts.XasCannon.points({x + 1.0, z}) == 50
    assert Scripts.XasCannon.points({x + 7.5, z}) == 10
    assert Scripts.XasCannon.points({x + 15.0, z}) == 5
    assert Scripts.XasCannon.in_pond?(@drain)
    refute Scripts.XasCannon.in_pond?({x, -930.0, z})
    # (under the water's height, but 28 m from the pond's middle)
    refute Scripts.XasCannon.in_pond?({x + 30.0, -942.5, z})
  end

  test "the client's rows the script's values come from" do
    alias BezgelorData.Store
    {:ok, inside} = Store.get_world_location(29_478)
    {{x, y, z}, yaw} = Scripts.XasCannon.inside()
    assert_in_delta inside.position0, x, 0.01
    assert_in_delta inside.position1, y, 0.01
    assert_in_delta inside.position2, z, 0.01
    assert_in_delta 2 * :math.atan2(inside.facing1, inside.facing3), yaw, 0.01

    assert Enum.map([106_576, 106_578, 106_579], &BezgelorData.Names.text/1) == [
             "3...",
             "2...",
             "1..."
           ]

    for id <- [3739, 3745],
        do: assert({:ok, %{creatureId: 37_338, flags: 1}} = Store.get_communicator_message(id))
  end
end
