defmodule BezgelorWorld.Zone.HoverWanderTest do
  @moduledoc """
  An idle creature that hovers walks about (`BezgelorWorld.Zone.CreatureWander`, #1291) in its own movement mode, as on
  every other path (#2081): with the ground bit 0x100 the client draws it lowered to `groundOffsetHover` above the
  terrain while it walks. On a captured Whimwood Bladewing of Galeras, and a walker on the ground beside it.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.Movement
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{Creatures, CreatureWander}

  @moduletag timeout: 300_000

  @alizar 51
  @bladewing 17_086
  @everstar_grove 990
  @flitterfly 28_977
  @hover 2
  @moving_hover 0x482
  @moving_on_ground 0x102
  # ServerEntityCommand's SetState
  @set_state 24
  @step_ms 250
  @at_most_s 900

  test "a hovering walker sets out without the ground bit, a walker on the ground with it" do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@alizar))
    walkers = cs |> Creatures.list() |> Enum.filter(&Map.has_key?(&1, :wander))

    hovering = Enum.find(walkers, &(&1.entity.creature_id == @bladewing))
    assert hovering, "no Whimwood Bladewing walks about"
    assert ServerEntityCreate.movement_mode(hovering) == @hover

    # (not one on a rock or a deck: those walk without the bit too, #1291)
    on_ground =
      walkers
      |> Enum.filter(&(ServerEntityCreate.walk_mode(&1) == 0))
      |> Enum.min_by(&flat(&1.spawn_position, hovering.spawn_position))

    assert first_walk(cs, hovering) == @moving_hover
    assert first_walk(cs, on_ground) == @moving_on_ground
  end

  test "a flitterfly sets out in hover mode, which the client does not take down to the ground" do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@everstar_grove))

    flies =
      for %{entity: %{creature_id: @flitterfly}} = c <- Creatures.list(cs), c[:wander], do: c

    assert length(flies) > 50
    fly = Enum.find(flies, &(ServerEntityCreate.movement_mode(&1) == @hover))
    assert fly, "no flitterfly is in hover mode"
    assert first_walk(cs, fly) == @moving_hover
  end

  test "a small animal rests 3 to 8 s and goes at 2.5 m a second; one at a post rests 8 to 25 s, the others 5 to 15" do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@everstar_grove))
    walkers = for c <- Creatures.list(cs), c[:wander], do: c
    {quick, others} = Enum.split_with(walkers, & &1.wander.quick)

    assert Enum.any?(quick, &(&1.entity.creature_id == @flitterfly))
    assert Enum.all?(quick, &(&1.ai.wander_speed >= CreatureWander.quick_speed()))
    assert Enum.any?(others, &(&1.ai.wander_speed < CreatureWander.quick_speed()))

    rests = fn units ->
      for %{spawn_position: home} = c <- units, turn <- [0.0, 0.999] do
        due = %{c | wander_at: 1_000_000}
        rand = fn -> turn end
        starts = CreatureWander.no_starts()

        {:walk, path, set_out, _starts} =
          CreatureWander.step(due, true, [home], 100.0, starts, 1_000_000, rand)

        way = Movement.path_duration(path, c.ai.wander_speed)
        round((set_out.wander_at - 1_000_000 - way) / 1_000)
      end
    end

    assert Enum.uniq(rests.(quick)) == [3, 8]

    {posts, plain} = Enum.split_with(others, & &1.wander.post)
    assert Enum.uniq(rests.(posts)) == [8, 25]
    assert Enum.uniq(rests.(plain)) == [5, 15]
    assert CreatureWander.quick_pause_ms() == {3_000, 8_000}
  end

  # The state the first walk of `c` is sent with, to a player beside its home whom nothing attacks.
  defp first_walk(cs, %{entity: %{guid: guid}, spawn_position: home}) do
    viewer = self()
    CreatureViewers.add(guid, viewer)
    on_exit(fn -> CreatureViewers.remove_all(viewer) end)

    player = %{
      position: home,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 3,
      connection: nil,
      stealthed?: true
    }

    state =
      Enum.reduce_while(1..(@at_most_s * 4), {cs, 1_000_000}, fn n, {cs, now} ->
        now = now + @step_ms
        {cs, _casts} = Creatures.tick(cs, %{1 => player}, now, idle: rem(n, 4) == 0, seed: true)
        if state = sent(guid), do: {:halt, state}, else: {:cont, {cs, now}}
      end)

    CreatureViewers.remove(guid, viewer)
    assert is_integer(state), "creature #{guid} did not set out in #{@at_most_s} s"
    state
  end

  defp sent(guid) do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_command, data}} ->
        state(data, guid) || sent(guid)

      {:"$gen_cast", _other} ->
        sent(guid)
    after
      0 -> nil
    end
  end

  # The state in a ServerEntityCommand of `guid` that starts with SetState: guid, time, two flags, the count, then each
  # command's id and value.
  defp state(data, guid) do
    {:ok, unit, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _time, r} = PacketReader.read_bits(r, 32)
    {:ok, _flags_and_count, r} = PacketReader.read_bits(r, 7)
    {:ok, id, r} = PacketReader.read_bits(r, 5)

    if unit == guid and id == @set_state do
      {:ok, state, _r} = PacketReader.read_bits(r, 32)
      state
    end
  end

  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
