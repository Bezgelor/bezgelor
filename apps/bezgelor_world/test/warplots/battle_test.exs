defmodule BezgelorWorld.Warplots.BattleTest do
  @moduledoc "The rules of a warplot battle (`BezgelorWorld.Warplots.Battle`), without a zone."
  use ExUnit.Case, async: true

  alias BezgelorData.Warplots, as: Data
  alias BezgelorWorld.Warplots.Battle

  # Plots 2 and 3 are Red's south side and Blue's north; 5 and 6 the other one; 1 travel, 7 super weapon, 8 bosses.
  @plugs %{
    1 => 400,
    2 => 336,
    3 => 410,
    5 => 333,
    6 => 399,
    7 => 329,
    8 => 408
  }

  defp battle(layouts \\ %{0 => @plugs, 1 => @plugs}, rules \\ %{}) do
    {b, _} = layouts |> Battle.new(rules) |> Battle.start(0)
    b
  end

  defp events({_b, events}), do: events
  defp state({b, _events}), do: b

  test "the drain ends a battle nobody fights in 48 minutes, and the two teams are level" do
    b = battle()
    {b, events} = Battle.tick(b, 2_000)
    assert {:energy, 0} in events and {:energy, 1} in events
    assert Battle.energy(b, 0) == 143_900

    {b, _} = Battle.tick(b, 48 * 60_000 - 1)
    assert Battle.fighting?(b)
    assert {:won, :draw, :energy} in events(Battle.tick(b, 48 * 60_000))
  end

  test "a death costs 32 Energy, less with a Respawn Terminal, and the team that runs out loses" do
    b = battle(%{0 => @plugs, 1 => %{}})
    assert Battle.energy(state(Battle.died(b, 0)), 0) == 144_000 - 28
    assert Battle.energy(state(Battle.died(b, 1)), 1) == 144_000 - 32

    # (A destroyed terminal saves nothing.)
    {b, _} = Battle.plug_destroyed(b, 0, 1)
    assert Battle.energy(state(Battle.died(b, 0)), 0) == 144_000 - 2_500 - 32

    assert {:won, 0, :energy} in (%{} |> battle(%{energy: 32}) |> Battle.died(1) |> events())
  end

  describe "nodes" do
    test "a neutral node takes 15 seconds, the other team's 30, and pays its holder" do
      b = battle(%{0 => %{}, 1 => %{}})
      {b, [{:capturing, 1, 0, 15_000}]} = Battle.use_node(b, 1, 0, 0)
      assert {:error, :already_capturing} = Battle.use_node(b, 1, 0, 100)
      assert Battle.nodes_held(state(Battle.tick(b, 14_999)), 0) == 0

      {b, events} = Battle.tick(b, 15_000)
      assert {:node, 1, 0, nil} in events
      assert {:error, :already_held} = Battle.use_node(b, 1, 0, 15_000)

      {b, _} = Battle.tick(b, 25_000)
      # (The node pays from the moment the tick saw it taken.)
      assert Battle.paks(b, 0) == 25
      assert Battle.paks(b, 1) == 0

      assert {_, [{:capturing, 1, 1, 30_000}]} = Battle.use_node(b, 1, 1, 25_000)
    end

    test "the holder stops the other team's capture by using the node" do
      b = battle(%{0 => %{}, 1 => %{}})
      {b, _} = Battle.use_node(b, 2, 0, 0)
      {b, _} = Battle.tick(b, 15_000)
      {b, _} = Battle.use_node(b, 2, 1, 16_000)
      {b, [{:capture_stopped, 2}]} = Battle.use_node(b, 2, 0, 20_000)
      {b, events} = Battle.tick(b, 60_000)
      refute Enum.any?(events, &match?({:node, 2, _, _}, &1))
      assert Battle.nodes_held(b, 0) == 1
    end

    test "a Refinery shortens the captures of its own team, more at each tier, while it works" do
      b = battle(%{0 => %{3 => 410}, 1 => %{}})
      assert Battle.capture_ms(b, 0, 1) == 13_500
      assert Battle.capture_ms(b, 1, 1) == 15_000
      {b, _} = Battle.upgrade(state(Battle.give(b, 0, 1_000)), 0, 3)
      assert Battle.capture_ms(b, 0, 1) == 12_000
      assert Battle.capture_ms(state(Battle.plug_destroyed(b, 0, 3)), 0, 1) == 15_000
    end
  end

  describe "plugs and generators" do
    test "a generator opens when both plugs of its side are down, and shuts when one works again at a tenth" do
      b = battle()
      refute Battle.open?(b, 0, :south)
      {b, events} = Battle.plug_destroyed(b, 0, 3)
      assert events == [{:plug_down, 0, 3}, {:energy, 0}]
      {b, events} = Battle.plug_destroyed(b, 0, 2)
      assert {:generator, 0, :south, :open} in events
      refute Battle.open?(b, 0, :north)
      assert Battle.energy(b, 0) == 144_000 - 5_000
      assert b.sides[1].plugs_destroyed == 2

      assert {^b, []} = Battle.plug_health(b, 0, 3, 0.09)
      {b, events} = Battle.plug_health(b, 0, 3, 0.10)
      assert events == [{:plug_up, 0, 3}, {:generator, 0, :south, :shut}]
      # (A plug that is down twice counts twice; one that is down is not destroyed again.)
      assert {^b, []} = Battle.plug_destroyed(b, 0, 2)
    end

    test "the sides of Blue's base are the mirror of Red's" do
      b = battle(%{0 => %{}, 1 => %{2 => 336, 3 => 333}})
      assert Battle.open?(b, 1, :south)
      refute Battle.open?(b, 1, :north)
    end

    test "an empty warplot's generators are open from the start" do
      {_b, events} = %{0 => %{}, 1 => @plugs} |> Battle.new() |> Battle.start(0)
      assert for({:generator, 0, sector, :open} <- events, do: sector) == [:north, :south]
      refute Enum.any?(events, &match?({:generator, 1, _, _}, &1))
    end

    test "the battle is won with the second generator" do
      {b, events} = Battle.generator_destroyed(battle(), 1, :north)
      assert events == [{:generator, 1, :north, :destroyed}]
      assert {^b, []} = Battle.generator_destroyed(b, 1, :north)
      assert {b, [_, {:won, 0, :generators}]} = Battle.generator_destroyed(b, 1, :south)
      refute Battle.fighting?(b)
      assert {^b, []} = Battle.tick(b, 10_000)
    end
  end

  describe "Nano-Paks" do
    test "an upgrade costs what the client's table says, twice, and then there is no more" do
      b = battle()
      assert Battle.upgrade(b, 0, 3) == {:error, :no_paks}
      {b, _} = Battle.give(b, 0, 250)
      {b, events} = Battle.upgrade(b, 0, 3)
      assert {:tier, 0, 3, 2} in events
      assert Battle.paks(b, 0) == 250 - 115
      {b, _} = Battle.upgrade(b, 0, 3)
      assert Battle.paks(b, 0) == 0
      assert Battle.upgrade(b, 0, 3) == {:error, :max_tier}
      assert Battle.upgrade(state(Battle.plug_destroyed(b, 0, 5)), 0, 5) == {:error, :destroyed}
      assert Battle.upgrade(b, 0, 4) == {:error, :no_plug}
    end

    test "an ability needs its plug, its price and its cooldown, which is the whole team's" do
      b = battle()
      assert Battle.use_ability(b, 0, 7, 1_075, 60_000, 0) == {:error, :no_paks}
      assert Battle.use_ability(b, 0, 7, 1_075, 60_000, -5_000) == {:error, :no_paks}
      {b, _} = Battle.give(b, 0, 5_000)
      {b, _} = Battle.use_ability(b, 0, 7, 1_075, 60_000, 0)
      assert Battle.paks(b, 0) == 3_925
      assert Battle.use_ability(b, 0, 7, 1_075, 60_000, 59_999) == {:error, :cooldown}
      assert {_, _} = Battle.use_ability(b, 0, 7, 1_075, 60_000, 60_000)

      assert Battle.use_ability(state(Battle.plug_destroyed(b, 0, 7)), 0, 7, 1, 1, 90_000) ==
               {:error, :destroyed}
    end

    test "the spell of an ability is that of the team, the tier and, for guards, the side of the base" do
      b = battle()
      # Orbital Laser: Red 40615, 52304, 52305; Blue 40557, ...
      assert Battle.ability(b, 0, 7) == 40_615
      assert Battle.ability(b, 1, 7) == 40_557
      {up, _} = Battle.upgrade(state(Battle.give(b, 0, 5_000)), 0, 7)
      assert Battle.ability(up, 0, 7) == 52_304

      # Reinforcements: "Red South" and "Blue North" on plot 2, "Red North" and "Blue South" on plot 6.
      assert Battle.ability(b, 0, 2) == 53_757
      assert Battle.ability(b, 1, 2) == 53_766
      assert Battle.ability(b, 0, 6) == 46_517
      assert Battle.ability(b, 1, 6) == 46_612
      # A Silo has none, a destroyed plug offers none.
      assert Battle.ability(b, 0, 5) == nil
      indexes = fn b -> Enum.map(Battle.abilities(b, 0), & &1.index) end
      assert indexes.(b) == [2, 6, 7, 8]
      assert indexes.(state(Battle.plug_destroyed(b, 0, 7))) == [2, 6, 8]
    end
  end

  test "a team has one boss at a time, sends it out and back, and pays for its death" do
    b = battle()
    assert Battle.direct_boss(b, 0) == {:error, :no_boss}
    # (The zone's clock can be negative.)
    assert Battle.may_summon(b, 0, -5_000) == :ok
    {b, [{:boss, 0, :summoned}]} = Battle.summon_boss(b, 0, 1, 0)
    assert Battle.summon_boss(b, 0, 1, 0) == {:error, :boss_out}
    assert {_, [{:boss, 1, :summoned}]} = Battle.summon_boss(b, 1, 2, 0)
    {b, [{:boss, 0, :sent}]} = Battle.direct_boss(b, 0)
    {b, [{:boss, 0, :returned}]} = Battle.direct_boss(b, 0)
    {b, events} = Battle.boss_died(b, 0)
    assert {:boss, 0, :dead} in events
    assert Battle.energy(b, 0) == 144_000 - 4_320
    assert Battle.summon_boss(b, 0, 1, 899_999) == {:error, :cooldown}
    assert {_, _} = Battle.summon_boss(b, 0, 1, 900_000)

    assert Battle.summon_boss(state(Battle.plug_destroyed(b, 0, 8)), 0, 1, 900_000) ==
             {:error, :no_summoner}
  end

  test "every plug has its ground on each plot that takes it, with a place of its own for each of its guards" do
    for {_team, side} <- Data.battle().sides,
        {index, plot} <- side.plots,
        plug <- plugs(plot.kind) do
      ground = Data.battle_ground(plug, plot.socket_id)
      assert %{floor: floor, posts: posts} = ground, "plug #{plug} on plot #{index}"
      assert abs(floor - elem(plot.position, 1)) < 6.5, "plug #{plug} on plot #{index}: #{floor}"

      count = Data.battle_plug(plug).stationed
      assert count == 0 or length(posts) >= count, "plug #{plug} on plot #{index}"

      for {dx, y, dz} <- posts,
          do: assert(:math.sqrt(dx * dx + dz * dz) < 21 and abs(y - floor) <= 4.0)

      for {x, _, z} = a <- posts,
          {u, _, w} = b <- posts,
          a != b,
          do: assert(:math.sqrt((x - u) ** 2 + (z - w) ** 2) > 2.0)
    end
  end

  defp plugs(kind),
    do: for(id <- 300..510, plug = Data.battle_plug(id), plug.kind == kind, do: id)
end
