defmodule BezgelorWorld.Shiphand.FragmentZeroHugoTest do
  @moduledoc """
  They Came from Fragment Zero!: "Continue the search for Captain Hugo" (objective 4430) and "Search inside the
  Life-Overseer's Creche for Captain Hugo" (4443) are done once every member of the group is inside the Creche, so that the
  Life-Overseer's defeat (4444) counts and Captain Hugo (4445) can be freed.

  Report 2912 (GitHub #2439): the Life-Overseer was dead, the player stood 7 m from Hugo, and nothing could be done with him.
  Both steps counted only when all stood within 5 m of a 1 m marker (WorldLocation2 48713, and 48680 36 m before the
  Life-Overseer) at the same look. A group that did not could kill him with 4444 closed, and 4445 never opened.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.FragmentZero

  @event 680
  @life_overseer 67_522
  @hugo 67_961
  # WorldZone 4623 "Life-Overseer's Creche", the parent of its rooms 4632-4635.
  @creche 4623
  @markers [48_713, 48_680]
  @report_position {9_596.3, -817.0, -6_518.2}

  # The run up to the way to the Creche (4418 "Return" open), the earlier steps advanced (not what is tested here).
  defp to_the_way_back do
    zone = shiphand_zone(FragmentZero, FragmentZero.Event, @event)
    player = enter_sturdy(zone, connection(), position: wl(48_725), character: [level: 8])
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    for id <- [4397, 4422, 4425], do: advance(zone, @event, id, 8)
    await_status(zone, @event, 4426, :active)
    move(zone, player, wl(48_711))
    await_status(zone, @event, 4426, :succeeded)

    for wing <- [[4421, 4423, 4449, 4450, 4424, 4427], [4429, 4420, 4417, 4432]] do
      for id <- wing, do: advance(zone, @event, id)
      await_status(zone, @event, List.last(wing), :succeeded)
    end

    await_status(zone, @event, 4418, :active)
    {zone, player}
  end

  defp to_the_creche do
    {zone, player} = to_the_way_back()
    move(zone, player, wl(48_657))
    await_status(zone, @event, 4418, :succeeded)
    await_status(zone, @event, 4430, :active)
    assert eventually(fn -> alive_of(zone, @life_overseer) == 1 end, 10_000)
    {zone, player}
  end

  # Through the Creche's rooms to the Life-Overseer as the client reports them, by the client's own markers in them, never
  # near the marker of either step.
  defp past_the_markers(zone, player) do
    for {room, marker} <- [
          {4633, 48_530},
          {4634, 48_664},
          {4634, 48_531},
          {4635, 48_663}
        ] do
      for step <- @markers, do: assert(distance(wl(marker), wl(step)) > 15.0)
      Instance.zone_entered(zone, player, room)
      move(zone, player, wl(marker))
      Process.sleep(1_200)
    end
  end

  test "a player who passes both markers by defeats the Life-Overseer and frees Captain Hugo" do
    {zone, player} = to_the_creche()
    past_the_markers(zone, player)
    await_status(zone, @event, 4430, :succeeded, 5_000)
    await_status(zone, @event, 4443, :succeeded, 5_000)
    assert %{status: :active} = objective(zone, @event, 4444)

    kill_all(zone, [@life_overseer])
    await_status(zone, @event, 4444, :succeeded, 5_000)
    await_status(zone, @event, 4445, :active, 5_000)

    # From where the player of the report stood, over to Hugo and the use of him.
    move(zone, player, @report_position)
    [hugo] = creatures_of(zone, @hugo, @report_position, 20.0)
    move(zone, player, hugo.entity.position)
    Process.sleep(200)
    flush()
    Instance.activate_unit(zone, player, hugo.entity.guid, :cast, 1)
    await_status(zone, @event, 4445, :succeeded, 6_000)
    await_status(zone, @event, 4446, :active, 5_000)
  end

  # The client's rows of both steps have no count (type 6): they want every member. One who stays behind holds them, and what the
  # others did is not lost: the kill is kept, and everything opens when the last one comes in, wherever the others are by then.
  test "a member still outside holds both steps; when they come in, the Life-Overseer's defeat counts and Hugo opens" do
    {zone, player} = to_the_creche()

    behind =
      enter_sturdy(zone, connection(), position: wl(48_657), id: 7_722, character: [level: 8])

    assert eventually(fn -> match?(%{members: 2}, event(zone, @event)) end, 3_000)

    past_the_markers(zone, player)
    assert %{status: :active, count: 1} = objective(zone, @event, 4430)
    kill_all(zone, [@life_overseer])
    assert eventually(fn -> alive_of(zone, @life_overseer) == 0 end, 5_000)
    move(zone, player, @report_position)
    Process.sleep(1_200)
    assert %{status: :active} = objective(zone, @event, 4430)

    for step <- [4443, 4444, 4445],
        do: assert(%{status: :inactive} = objective(zone, @event, step))

    Instance.zone_entered(zone, behind, 4633)
    for step <- [4430, 4443, 4444], do: await_status(zone, @event, step, :succeeded, 5_000)
    await_status(zone, @event, 4445, :active, 5_000)
  end

  test "both steps count in any room of the Creche: they are all WorldZone 4623's" do
    zones = BezgelorWorld.PublicEvent.Definitions.get(@event).enter_zones
    assert %{4430 => @creche, 4443 => @creche} = zones

    for room <- 4632..4635 do
      assert {:ok, %{parent_zone_id: @creche}} = BezgelorData.get_zone(room)
    end
  end

  test "control: before the first of the steps opens, being inside the Creche does nothing" do
    {zone, player} = to_the_way_back()
    Instance.zone_entered(zone, player, 4635)
    move(zone, player, @report_position)
    Process.sleep(1_500)

    for step <- [4430, 4443, 4445],
        do: assert(%{status: :inactive} = objective(zone, @event, step))
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
