defmodule BezgelorWorld.Scripts.Winterfest.FerrisWheel do
  @moduledoc """
  The Ferris Wheel Heights: the outdoor slank station of the SuperMall in the Sky (public event
  679, world 3094).

  The Ferris Wheel Heights is one of the mall's stations: `run.stations` holds its two steps and
  `run.finished` its id, so a run draws it and plays it in its drawn place (`BezgelorWorld.PublicEvent.Run`).
  Its first step is the gather, "Everyone gather outside at the Ferris Wheel Heights" (`4567`), a
  Main objective of the client's own, like the Bargain Basement's gather. It opens when the run
  comes to it, after the stations drawn before it. When the group has gathered at its marker, the
  station opens its three objectives: the Festive Slank Nests (`4488`, optional, 140 s), the
  unique Mall Slank (`4489`, optional, 60 s) and the slanks (`4566`, count 20, the station's completing
  step): the Festive Slanks the instance places, and the Nest Slanks a destroyed nest lets out
  (`BezgelorWorld.Scripts.Winterfest.FerrisSlanks`; no Nest Slank stands in the instance). They are opened here, at the marker, rather than with the run, so the
  group gets the whole of the station's window from the moment it arrives: the two timers are the
  client's own.

  The captures are the run's `abilities`: the Festive Catcher (Spell4 77191, the client's
  "Festive Slank PO4478 - Throw") credits the capture step on a Festive Slank or a Nest Slank, and
  the Mall Slank's own objective on the unique Mall Slank, once for each slank (`once_per_unit`; the net
  that holds it is `BezgelorWorld.Scripts.Winterfest.FerrisNet`). A nest is destroyed by pressing it: the
  nests carry their own activate spell (Spell4 83573, "Slank Nests - Activate"), so the zone casts
  it and the nests' objective, the client's ActivateTargetGroup row on TargetGroup 12343, counts
  the unit through the ordinary activation. Its DespawnUnit row takes the destroyed nest out of
  the world, so no nest counts twice.
  """
  use BezgelorWorld.Script, map: 3094

  alias BezgelorWorld.Script.Context

  @event 679
  # The station's gather step, and the objectives it opens once the group is there.
  @gather 4567
  @station [4566, 4488, 4489]
  # The captures (the completing step), the nests (4488) and the unique Mall Slank (4489).
  @captures 4566
  @nests 4488
  @mall_slank 4489

  # Papa Phineas, the mall's announcer (creature 68307), and his lines at the station's moments (the
  # recordings' Ferris Wheel section: the gather, the start, a bonus lost or made, and the end).
  @announcer 68_307

  @impl true
  def on_load(_ctx), do: {[], fresh()}

  @impl true
  def on_public_event_objective(@event, id, status, _count, ctx) do
    s = station_state(ctx)
    # A new run's gather opens: the station's statuses and lines start again.
    s = if id == @gather and status == :active, do: fresh(), else: s
    st = Map.put(s.status, id, status)
    {lines, said} = lines_for(id, status, st, s.said)

    activate =
      if id == @gather and status == :succeeded,
        do: for(o <- @station, do: {:public_event, :activate, @event, o}),
        else: []

    {activate ++ Enum.map(lines, &say/1), %{s | status: st, said: said}}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  defp say(line), do: {:talking_head, :players, {:text, line, @announcer}}

  defp fresh, do: %{status: %{}, said: MapSet.new()}

  defp station_state(ctx), do: Context.state(ctx) || fresh()

  # The line a moment says, once per run: the gather opens, the gather succeeds (the start, two
  # lines), a bonus is lost or made, and the captures end the station with the line the bonuses name.
  defp lines_for(@gather, :active, _st, said), do: once(said, [636_229])
  defp lines_for(@gather, :succeeded, _st, said), do: once(said, [636_230, 636_231])
  defp lines_for(@mall_slank, :failed, _st, said), do: once(said, [636_232])
  defp lines_for(@mall_slank, :succeeded, _st, said), do: once(said, [636_241])
  defp lines_for(@nests, :failed, _st, said), do: once(said, [636_233])
  defp lines_for(@nests, :succeeded, _st, said), do: once(said, [636_242])
  defp lines_for(@captures, :succeeded, st, said), do: once(said, [end_line(st)])
  defp lines_for(_id, _status, _st, said), do: {[], said}

  # The end: 636234 with neither bonus, 636236 with the nests, 636235 with the Mall Slank, 636239 with both.
  defp end_line(st) do
    case {st[@nests] == :succeeded, st[@mall_slank] == :succeeded} do
      {true, true} -> 636_239
      {true, false} -> 636_236
      {false, true} -> 636_235
      {false, false} -> 636_234
    end
  end

  defp once(said, lines) do
    fresh = Enum.reject(lines, &MapSet.member?(said, &1))
    {fresh, Enum.reduce(fresh, said, &MapSet.put(&2, &1))}
  end
end
