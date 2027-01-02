defmodule BezgelorWorld.Shiphand.FragmentZeroEarlyKillsTest do
  @moduledoc """
  They Came from Fragment Zero!: the three prototypes (Alpha 67526, Beta 67527, Delta 67528) stand from
  the airlock on, but their kill objectives (4423, 4449, 4450) open only after "Search inside the
  Incubation Complex" (4421). A prototype killed before then counted for nothing and does not come back,
  so the step could never be finished and the expedition was lost (reports 1720, 1859; in production 30
  runs ended with the search done and a prototype objective open, the prototypes dead).

  A prototype kill that comes before its objective opens now counts when the objective opens
  (definition key `early_kills`, event 680 lists the three).
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.FragmentZero

  @event 680
  @prototypes [4423, 4449, 4450]

  defp zone, do: shiphand_zone(FragmentZero, FragmentZero.Event, @event)

  # The run up to the airlock, as in fragment_zero_jo_test, with no zone report: the search 4421 stays closed.
  defp to_the_airlock do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_731)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    for id <- [4397, 4422, 4425], do: advance(zone, @event, id, 8)
    await_status(zone, @event, 4426, :active)
    assert eventually(fn -> count_of(zone, 67_966) == 1 and count_of(zone, 67_526) == 1 end, 10_000)

    move(zone, player, wl(48_711))
    await_status(zone, @event, 4426, :succeeded)
    {zone, player}
  end

  test "the definition lists the three prototype objectives, Project \"Matron\", the Life-Overseer and the eggs" do
    early_kills = BezgelorWorld.PublicEvent.Definitions.get(@event).early_kills
    assert Enum.sort(early_kills) == Enum.sort([4417, 4444, 4632 | @prototypes])
  end

  test "prototypes killed before their step opens count when it opens" do
    {zone, player} = to_the_airlock()

    for id <- @prototypes, do: assert(%{status: :inactive} = objective(zone, @event, id))
    kill_all(zone, [67_526, 67_527, 67_528])
    for id <- @prototypes, do: assert(%{status: :inactive} = objective(zone, @event, id))

    # The group walks back past the marker of the search: it is done, and the prototype steps open.
    move(zone, player, wl(48_521))
    await_status(zone, @event, 4421, :succeeded, 5_000)
    for id <- @prototypes, do: await_status(zone, @event, id, :succeeded, 5_000)
  end
end
