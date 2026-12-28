defmodule BezgelorWorld.Scripts.Winterfest.FerrisNet do
  @moduledoc """
  The Festive Catcher's net (SuperMall in the Sky, Ferris Wheel Heights, public event 679).

  Retail (the recordings of the Ferris Wheel Heights): "a slank in it lies in a yellow net, shows 'Disable',
  and counts". The client's rows: the catcher is Spell4 77191 ("Festive Slank PO4478 - Throw", 20 m, cooldown
  4 s) and its only effect is a Proxy to 77192, whose rows are a RavelSignal (the credit, retail's script),
  SetBusy, Fluff and a CCStateSet of state 12. "Disable" is that crowd control's name ("Disable: Prevents any
  action", text 553071), not an activate text: nothing is pressed on a netted slank.

  The credit is the event's own (`abilities` of event 679, `once_per_unit`). The net is this script's: the
  slanks are neutral to the player (faction 988, level 5 with the players' factions), so the proxy's CCStateSet,
  which only lands on a foe, would not hold one. Each slank the cast reached casts 77192 on itself, which
  lands its own rows (the net's visual, SetBusy, the Disable until removed) on it; the creatures' patrol stands
  still under it. `BezgelorWorld.Scripts.Winterfest.FerrisSlanks` takes the nets off when the station ends.

  The net lasts 5 to 6 s in the recording (3:24 to about 3:30, recording B), and then the slank is gone: the
  slank is despawned @net_ms after the catch (ours: 5.5 s, the recording's reading, plus or minus 0.5 s). It
  does not come back while the nests' time runs; after it, and at the next run's gather, the placed ones do
  (`BezgelorWorld.Scripts.Winterfest.FerrisSlanks`), which also takes the nets off at the station's end.
  The slank casts the spell on itself, so its SetBusy row lands too: the slank is busy for as long as it is in
  the net (a zone test reads it) (`docs/design/designed-values.md`).
  """
  use BezgelorWorld.Script, spell: 77_191

  alias BezgelorWorld.Script.Context

  @net 77_192
  # How long a caught slank lies in the net before it is gone (ms; recording B, 3:24 to about 3:30).
  @net_ms 5_500
  # Festive Slank, Mall Slank, Nest Slank.
  @slanks [68_121, 68_123, 72_562]

  @doc "The spell a netted slank is under."
  def net, do: @net

  @impl true
  def on_cast(_player, _spell, targets, ctx) do
    for guid <- targets,
        %{creature_id: id} = unit <- [Context.creature(ctx, guid)],
        id in @slanks and unit.alive?,
        action <- [{:apply_aura, guid, @net}, {:timer, {:gone, guid}, @net_ms, guid}],
        do: action
  end

  @impl true
  def on_timer({:gone, _guid}, guid, ctx) do
    case Context.creature(ctx, guid) do
      %{creature_id: id} when id in @slanks -> [{:despawn, guid}]
      _ -> []
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @doc "How long a caught slank lies in its net, in milliseconds."
  def net_ms, do: @net_ms
end
