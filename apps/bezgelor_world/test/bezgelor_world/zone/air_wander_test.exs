defmodule BezgelorWorld.Zone.AirWanderTest do
  @moduledoc """
  Idle creatures that hover in the air walk about up there (`BezgelorWorld.Zone.CreatureWander`, #1291): one that starts
  no fights at the height it was captured at, one that does comes down to within a player's reach. On the captured
  Honeysting Hivebombers and Pollinating Buzzbings of Alizar (51), in the zone's own ticks.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Zone.{Creatures, CreatureWander}

  @moduletag timeout: 300_000

  @alizar 51
  @hivebomber 21_922
  @buzzbing 21_924
  @player 7_702
  @step_ms 250

  setup_all do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@alizar))
    {:ok, cs: cs}
  end

  test "a hostile one comes down from its height, and goes back up to it", %{cs: cs} do
    c = high(cs, @hivebomber, &(&1 < -3.0))
    {cs, down, now} = goes(cs, c, :out, 1_000_000)
    assert elem(down, 1) < elem(c.spawn_position, 1) - 3.0

    {_cs, back, _now} = goes(cs, c, :back, now)
    assert back == c.spawn_position
  end

  test "one that starts no fights keeps its height over the ground", %{cs: cs} do
    c = high(cs, @buzzbing, &(abs(&1) < 4.0))
    {_cs, there, _now} = goes(cs, c, :out, 1_000_000)
    assert AI.distance(there, c.spawn_position) >= 2.5
  end

  # One of the kind, in hover mode, with a place that far below its home.
  defp high(cs, creature_id, below?) do
    c =
      cs
      |> Creatures.list()
      |> Enum.find(fn c ->
        c.entity.creature_id == creature_id and match?(%{wander: %{}}, c) and
          Enum.any?(legs(c), &below?.(dy(c, &1)))
      end)

    assert c, "no creature #{creature_id} walks about like that"
    assert ServerEntityCreate.creature_mode(c) == 2
    leg = Enum.find(legs(c), &below?.(dy(c, &1)))
    put_in(c.wander.legs, [leg])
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
