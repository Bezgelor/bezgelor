defmodule BezgelorWorld.Shiphand.FragmentZeroOneByOneTest do
  @moduledoc """
  They Came from Fragment Zero!: a group that runs ahead, or passes an airlock one after the other, loses nothing.

  "Follow the Life-Overseer projections" (4426, 4429) are 1 m markers inside the two wings (WorldLocation2 48711 and 48712,
  counted within 5 m). A group that ran past one stood in the wing with the wing's own steps closed. Xenobite Eggs smashed
  meanwhile counted for nothing ("Smash Xenobite Eggs", 4632, asks for 30 and 40 stand). The steps at the airlocks (4427,
  4429, 4418) also wanted every member within 5 m at the same look.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorCore.AI
  alias BezgelorWorld.Scripts.FragmentZero

  @event 680
  @incubation_complex 4625
  # A room of the Biomatics Chamber (WorldZone 4622).
  @biomatics_room 4630
  @eggs [68_811, 68_812]
  # Beyond the airlock's inner door, more than 5 m from every marker of the steps tested here.
  @inside {9_640.0, -767.6, -6_100.0}

  # A group of `size` in the ambush's place, with "Follow the projections" to the first wing open.
  defp group(size, id) do
    zone = shiphand_zone(FragmentZero, FragmentZero.Event, @event)

    players =
      for n <- 1..size, do: enter_sturdy(zone, connection(), position: wl(48_725), id: id + n)

    flush()

    assert eventually(fn -> match?(%{members: ^size}, event(zone, @event)) end, 5_000)

    for oid <- [4397, 4422, 4425], do: advance(zone, @event, oid, 8)
    await_status(zone, @event, 4426, :active)
    assert eventually(fn -> count_of(zone, 68_811) + count_of(zone, 68_812) == 31 end, 10_000)
    {zone, players}
  end

  defp count(zone, oid), do: objective(zone, @event, oid).count

  test "a player in the first wing who passed the marker by has followed the projections" do
    {zone, [player]} = group(1, 7_800)
    assert AI.distance(@inside, wl(48_711)) > 15.0
    assert AI.distance(@inside, wl(48_521)) > 15.0

    move(zone, player, @inside)
    Process.sleep(1_200)
    assert %{status: :active} = objective(zone, @event, 4426)

    Instance.zone_entered(zone, player, @incubation_complex)
    await_status(zone, @event, 4426, :succeeded, 5_000)
    await_status(zone, @event, 4421, :succeeded, 5_000)
    await_status(zone, @event, 4632, :active, 5_000)
  end

  test "eggs smashed before their step opens count when it opens" do
    {zone, [player]} = group(1, 7_810)
    [first, second] = Enum.map(@eggs, &count_of(zone, &1))
    assert first > 0 and first < 30 and first + second == 31

    kill_all(zone, [68_811])
    assert eventually(fn -> alive_of(zone, 68_811) == 0 end, 5_000)
    assert %{status: :inactive} = objective(zone, @event, 4632)

    Instance.zone_entered(zone, player, @incubation_complex)
    await_status(zone, @event, 4632, :active, 5_000)
    assert count(zone, 4632) == first

    kill_all(zone, [68_812])
    await_status(zone, @event, 4632, :succeeded, 5_000)
  end

  test "two players who pass the first wing's airlock one after the other have both returned to it" do
    {zone, [one, other]} = group(2, 7_820)
    for oid <- [4426, 4421, 4423, 4449, 4450, 4424], do: advance(zone, @event, oid)
    await_status(zone, @event, 4427, :active)

    move(zone, one, wl(48_717))
    assert eventually(fn -> count(zone, 4427) == 1 end, 5_000)
    move(zone, one, wl(48_725))
    # (longer than the server's look, once a second)
    Process.sleep(2_200)
    assert %{status: :active, count: 1} = objective(zone, @event, 4427)

    move(zone, other, wl(48_717))
    await_status(zone, @event, 4427, :succeeded, 5_000)
  end

  test "the second wing's step waits for the last of the group, wherever the others stand in the wing" do
    {zone, [one, other]} = group(2, 7_830)
    # (a step of the whole group needs a count for each of the two)
    for oid <- [4426, 4421, 4423, 4449, 4450, 4424], do: advance(zone, @event, oid, 8)
    await_status(zone, @event, 4427, :active)
    for player <- [one, other], do: move(zone, player, wl(48_717))
    await_status(zone, @event, 4427, :succeeded, 5_000)
    await_status(zone, @event, 4429, :active)

    Instance.zone_entered(zone, one, @biomatics_room)
    assert eventually(fn -> count(zone, 4429) == 1 end, 5_000)
    Process.sleep(2_200)
    assert %{status: :active, count: 1} = objective(zone, @event, 4429)

    Instance.zone_entered(zone, other, @biomatics_room)
    await_status(zone, @event, 4429, :succeeded, 5_000)
    await_status(zone, @event, 4420, :succeeded, 5_000)
  end

  test "who has left the expedition no longer counts, and the rest of the group is enough" do
    {zone, [one, other]} = group(2, 7_840)
    for oid <- [4426, 4421, 4423, 4449, 4450, 4424], do: advance(zone, @event, oid)
    await_status(zone, @event, 4427, :active)

    move(zone, one, wl(48_717))
    assert eventually(fn -> count(zone, 4427) == 1 end, 5_000)
    Instance.leave(zone, one)
    assert eventually(fn -> event(zone, @event).members == 1 end, 5_000)
    Process.sleep(2_200)
    assert %{status: :active, count: 0} = objective(zone, @event, 4427)

    move(zone, other, wl(48_717))
    await_status(zone, @event, 4427, :succeeded, 5_000)
  end
end
