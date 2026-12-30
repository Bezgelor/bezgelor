defmodule BezgelorWorld.Housing.ExpeditionEntryTest do
  @moduledoc """
  The way into a housing plot's expedition and back (`BezgelorWorld.Housing.Expeditions`, `Housing.PlotReturn`), from the plug on the
  plot to the instanced map and out again, with real characters in the real residence and expedition zones: the owner, a visitor and
  a group; the level of the run; the place each player comes back to, also after a log out; and what a run that has ended leaves.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.{Housing, Instances}
  alias BezgelorWorld.Housing.Expeditions
  alias BezgelorWorld.Test.{ExpeditionRun, PlotPlayer, PlugHome}

  # A 2x2 plot would do as well; the plugs of the expeditions are 1x1.
  @plot 2
  @open 625
  @house 1229
  @cave 1895

  setup do
    PlugHome.build_fast()
    :ok
  end

  # `owner` at home with the plug of `expedition` on its plot, and the plug's portal.
  defp home_with(expedition, owner) do
    PlotPlayer.log_in(owner)
    PlotPlayer.house(owner, ["home"])
    {@house, _} = key = PlotPlayer.zone(owner)
    PlotPlayer.house(owner, ["plug", "#{@plot}", "#{expedition.plug}", "2"])
    wait_until(fn -> length(PlugHome.nodes(key, @plot)) == 1 end, 5_000)
    [portal] = PlugHome.nodes(key, @plot)
    {key, portal}
  end

  # A step from outside the portal into it.
  defp walk_in(player, %{position: {x, y, z}}) do
    PlotPlayer.go(player, {x + 12.0, y, z})
    PlotPlayer.go(player, {x, y - 1.0, z})
  end

  defp wait_for_zone(player, world) do
    ExpeditionRun.until(
      fn -> match?({^world, _}, PlotPlayer.zone(player)) end,
      20_000,
      fn ->
        "not in #{world}: in #{inspect(PlotPlayer.zone(player))} at #{inspect(PlotPlayer.position(player))}"
      end
    )

    PlotPlayer.zone(player)
  end

  defp run_of({world, id}), do: Enum.find(Instances.list(), &(&1.key == {world, id}))
  defp level_of(key), do: :sys.get_state(PlotPlayer.zone_pid(key)).zone_data.instance.level

  defp near!(player, {x, y, z}, reach \\ 1.5) do
    {px, py, pz} = PlotPlayer.position(player)
    d = :math.sqrt((px - x) ** 2 + (py - y) ** 2 + (pz - z) ** 2)

    assert d <= reach,
           "the player is #{Float.round(d, 1)} m from #{inspect({x, y, z})}, at #{inspect({px, py, pz})}"
  end

  test "each expedition's plug stands its portal, which leads into its map; the map's way out is a way out" do
    for e <- Expeditions.all() do
      creature = e.entrance.creature

      assert {:ok, %{direction: :enter, world_id: world, levels: levels}} =
               Instances.portal(creature)

      assert world == e.world, e.name
      # (the client's own row of the portal asks for no more than the level the plug is sold at)
      assert match?(nil, levels) or elem(levels, 0) <= 50
      assert Instances.Rules.party_levels(e.world), "#{e.name}: no level.party in its document"
      assert Instances.Rules.kind(e.world) == :expedition

      exits =
        for {id, %{direction: :exit, world_id: ^world}} <- BezgelorData.Instances.portals(),
            do: id

      assert exits != [], "#{e.name}: no way out"
      for id <- exits, do: assert({:ok, %{direction: :exit}} = Instances.portal(id))
    end
  end

  test "each expedition is entered from its plug: Mayday's hatch is used, the others are walked into" do
    for e <- Expeditions.all() do
      owner = PlotPlayer.new(50)
      {home, portal} = home_with(e, owner)

      if e.name == "Mayday" do
        walk_in(owner, portal)
        Process.sleep(1_000)
        assert PlotPlayer.zone(owner) == home

        # (its use opens a window of the client's)
        ExpeditionRun.win(
          %{
            key: home,
            pid: PlotPlayer.zone_pid(home),
            player: owner,
            guid: PlotPlayer.session(owner).entity_guid
          },
          %{
            entity: %{
              guid: portal.guid,
              position: portal.position,
              creature_id: portal.creature_id
            }
          }
        )
      else
        walk_in(owner, portal)
      end

      key = wait_for_zone(owner, e.world)
      leave_by_the_way_out(owner, key, e)
      wait_for_zone(owner, @house)
      assert PlotPlayer.zone(owner) == home, e.name
    end
  end

  # Out through the unit the map has for it: a vortex is walked into, along the floor below it; a panel is used, and
  # opens a window of the client's.
  defp leave_by_the_way_out(player, key, e) do
    [way] =
      for w <- BezgelorData.Instances.for_world(e.world)["entrances"],
          w["kind"] == "exit_portal",
          do: w

    # (a first step: whoever stands in a portal at their first step has just arrived in it)
    {x, y, z} = start_of(e.world)
    PlotPlayer.go(player, {x + 0.5, y, z})

    run = %{
      key: key,
      pid: PlotPlayer.zone_pid(key),
      player: player,
      guid: PlotPlayer.session(player).entity_guid
    }

    case way["triggers"] do
      [_ | _] = triggers ->
        %{"position" => [x, y, z]} = Enum.at(triggers, div(length(triggers), 2))
        PlotPlayer.go(player, {x, y, z})

      nil ->
        [panel] = ExpeditionRun.await_units(run, way["creature_id"])
        ExpeditionRun.win(run, panel)
    end
  end

  defp start_of(world) do
    [[x, y, z]] =
      for %{"kind" => "start", "position" => at} <-
            BezgelorData.Instances.for_world(world)["entrances"],
          do: at

    {x, y, z}
  end

  test "the owner walks in alone, at their own level, and comes back to where they stood on the plot" do
    [%{world: @cave} = cave | _] = Expeditions.all()
    owner = PlotPlayer.new(17)
    {home, portal} = home_with(cave, owner)

    {x, y, z} = portal.position
    walk_in(owner, portal)
    {@cave, run} = key = wait_for_zone(owner, @cave)

    assert %{owner: {:solo, _}, level: 17} = run_of(key)
    assert level_of(key) == 17

    for {_, c} <- :sys.get_state(PlotPlayer.zone_pid(key)).zone_creatures.creatures,
        do: assert(c.entity.level == 17)

    # The place in the open world is still the one the owner went home from.
    assert %{world_id: @open} = PlotPlayer.session(owner).instance_return

    PlotPlayer.exit(owner)
    assert PlotPlayer.zone(owner) == home
    near!(owner, {x, y - 1.0, z})

    # In the portal, and not taken through it again; once out of it and in, the same run waits.
    Process.sleep(300)
    assert PlotPlayer.zone(owner) == home
    walk_in(owner, portal)
    assert wait_for_zone(owner, @cave) == {@cave, run}

    # And from the house the way out is the open world, as before.
    PlotPlayer.exit(owner)
    assert PlotPlayer.zone(owner) == home
    PlotPlayer.exit(owner)
    assert PlotPlayer.zone(owner) == {@open, 1}
  end

  test "a visitor has a run of their own, comes back to the owner's plot, and to the open world when it is private by then" do
    [cave | _] = Expeditions.all()
    owner = PlotPlayer.new(50)
    visitor = PlotPlayer.new(9)
    {home, portal} = home_with(cave, owner)
    PlotPlayer.house(owner, ["privacy", "public"])
    PlotPlayer.log_in(visitor)
    PlotPlayer.house(visitor, ["visit", owner.character.name])
    assert PlotPlayer.zone(visitor) == home

    walk_in(owner, portal)
    theirs = wait_for_zone(owner, @cave)
    walk_in(visitor, portal)
    own = wait_for_zone(visitor, @cave)
    assert own != theirs
    assert level_of(theirs) == 50
    # (the lowest level the cave's creatures are made for)
    {lowest, _} = Instances.Rules.party_levels(@cave)
    assert level_of(own) == max(9, lowest)

    PlotPlayer.exit(visitor)
    assert PlotPlayer.zone(visitor) == home

    walk_in(visitor, portal)
    assert wait_for_zone(visitor, @cave) == own

    {:ok, private} =
      BezgelorDb.Housing.update(BezgelorDb.Housing.get_by_owner(owner.character.id).id, %{
        privacy_level: 3
      })

    refute Housing.may_visit?(private, visitor.character)
    PlotPlayer.exit(visitor)
    assert PlotPlayer.zone(visitor) == {@open, 1}
  end

  test "a group shares one run, at the level of its lowest member; each comes back to their own place" do
    [cave | _] = Expeditions.all()
    owner = PlotPlayer.new(50)
    friend = PlotPlayer.new(23)
    {home, portal} = home_with(cave, owner)
    PlotPlayer.house(owner, ["privacy", "public"])
    PlotPlayer.log_in(friend)
    PlotPlayer.house(friend, ["visit", owner.character.name])
    assert PlotPlayer.zone(friend) == home
    ids = [owner.character.id, friend.character.id]
    group = Groups.form_group(ids, owner.character.id)
    assert group
    assert Enum.sort(Groups.members(owner.character.id)) == Enum.sort(ids)

    walk_in(owner, portal)
    key = wait_for_zone(owner, @cave)
    assert level_of(key) == 23
    zone = PlotPlayer.zone_pid(key)

    davon = fn ->
      :sys.get_state(zone).zone_creatures.creatures
      |> Map.values()
      |> Enum.find(&(&1.entity.creature_id == 39_215))
    end

    wait_until(fn -> davon.() end, 10_000)
    alone = davon.().entity.max_health

    # A second player comes: what is there gets stronger. It leaves: as before.
    walk_in(friend, portal)
    assert wait_for_zone(friend, @cave) == key
    assert_in_delta davon.().entity.max_health, alone * Expeditions.health_scale(2), 1.0
    PlotPlayer.exit(friend)
    assert PlotPlayer.zone(friend) == home
    assert_in_delta davon.().entity.max_health, alone, 1.0
    assert PlotPlayer.zone(owner) == key
  end

  test "who logs out in a run is in it again at the next log in, with the plot to go back to; when it has gone, at the plot" do
    [cave | _] = Expeditions.all()
    owner = PlotPlayer.new(50)
    {home, portal} = home_with(cave, owner)
    walk_in(owner, portal)
    key = wait_for_zone(owner, @cave)
    owner = owner |> PlotPlayer.log_out() |> PlotPlayer.log_in()
    assert PlotPlayer.zone(owner) == key
    PlotPlayer.exit(owner)
    assert PlotPlayer.zone(owner) == home

    walk_in(owner, portal)
    key = wait_for_zone(owner, @cave)
    owner = PlotPlayer.log_out(owner)
    Instances.force_reset(key)
    PlotPlayer.log_in(owner)
    assert PlotPlayer.zone(owner) == home
    {x, y, z} = portal.position
    near!(owner, {x, y - 1.0, z})
    assert BezgelorDb.HousingExpeditions.get_return(owner.character.id) == nil
  end

  test "a run that has ended is not entered again once it is empty: a new one begins, and counts to the limit" do
    [cave | _] = Expeditions.all()
    owner = PlotPlayer.new(50)
    {home, portal} = home_with(cave, owner)
    walk_in(owner, portal)
    first = wait_for_zone(owner, @cave)

    # Left before its end, it waits.
    PlotPlayer.exit(owner)
    walk_in(owner, portal)
    assert wait_for_zone(owner, @cave) == first

    Instances.finished(first)
    PlotPlayer.exit(owner)
    assert PlotPlayer.zone(owner) == home
    walk_in(owner, portal)
    second = wait_for_zone(owner, @cave)
    assert second != first

    # Ten new runs in an hour are all a character has.
    {most, _} = Instances.Rules.creation_limit()

    for _ <- 3..most do
      Instances.finished(PlotPlayer.zone(owner))
      PlotPlayer.exit(owner)
      walk_in(owner, portal)
      wait_for_zone(owner, @cave)
    end

    last = PlotPlayer.zone(owner)
    Instances.finished(last)
    PlotPlayer.exit(owner)
    walk_in(owner, portal)
    Process.sleep(500)
    assert PlotPlayer.zone(owner) == home
  end

  test "health and damage by the number of players" do
    assert Expeditions.health_scale(1) == 1.0
    assert Expeditions.health_scale(0) == 1.0
    assert_in_delta Expeditions.health_scale(5), 3.8, 1.0e-6
    assert Expeditions.health_scale(8) == Expeditions.health_scale(5)
    assert Expeditions.damage_scale(1) == 1.0
    assert Expeditions.damage_scale(5) > Expeditions.damage_scale(2)
  end
end
