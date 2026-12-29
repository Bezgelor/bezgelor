defmodule BezgelorWorld.Zone.SwimWanderTest do
  @moduledoc """
  Idle creatures that swim (Creature2 flag 0x200) move about in the water (`BezgelorWorld.Zone.CreatureWander`, #1291): one that
  was captured far over the bed keeps its depth. The client would take it down to the bed by up to 2 m, so it is sent at
  its own height. On the captured creatures of Olyssia (22), in the zone's own ticks.
  """
  use ExUnit.Case, async: false

  import Bitwise

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Zone.{Creatures, CreatureWander}

  @moduletag timeout: 300_000

  @olyssia 22
  @swimmer 0x200
  @player 7_702
  @step_ms 250

  setup_all do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@olyssia))
    {:ok, cs: cs}
  end

  test "it swims level to its place and back, at its own height", %{cs: cs} do
    c = level(cs)
    assert ServerEntityCreate.walk_mode(c) == :raised
    assert [_home | [_ | _]] = c.spawn_def.raised

    {cs, there, now} = goes(cs, c, :out, 1_000_000)
    assert AI.distance(there, c.spawn_position) >= 2.5
    assert_in_delta elem(there, 1), elem(c.spawn_position, 1), 0.02

    {_cs, back, _now} = goes(cs, c, :back, now)
    assert back == c.spawn_position
  end

  # A swimmer whose walks are all level: it was captured clear of the bed.
  defp level(cs) do
    c =
      cs
      |> Creatures.list()
      |> Enum.find(fn c ->
        match?(%{wander: %{raised: true}}, c) and swims?(c.entity.creature_id) and
          Enum.all?(legs(c), &(abs(dy(c, &1)) < 0.02))
      end)

    assert c, "nobody swims about"
    put_in(c.wander.legs, [hd(legs(c))])
  end

  defp swims?(creature_id) do
    {:ok, row} = Store.get_creature_full(creature_id)
    (row.flags &&& @swimmer) != 0
  end

  defp legs(%{wander: %{legs: legs}}), do: Enum.filter(legs, &match?({0, _, _}, &1))

  defp dy(%{wander: walks, spawn_position: {_, y, _} = home}, {_, to, _}),
    do: elem(CreatureWander.place(walks, home, to), 1) - y

  # It takes its one leg, all the way in the air: {creatures, where it stops, now}.
  defp goes(cs, %{entity: %{guid: guid}, spawn_position: home} = c, which, now) do
    cs = Creatures.update(cs, guid, &%{&1 | wander: c.wander, wander_at: now})
    {cs, now} = until(cs, now, guid, home, &(&1.ai.state == :wandering))
    path = cs.creatures[guid].ai.movement_path
    [{0, to, _}] = c.wander.legs
    place = CreatureWander.place(c.wander, home, to)
    assert List.first(path) == if(which == :out, do: home, else: place)

    {cs, now} = until(cs, now, guid, home, &(&1.ai.state == :idle))
    assert cs.creatures[guid].entity.position == List.last(path)
    assert List.last(path) == if(which == :out, do: place, else: home)
    {cs, List.last(path), now}
  end

  # Ticks with a player beside its home whom it does not notice.
  defp until(cs, now, guid, home, test) do
    player = %{
      position: home,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 50,
      connection: nil,
      stealthed?: true
    }

    Enum.reduce_while(1..400, {cs, now}, fn _n, {cs, now} ->
      now = now + @step_ms
      {cs, _casts} = Creatures.tick(cs, %{@player => player}, now, idle: true, seed: true)
      if test.(cs.creatures[guid]), do: {:halt, {:ok, cs, now}}, else: {:cont, {cs, now}}
    end)
    |> case do
      {:ok, cs, now} -> {cs, now}
      _ -> flunk("creature #{guid} did not get there")
    end
  end
end
