defmodule BezgelorWorld.Scripts.Winterfest.ShopTillYouDrop do
  @moduledoc """
  The Shop Till You Drop station of the SuperMall (world 3094, public event 679): "Gather as many
  heavy to light gifts as you can carry and put them in the drop-off chest when you can't carry
  anymore" (4601, 80 banked), with "Shop till you drop as fast as you can" (4602, 250 s, four
  minutes ten seconds, beside it and done with it). The station opens with its gather objective
  (4603, "in front of the Shop 'Til You Drop store").

  The client's rows give the station's units and its spells: the gifts are Creature2 68832 "Tiny
  Trinket" (light), 68833 "Natural Novelty" (normal) and 68834 "Heavy Hardware" (heavy), the rows
  the objectives are filed under ("PE679 W3094 - Shop/Drop PO4587"); the drop-off chest is 68855
  ("Drop-Off Chest - PO4587 Shop/Drop", whose own spell 80171 heals the shopper); the speed pad is
  68923, and the gather marker 68604. The slow is the client's own: spells 77924 "Tiny Trinket -
  Light Slow/Snare", 77926 "Natural Novelty - Normal Slow/Snare" and 77927 "Heavy Hardware - Heavy
  Slow/Snare". The load's hazard levels 77907 to 77911 ("Light Load" to "Over Burdened") have no
  effect rows of their own; the chest's spell 80171 removes them (effect type 80, ForceRemove), and
  this script never applies them. The hazard thresholds' spells 77908 to 77910 have no effect rows
  and are not applied; they are not the slows.

  The speed pads: the pad carries Spell4 80273 "Speed Boost Aura" while the station is open (lit by
  this script when the count opens, so a late joiner sees it too). The boost, Spell4 78054, is given
  to a shopper by `Zone.SpeedPads` when the shopper touches the pad (a record in `speed_pads.json`,
  derived from the rows).

  What the client does not say, and what is designed here (`docs/design/designed-values.md`, "The
  Shop Till You Drop station"):

    * a gift weighs by its kind: a Tiny Trinket 1, a Natural Novelty 2 and a Heavy Hardware 3 units
      (retail's Carrying Weight meter steps by 4%, 8% and 12%, so a unit is 4% and the meter is 25
      units);
    * a shopper carries up to 25 units (`capacity/0`); a press of a gift that would go over is
      refused before its cast starts (`refuses_use?/3`, asked by the zone), and the gift stays on
      the floor (a guess: the recordings do not show a full shopper, and the client tables give no
      rule);
    * the shopper's slow is the client's own load spell for the heaviest gift carried; the chest
      takes it off;
    * a gift picked up leaves the floor and comes back in #{10}s (`regrow_ms/0`, scaled in a test
      build by `BezgelorCore.TimeScale` as a respawn is), where it was placed;
    * banking credits 4601 by the load's weight (retail pays by weight), and no more than the 80 the
      count still needs (the rest of the load is dropped);
    * a shopper who leaves the zone or dies drops the load (the gifts are not returned to the
      floor);
    * the 250 s goal is a bonus (retail): when it runs out it fails and the station goes on until
      the count is 80.
  """
  use BezgelorWorld.Script, public_event: 679

  alias BezgelorCore.TimeScale
  alias BezgelorProtocol.Packets.World.{ServerHazardAction, ServerHazardList}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @event 679
  @count 4601
  @gather 4603
  @timer 4602

  @light 68_832
  @normal 68_833
  @heavy 68_834
  @chest 68_855
  @speed_pad 68_923

  # The weights of the client's three gifts: 1, 2 and 3 units, the Carrying Weight meter's steps of 4%, 8%
  # and 12% (recorded in retail).
  @weights %{@light => 1, @normal => 2, @heavy => 3}
  @default_weight 1
  @gifts [@light, @normal, @heavy]

  # The station's count (designed: the 80 gifts the objective asks for).
  @target 80

  # The carry limit: the meter holds 25 units (retail: 100%, with 4% a unit; the recordings do not say
  # what a full shopper does, so a gift that does not fit is refused, a guess).
  @capacity 25

  # How long a picked-up gift takes to come back to the floor (designed, a guess: ten seconds).
  @regrow_ms 10_000

  # The activate spells the client's three gifts carry (Spell4 77915 Activate Light, 77917 Activate
  # Normal, 77918 Activate Heavy). The client plays one when its gift is used: the spell's own rows are
  # a proc, a cast and a visual effect row, so it is played for its look and sound.
  @pickup %{@light => 77_915, @normal => 77_917, @heavy => 77_918}

  # The client's own load spells and the chest's.
  @slow_light 77_924
  @slow_normal 77_926
  @slow_heavy 77_927
  @slow_spells [@slow_light, @slow_normal, @slow_heavy]
  @bank_spell 80_171

  # The speed pads' aura (Spell4 80273, on the pad itself: its look, lit while the station is open).
  @speed_aura 80_273

  # The Carrying Weight meter: Hazard 249 (text 638999, meter 0 to 101). A unit is 4% of it, so a full
  # shopper (25 units) reads 100%.
  @meter 249
  @meter_max 101
  @meter_per_unit 4.0

  @doc """
  Whether a press of unit `creature_id` by `guid` is refused before its cast starts: a gift that the
  shopper's load has no room for (`carry/2` says `:full`). Asked by the zone (`ScriptHooks.use_refused?/3`).
  The client tables give no refusal rule for these gifts (their activate spells have no prerequisite, and
  hazard 249 is a meter, not a condition), so this is a guess: retail's behaviour at 100% is not recorded.
  """
  def refuses_use?(guid, creature_id, %{carried: carried}) when creature_id in @gifts do
    match?({:full, _}, carry(Map.get(carried, guid, []), creature_id))
  end

  def refuses_use?(_guid, _creature_id, _state), do: false

  @doc "The weight of a gift of this Creature2 id (1 for a unit that is not one of the three gifts)."
  def weight(creature_id), do: Map.get(@weights, creature_id, @default_weight)

  @doc "The weight a load of gifts carries."
  def load(gifts), do: gifts |> Enum.map(&weight/1) |> Enum.sum()

  @doc "The most weight a shopper carries (the meter's 25 units)."
  def capacity, do: @capacity

  @doc "How long (ms, before the test build's time scale) a picked-up gift takes to come back."
  def regrow_ms, do: @regrow_ms

  @doc """
  Pick a gift up: `{:carried, gifts}` with it in hand, or `{:full, gifts}` when the load has no room
  for it.
  """
  def carry(carried, gift) do
    if load(carried) + weight(gift) <= @capacity,
      do: {:carried, carried ++ [gift]},
      else: {:full, carried}
  end

  @doc """
  The Spell4 a load slows the shopper with: the client's own slow for the heaviest gift carried (77924
  light, 77926 normal, 77927 heavy), or nil with empty hands.
  """
  def slow_spell([]), do: nil

  def slow_spell(carried) do
    carried |> Enum.map(&weight/1) |> Enum.max() |> slow_for_weight()
  end

  defp slow_for_weight(w) when w >= 3, do: @slow_heavy
  defp slow_for_weight(w) when w >= 2, do: @slow_normal
  defp slow_for_weight(_w), do: @slow_light

  @doc "How many units a load banks at the chest: its weight (retail pays by weight), at most what the count needs."
  def banked(carried), do: load(carried)

  @doc "The load left after banking: nothing."
  def after_banking(_carried), do: []

  @doc "The spell the client plays when a gift of this Creature2 id is picked up, or nil."
  def pickup_spell(creature_id), do: Map.get(@pickup, creature_id)

  @doc "The drop-off chest's own spell (Spell4 80171: a heal)."
  def bank_spell, do: @bank_spell

  @doc "The client's light load slow (Spell4 77924, Tiny Trinket - Light Slow/Snare)."
  def slow_light, do: @slow_light

  @doc "The client's normal load slow (Spell4 77926, Natural Novelty - Normal Slow/Snare)."
  def slow_normal, do: @slow_normal

  @doc "The client's heavy load slow (Spell4 77927, Heavy Hardware - Heavy Slow/Snare)."
  def slow_heavy, do: @slow_heavy

  @doc "The speed pads' aura (Spell4 80273), on the pad."
  def speed_aura, do: @speed_aura

  @doc "The speed pad unit (Creature2 68923): the boost is given by `Zone.SpeedPads` on touch."
  def speed_pad, do: @speed_pad

  @doc "The drop-off chest (Creature2 68855)."
  def chest, do: @chest

  @doc "The station's count objective (4601)."
  def count_objective, do: @count

  @doc "The station's gather objective (4603)."
  def gather_objective, do: @gather

  @doc "The station's timer (4602)."
  def timer_objective, do: @timer

  # What each shopper carries, and the gifts that are off the floor (by their guid, with where they
  # stand and what they are), are kept in the script's state.
  @impl true
  def on_load(_ctx),
    do: {[], %{carried: %{}, gone: %{}, said: MapSet.new(), lit: false}}

  # A gift picked up: room for it in hand, the load's slow on the shopper, and the gift off the floor
  # until it regrows. A shopper whose hands are full picks nothing up.
  @impl true
  def on_activate(%{guid: guid}, %{creature_id: cid} = unit, kind, ctx)
      when kind in [:activate, :plain] and cid in @gifts do
    s = Context.state(ctx)

    if station_open?(ctx) do
      carried = Map.get(s.carried, guid, [])

      case carry(carried, cid) do
        {:carried, now} ->
          actions =
            pickup_actions(guid, cid) ++
              slow_actions(guid, carried, now, ctx) ++
              meter_actions(guid, carried, now) ++ take_off_floor(unit)

          state = %{
            s
            | carried: Map.put(s.carried, guid, now),
              gone: Map.put(s.gone, unit.guid, {cid, unit.position})
          }

          {actions, state}

        {:full, _} ->
          :ok
      end
    else
      :ok
    end
  end

  # The drop-off chest banks the load, counts it on 4601 and leaves the shopper unburdened.
  def on_activate(%{guid: guid}, %{creature_id: @chest}, kind, ctx)
      when kind in [:activate, :plain] do
    s = Context.state(ctx)
    carried = Map.get(s.carried, guid, [])
    n = min(banked(carried), remaining(ctx))

    if station_open?(ctx) and n > 0 do
      actions =
        [{:apply_aura, guid, @bank_spell}] ++
          slow_actions(guid, carried, after_banking(carried), ctx) ++
          meter_actions(guid, carried, after_banking(carried)) ++
          [{:public_event, :advance, @event, @count, n}]

      {actions, %{s | carried: Map.put(s.carried, guid, after_banking(carried))}}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # A gift comes back to the floor where it was placed, once its regrowth has run.
  @impl true
  def on_timer({:regrow, guid}, {cid, position}, ctx) do
    s = Context.state(ctx)
    {[{:spawn, cid, position, []}], %{s | gone: Map.delete(s.gone, guid)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Papa Phineas's lines (the recordings' Shop section). Each rule is a line and when it is said: the
  # rules are in the order they are said, and each is said once per run (`said` in the state).
  # The lines in the order they are said. Each is due when its moment's statuses hold (`due?/2`).
  @lines [638_559, 638_560, 638_561, 638_744, 638_562, 638_563, 638_564]

  defp due?(638_559, st), do: st[@gather] == :active
  defp due?(638_560, st), do: st[@gather] == :succeeded
  defp due?(638_561, st), do: st[@gather] == :succeeded
  defp due?(638_744, st), do: st[@count] == :active
  defp due?(638_562, st), do: st[@timer] == :failed and st[@count] == :active
  defp due?(638_563, st), do: st[@count] == :succeeded and st[@timer] == :failed
  defp due?(638_564, st), do: st[@count] == :succeeded and st[@timer] == :succeeded

  @announcer 68_307

  # The objectives change; the lines whose moment has come are said, in order, once each.
  @impl true
  def on_objective_status(_objective_id, _count, ctx) do
    s = Context.state(ctx)
    st = statuses(ctx)

    {said, lines} =
      Enum.reduce(@lines, {s.said, []}, fn line, {said, out} ->
        if due?(line, st) and not MapSet.member?(said, line),
          do: {MapSet.put(said, line), out ++ [line]},
          else: {said, out}
      end)

    # The count is over (met or failed): the station's loads are no longer the station's, so each
    # shopper carrying one loses its slow and its meter, as at the unload.
    {ended, carried} =
      if st[@count] in [:succeeded, :failed],
        do: {loads_off(s.carried, ctx), %{}},
        else: {[], s.carried}

    # The station opens: its speed pads carry their aura, once (every shopper sees it, a late joiner
    # too), until it is over. They give their boost only in that time (`pad_open?/2`).
    lit? = station_open?(ctx)

    lit =
      cond do
        lit? and not s.lit -> [{:apply_aura, {:creature_id, @speed_pad}, @speed_aura}]
        s.lit and not lit? -> pads_dark()
        true -> []
      end

    case {lines, ended, lit} do
      {[], [], []} when lit? == s.lit ->
        :ok

      _ ->
        {Enum.map(lines, &say/1) ++ ended ++ lit, %{s | said: said, carried: carried, lit: lit?}}
    end
  end

  defp say(line), do: {:talking_head, :players, {:text, line, @announcer}}

  # (`:any`: the aura is taken off a unit that is not the script's own)
  defp pads_dark, do: [{:remove_aura, {:creature_id, @speed_pad}, @speed_aura, :any}]

  @doc """
  A speed pad gives its boost only while the station is open: the pad is on the floor from the start,
  but its boost is not (the closed station's pad is a unit of no station). Other pads are open.
  """
  def pad_open?(creature_id, %{lit: lit}) when creature_id == @speed_pad, do: lit
  def pad_open?(_creature_id, _state), do: true

  # A shopper who dies drops the load and its slow; the gifts stay as they were.
  @impl true
  def on_death(%{guid: guid}, _killer, ctx) do
    s = Context.state(ctx)

    off =
      for spell <- @slow_spells,
          Context.has_aura?(ctx, guid, spell),
          do: {:remove_aura, guid, spell}

    {off ++ meter_actions(guid, Map.get(s.carried, guid, []), []),
     %{s | carried: Map.delete(s.carried, guid)}}
  end

  def on_death(_player, _killer, _ctx), do: :ok

  # A shopper who leaves the zone drops its load.
  @impl true
  def on_remove_from_map(%{guid: guid}, ctx) do
    s = Context.state(ctx)
    {[], %{s | carried: Map.delete(s.carried, guid)}}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # The station ends (or the run is over): every gift still off the floor comes back where it was
  # placed, and its regrowth timer is cancelled, so the next run starts with the shop as the instance
  # placed it and no gift comes back twice.
  @impl true
  def on_unload(ctx) do
    s = Context.state(ctx)

    regrown =
      for {guid, {cid, position}} <- s.gone,
          action <- [{:cancel_timer, {:regrow, guid}}, {:spawn, cid, position, []}],
          do: action

    regrown ++ loads_off(s.carried, ctx) ++ if(s[:lit], do: pads_dark(), else: [])
  end

  # Every shopper still carrying gifts loses its load's slow and its meter (the meter goes to 0).
  defp loads_off(carried, ctx) do
    for {guid, load} <- carried, load != [], action <- load_off(guid, load, ctx), do: action
  end

  defp load_off(guid, load, ctx),
    do: slow_actions(guid, load, [], ctx) ++ meter_actions(guid, load, [])

  # The gift's own activate spell, played on the shopper who picked the gift up: its look and its sound.
  defp pickup_actions(guid, cid) do
    case pickup_spell(cid) do
      nil -> []
      spell -> [{:visual, guid, spell}]
    end
  end

  # The Carrying Weight meter of a shopper: sent as the load changes (its first gift enables it, and
  # every change after that updates it), 4% a unit.
  defp meter_actions(_guid, [], []), do: []

  # The load is gone (the chest, a death, the end): the list is emptied and the hazard removed, as
  # EverstarRadioactivePools ends its hazard, so no 0% bar stays on the screen.
  defp meter_actions(guid, _was, []) do
    [
      {:packet, guid, %ServerHazardList{hazards: []}},
      {:packet, guid, %ServerHazardAction{hazard_id: @meter, action: ServerHazardAction.remove()}}
    ]
  end

  defp meter_actions(guid, was, now) do
    hazard =
      ServerHazardList.hazard(
        hazard_id: @meter,
        type: 2,
        meter: load(now) * @meter_per_unit,
        max: @meter_max * 1.0
      )

    action = if was == [], do: ServerHazardAction.enable(), else: ServerHazardAction.updated()

    [
      {:packet, guid, %ServerHazardList{hazards: [hazard]}},
      {:packet, guid, %ServerHazardAction{hazard_id: @meter, action: action}}
    ]
  end

  defp take_off_floor(unit) do
    [
      {:despawn, unit.guid},
      {:timer, {:regrow, unit.guid}, TimeScale.scale_ms(:respawn, @regrow_ms),
       {unit.creature_id, unit.position}}
    ]
  end

  # -- the load ----------------------------------------------------------------------------

  # The load's slow: the one it no longer carries goes, the new load's own applies.
  defp slow_actions(guid, was, now, ctx) do
    kept = slow_spell(now)

    off =
      for spell <- @slow_spells,
          spell != kept,
          spell == slow_spell(was) or Context.has_aura?(ctx, guid, spell),
          do: {:remove_aura, guid, spell}

    case kept do
      nil -> off
      spell -> off ++ [{:apply_aura, guid, spell}]
    end
  end

  # -- the station -------------------------------------------------------------------------

  # What the count still needs to reach the station's eighty (0 once it is met).
  defp remaining(ctx), do: max(@target - count_of(ctx), 0)

  defp count_of(ctx) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{objectives: %{} = objectives} -> (objectives[@count] || %{})[:count] || 0
      _ -> 0
    end
  end

  # The objectives of the running event, by status (`%{}` when it does not run).
  defp statuses(ctx) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{} = event -> Map.new(event.objectives, fn {id, o} -> {id, o.status} end)
      _ -> %{}
    end
  end

  # The station is open while its count runs (its gather is done).
  defp station_open?(ctx), do: Map.get(statuses(ctx), @count) == :active
end
