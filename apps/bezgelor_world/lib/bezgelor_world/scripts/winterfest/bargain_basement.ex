defmodule BezgelorWorld.Scripts.Winterfest.BargainBasement do
  @moduledoc """
  The Bargain Basement station of the SuperMall (world 3094, public event 679): the group gathers
  in front of the store (4609), then "Gather the Protostar Limited-Edition Golden Plushies!" (4485,
  40 of them) while "Get all the Golden Plushies in the time limit!" (4608, four minutes) runs, with
  "Find and retrieve the rare gold Protostar Bobbleheads" (4572, five, optional) beside it.

  The client's rows give the station: the Golden Plushie is Creature2 68341 ("WF14 - w3094 - Mall -
  Bargain Basement - Golden Plushie"), the Golden Protostar Bobblehead is 68415 ("Protostar
  Collect", a collectable unit, CreationTypeEnum 8) and the Protostar Gravity Reduction Device is
  68491 (activate spell 80318: JumpHeight x2.15 and GravityMultiplier x0.35 for 7 s). The mall places
  all three in the store (WorldLocation2 51215); the definition credits 4485 with a plushie, 4572
  with a bobblehead and opens both 4608 and 4572 beside the count.

  What the station does (retail, `winterfest-stations-recordings.md`, Bargain Basement; designed
  values in `docs/design/designed-values.md`, "The Bargain Basement station"):

    * the plushies float from knee height to just under the ceiling and are taken by touching them,
      for everybody, while the count is open (`BezgelorWorld.Zone.PassThrough`); they do not move;
    * the four minutes end nothing: when they run out their own medal points are lost and the
      station lasts until the forty are gathered. It is then won like one done in time;
    * the announcer (Papa Phineas, 68307) speaks four lines: the gather (638724), the start
      (638753), and the end, in time (638755) or late (638751);
    * the bobbleheads stand where they are, with the client's own two-second "Collecting" cast;
    * the plushies are put back at their height when the station opens again in the same instance
      (an instance's own units do not come back once taken), and nothing is despawned when it ends;
    * once the four minutes have run out and the count is still open, the spots already gathered are
      filled again every 30 s until the forty are counted (designed). The store holds exactly forty
      plushies and their places are ours, so one that a shopper cannot reach would otherwise keep the
      count open for good and the group unpaid. Within the four minutes nothing comes back.
  """
  use BezgelorWorld.Script, map: 3094

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Winterfest.Restock
  alias BezgelorWorld.Zone.PublicEvents

  @event 679
  @gather 4609
  @plushies 4485
  @gate 4608
  @plushie 68_341
  @bobblehead 68_415
  @device 68_491
  # Papa Phineas, the mall's announcer: the speaker the other stations use.
  @announcer 68_307
  @gather_line 638_724
  @start_line 638_753
  @in_time_line 638_755
  @late_line 638_751
  # The device's spell (the caster gets JumpHeight x2.15 and GravityMultiplier x0.35 for 7 s) and its
  # twin "(applied)" with the same two modifiers and the same 7 s on the target, which no unit uses:
  # a plushie taken under the effect renews it with the twin (recordings I about 14:02.5, J about
  # 1:13:50 to 1:14:00: the countdown goes back to about 7 s, with no cast bar). The twin replaces
  # the device's aura, so the two never stand together and the factor is applied once.
  @device_spell 80_318
  @renewal_spell 80_332
  # How often the gathered spots are filled again once the four minutes have run out (our choice).
  @refill_ms 30_000

  @doc "The station's gating objective, the forty plushies."
  def count_objective, do: @plushies

  @doc "The station's bonus goal, the four minutes to gather the plushies in."
  def gate_objective, do: @gate

  @doc "Creature2 id of a Golden Plushie."
  def plushie, do: @plushie

  @doc "Creature2 id of a Golden Protostar Bobblehead."
  def bobblehead, do: @bobblehead

  @doc "Creature2 id of a Protostar Gravity Reduction Device."
  def device, do: @device

  @doc "The announcer's lines: `%{gather, start, in_time, late}` (text ids)."
  def lines,
    do: %{gather: @gather_line, start: @start_line, in_time: @in_time_line, late: @late_line}

  # -- hooks ---------------------------------------------------------------------------------

  # `open`: the objective whose opening the script has acted on. An objective is reported `:active`
  # again at every count, so what happens when it opens happens when `open` changes.
  @impl true
  def on_load(_ctx), do: {[], %{open: nil}}

  @impl true
  def on_public_event_objective(@event, @gather, :active, _count, ctx),
    do: opened(@gather, [say(@gather_line)], ctx)

  # The plushies are put back where they are missing (a second run in the same instance, the first
  # ones having been taken), made harmless, and the shoppers are told.
  def on_public_event_objective(@event, @plushies, :active, _count, ctx),
    do: opened(@plushies, stock(ctx) ++ [say(@start_line)], ctx)

  def on_public_event_objective(@event, @plushies, :succeeded, _count, ctx) do
    line = if status(ctx, @gate) == :failed, do: @late_line, else: @in_time_line
    {[{:cancel_timer, :refill}, say(line)], %{Context.state(ctx) | open: nil}}
  end

  def on_public_event_objective(@event, @gate, :failed, _count, ctx),
    do: if(late?(ctx), do: [{:timer, :refill, @refill_ms}], else: :ok)

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # A plushie taken (by touch, `Zone.PassThrough`) by a player under the gravity effect renews it. For a
  # player without it nothing happens: what the recordings show for one is not known.
  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @plushie}, :touch, ctx) do
    if Context.has_aura?(ctx, guid, @device_spell) or Context.has_aura?(ctx, guid, @renewal_spell),
      do: [{:apply_aura, guid, @renewal_spell}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The timer starts again for as long as the count is open: what one refill gives may be gathered while the
  # count still lacks more than the shoppers can reach.
  @impl true
  def on_timer(:refill, _data, ctx),
    do: if(late?(ctx), do: stock(ctx) ++ [{:timer, :refill, @refill_ms}], else: :ok)

  def on_timer(_name, _data, _ctx), do: :ok

  # The run is over: won, lost, or reset because its last player left.
  @impl true
  def on_public_event_finish(@event, _result, ctx),
    do: {[{:cancel_timer, :refill}], %{Context.state(ctx) | open: nil}}

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # -- what the station does ----------------------------------------------------------------

  defp opened(step, actions, ctx) do
    s = Context.state(ctx)
    if s.open == step, do: :ok, else: {actions, %{s | open: step}}
  end

  defp say(line), do: {:talking_head, :players, {:text, line, @announcer}}

  # A plushie is a thing to touch, not an opponent: its model has an attack. All of it goes by
  # creature id, so it holds for every plushie in the zone (the id is the Basement's own).
  defp stock(ctx) do
    flags = %{
      no_loot: true,
      passive: true,
      stationary: true,
      invulnerable: true,
      untargetable: true
    }

    Restock.missing([@plushie], ctx) ++
      [
        {:set_flags, {:creature_id, @plushie}, flags},
        {:auto_attack, {:creature_id, @plushie}, false}
      ]
  end

  # The four minutes have run out and the forty are not gathered.
  defp late?(ctx), do: status(ctx, @gate) == :failed and status(ctx, @plushies) == :active

  defp status(ctx, objective) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{objectives: %{^objective => %{status: status}}} -> status
      _ -> nil
    end
  end
end
