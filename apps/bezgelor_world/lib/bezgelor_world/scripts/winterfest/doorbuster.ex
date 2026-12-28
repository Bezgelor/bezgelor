defmodule BezgelorWorld.Scripts.Winterfest.Doorbuster do
  @moduledoc """
  The Doorbuster station of the SuperMall in the Sky (public event 679, world 3094): the group gathers at
  the Doorbuster stores (`4537`), then empties four stores in a fixed order: break the store's door, break
  its Doorbuster Presents and take fifteen gifts (`4502`, `4503`, `4504`, `4505`). Beside them runs the
  optional "Finish all four stores before time runs out" (`4559`, 270 s).

  The client's rows give the steps, the counts, the time and the gifts (virtual items 1180 to 1183, which
  `BezgelorWorld.Zone.Loot` drops from a broken present). The mall places the doors and the presents. The
  script adds what the recordings show and the rows do not say (`docs/design/designed-values.md`, "The
  Doorbuster station"):

    * the announcer's lines, one at the gather, one at each store and one at the end;
    * the clock opens eight seconds after the first store does;
    * a store's shutter is two units, the door that is broken and a wall of the same display: the wall opens
      when the door is broken, and stays open;
    * when a store's count is full, its remaining presents burst;
    * the clock running out costs the bonus only: the stores stay open, the station is played to its end
      and is won, and the announcer says the other line (so the run has no time goal for it).

  The mall's units do not come back by themselves, so the script also stocks the stores: all four when a run
  starts, a store again when its step opens, and a store whose presents are all broken while gifts are still
  missing (a gift can leave with the player it lay there for). Once the clock has run out, the open store's
  broken presents come back every 30 s until its count is full (designed): a present that a shopper cannot
  reach never breaks, so the store would never be empty, and with too many gifts lost never finished either.
  """
  use BezgelorWorld.Script, map: 3094

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Winterfest.Restock
  alias BezgelorWorld.Zone.PublicEvents

  @event 679
  # The run's first step: each run starts with it.
  @greeter 4388
  @gather 4537
  @clock 4559

  # Each store's step: its door and the wall behind it, its present, and the line that opens it.
  @stores %{
    4502 => %{door: 68_250, wall: 68_187, present: 68_190, line: 635_725},
    4503 => %{door: 68_329, wall: 68_328, present: 68_373, line: 635_726},
    4504 => %{door: 68_331, wall: 68_330, present: 68_374, line: 635_727},
    4505 => %{door: 68_333, wall: 68_332, present: 68_375, line: 635_728}
  }
  @steps Map.keys(@stores)
  @first 4502
  @last 4505
  @doors Map.new(@stores, fn {_step, store} -> {store.door, store} end)
  @presents Map.new(@stores, fn {step, store} -> {store.present, step} end)

  # Papa Phineas, the mall's announcer ("Protostar Mall Announcer - Comm Calls").
  @announcer 68_307
  @gather_line 635_724
  @in_time_line 635_731
  @late_line 635_730

  # Measured in three recordings (8.0 to 8.3 s).
  @clock_delay_ms 8_000
  # Designed: how long an emptied store with gifts missing stays empty.
  @refill_ms 10_000
  # Designed: how often the open store's broken presents come back once the clock has run out.
  @late_refill_ms 30_000

  @doc "The four stores, by the objective that empties them: `%{door, wall, present, line}`."
  def stores, do: @stores

  @doc "The objective of the time limit for all four stores."
  def clock_objective, do: @clock

  # -- hooks ---------------------------------------------------------------------------------

  # `open` is the step the station is at: an objective is reported `:active` again at every count, so what a
  # step does when it opens is done when `open` changes.
  @impl true
  def on_load(_ctx), do: {[], %{open: nil}}

  @impl true
  def on_public_event_objective(@event, step, :active, _count, ctx)
      when step in [@greeter, @gather] or step in @steps do
    s = Context.state(ctx)
    if s.open == step, do: :ok, else: {opened(step, ctx), %{s | open: step}}
  end

  def on_public_event_objective(@event, step, :succeeded, _count, ctx) when step in @steps,
    do: {[{:cancel_timer, :refill} | closed(step, ctx)], %{Context.state(ctx) | open: nil}}

  # An empty store has its refill coming already, sooner than this one.
  def on_public_event_objective(@event, @clock, :failed, _count, ctx) do
    case @stores[Context.state(ctx).open] do
      nil ->
        :ok

      %{present: present} ->
        if Context.creatures(ctx, present) == [], do: :ok, else: late_refill()
    end
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@event, _result, ctx),
    do: {[{:cancel_timer, :refill}], %{Context.state(ctx) | open: nil}}

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_unit_death(%{creature_id: id}, _killer, _ctx) when is_map_key(@doors, id),
    do: [{:door, {:creature_id, @doors[id].wall}, :open}]

  def on_unit_death(%{creature_id: id}, _killer, ctx) when is_map_key(@presents, id) do
    if Context.state(ctx).open == @presents[id] and Context.creatures(ctx, id) == [],
      do: [{:timer, :refill, @refill_ms}],
      else: :ok
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # A timer set in a store that is done, or in a run that was left, finds another step open and does nothing.
  @impl true
  def on_timer(:clock, _data, ctx) do
    if Context.state(ctx).open in @steps and status(ctx, @clock) == :inactive,
      do: [{:public_event, :activate, @event, @clock}],
      else: :ok
  end

  # Both refills are the one timer `:refill`, so there are never two: the later one set takes the other's place.
  def on_timer(:refill, _data, ctx) do
    with %{present: present} <- @stores[Context.state(ctx).open] do
      cond do
        status(ctx, @clock) == :failed -> stock([present], ctx) ++ late_refill()
        Context.creatures(ctx, present) == [] -> stock([present], ctx)
        true -> :ok
      end
    else
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- the steps ------------------------------------------------------------------------------

  defp opened(@greeter, ctx), do: Enum.flat_map(@steps, &open_for_business(&1, ctx))
  defp opened(@gather, _ctx), do: [say(@gather_line)]

  defp opened(step, ctx) do
    clock = if step == @first, do: [{:timer, :clock, @clock_delay_ms}], else: []
    # The clock fails once: a store that opens after it starts its own refill.
    late = if status(ctx, @clock) == :failed, do: late_refill(), else: []
    open_for_business(step, ctx) ++ [say(@stores[step].line)] ++ clock ++ late
  end

  defp late_refill, do: [{:timer, :refill, @late_refill_ms}]

  defp closed(step, ctx) do
    burst = [{:kill, {:creature_id, @stores[step].present}}]

    if step == @last do
      line = if status(ctx, @clock) == :failed, do: @late_line, else: @in_time_line
      burst ++ [say(line)]
    else
      burst
    end
  end

  defp say(line), do: {:talking_head, :players, {:text, line, @announcer}}

  # A store as a shopper finds it: the shutter down and every present on its shelf.
  defp open_for_business(step, ctx) do
    %{door: door, wall: wall, present: present} = @stores[step]
    stock([door, present], ctx) ++ [{:door, {:creature_id, wall}, :close}]
  end

  # Puts back the placed units of `ids` that are broken. None drops ordinary loot, and only a present holds
  # a gift: the rows' TargetGroups list the doors as well, and the client's text for a gift is "a prize found
  # in a Doorbuster present you broke open".
  defp stock(ids, ctx), do: Restock.missing(ids, ctx) ++ Enum.flat_map(ids, &furnish/1)

  # A door or a present is a thing to break, not an opponent: their model has an attack, and a door's faction is
  # hostile. `passive`: a door does not start a fight with who walks by; `stationary`: hit from afar, neither runs
  # after the shopper; no auto-attack: hit, neither swings back. All of it goes by creature id, so it holds for
  # every unit of the id in the zone: these ids are the Doorbuster's own, placed in the mall (world 3094) only.
  defp furnish(id) do
    flags = %{no_loot: true, no_gift: is_map_key(@doors, id), passive: true, stationary: true}
    [{:set_flags, {:creature_id, id}, flags}, {:auto_attack, {:creature_id, id}, false}]
  end

  defp status(ctx, objective) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{objectives: %{^objective => %{status: status}}} -> status
      _ -> nil
    end
  end
end
