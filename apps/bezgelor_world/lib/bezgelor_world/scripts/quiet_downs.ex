defmodule BezgelorWorld.Scripts.QuietDowns do
  @moduledoc """
  Quiet Downs (world 3044, `Map\\ShadesEveInstance`, public event 597): the Shade's Eve mission for one to five players, entered
  by the Mysterious Portals of Thayd and Illium while the live event is on (`designed_live_events.json`).

  The client's event tells three stories of the same town, and a vote picks one. This is the one in which the group is made
  welcome: the gatekeeper lets them in, the mayor has each of four errands done, everyone gathers for a toast, and the drink
  puts them in a bunker under the town. Behind its door lies the laboratory all three stories end in: 22 cultists, then the
  morgue with Jack Shade, then the way out behind the Angel.

  The run is a shiphand in its shape (`BezgelorWorld.Scripts.Shiphand`): its order is the definition of event 597
  (`public_event_definitions.json`), its units, doors, moves and the Angel's walk are `instances/quiet-downs.json`. What is
  designed is listed in docs/design/designed-values.md, "Quiet Downs".
  """
  use BezgelorWorld.Scripts.Shiphand, world: 3044, event: 597, name: "Quiet Downs"
end

defmodule BezgelorWorld.Scripts.QuietDowns.Event do
  @moduledoc "Public event 597: each phase's units come in as its step begins (`BezgelorWorld.Scripts.Shiphand.phase/3`)."
  use BezgelorWorld.Scripts.Shiphand.Phases, world: 3044, event: 597
end

defmodule BezgelorWorld.Scripts.QuietDowns.Doors do
  @moduledoc "The town's gate and the morgue's door (`BezgelorWorld.Scripts.Shiphand.Doors`)."
  use BezgelorWorld.Scripts.Shiphand.Doors, world: 3044
end

defmodule BezgelorWorld.Scripts.QuietDowns.Errand do
  @moduledoc """
  "Germinating Concern" (9705 for the Exiles, 9706 for the Dominion): its last step, to look into the town, is done when the run is
  won. The client's rows name no unit or place for it, so nothing but this script does it. A player who holds neither quest, or only
  one of them, is not touched by the other's objective.
  """
  use BezgelorWorld.Script, map: 3044, objectives: [18_629, 18_630]

  @event 597
  @steps [18_629, 18_630]

  @impl true
  def on_public_event_finish(@event, :success, _ctx),
    do: for(step <- @steps, do: {:advance_objective, :players, step, 1})

  def on_public_event_finish(_event, _result, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.QuietDowns.Plague do
  @moduledoc """
  The plague on the way out. While the group follows the Angel (objective 2841), the client's hazard (Creature2 63134 with Spell4
  72857, a circle of 3.5 m) stands on each of the 20 markers along both sides of the hall, and leaves the middle free. Whoever
  a circle catches loses the optional objective 2844 for the group. They go when the event ends.
  """
  use BezgelorWorld.Script, map: 3044

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  @event 597
  @flee 2841
  @untouched 2844

  @hazard 63_134
  @plague 72_857
  # Two rows from the corridor to the stairs (WorldLocation2).
  @markers Enum.to_list(47_845..47_854) ++ Enum.to_list(48_165..48_174)
  # The circle strikes twice a second (designed): it is a field one runs through, not a single blow.
  @repeat_ms 500
  # LocalizedText: the plague is coming.
  @warning 623_171
  # Faction2 "Hates Player", as the cultists'.
  @hostile 218
  @level 50

  @impl true
  def on_load(_ctx), do: {[], %{spread: false}}

  # (an objective says `active` again on every count it makes)
  @impl true
  def on_public_event_objective(@event, @flee, :active, _count, ctx) do
    if (state(ctx) || %{})[:spread],
      do: :ok,
      else: {[warning() | Enum.flat_map(@markers, &spread/1)], %{spread: true}}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_creature_spell(%{creature_id: @hazard}, @plague, hit, ctx) do
    if Enum.any?(hit, &(Context.player(ctx, &1) != nil)),
      do: [{:public_event, :fail, @event, @untouched}],
      else: :ok
  end

  def on_creature_spell(_caster, _spell4_id, _hit, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, _result, _ctx),
    do: for(marker <- @markers, do: {:despawn, {:spawned, {:plague, marker}}})

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  defp warning,
    do: {:packet, :players, ServerStoryPanelCustomShow.new(:urgent, @warning, duration_ms: 5_000)}

  defp spread(marker) do
    {:ok, at} = BezgelorData.get_world_location(marker)
    unit = {:spawned, {:plague, marker}}

    [
      {:spawn, @hazard, {at.position0 / 1, at.position1 / 1, at.position2 / 1},
       %{tag: {:plague, marker}, faction: @hostile, level: @level}},
      {:set_flags, unit,
       %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
      {:auto_attack, unit, false},
      {:cast, unit, @plague, :self, [repeat_ms: @repeat_ms, quiet_repeats: true]}
    ]
  end
end
