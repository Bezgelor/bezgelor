defmodule BezgelorWorld.Scripts.SummoningObjects do
  @moduledoc """
  Objects a player uses to call a strong creature, for everybody there to fight: the Thundercall Staff of High Henge in
  Galeras (Creature2 37613, GitHub #4982) and the Extinguisher beside the Spontaneous Fire in Auroria (62997). Each
  calls a Vengeful Elemental, and nothing came: the activate spell only sends a RavelSignal (effect 81) to retail's
  server script, which we do not have.

  What the client's tables give (derived):

    * the window ("Invoke the summoning ritual?", "Use the extinguisher?") and, in the delay of the RavelSignal row, the
      time from the yes to the signal: 9.5 s for the staff (Spell4 40605), 2 s for the Extinguisher (72740);
    * who comes, by name: "Vengeful Elemental - Summoned Group Boss - Galeras T2 - MBC" (62991) and the same for Auroria
      (62992). The staff has an older one (37622, "WK"). 62991 is of the revision that also made the Auroria pair, the
      quests 9581 and 9582 and the text below;
    * its level, health, damage and faction (218, hostile to players): its own Creature2 row;
    * the Dustdevil (37631, "Dustdevil - Vengeful Elemental Summon - Flavor NPC"), which no capture has standing;
    * "The Thundercall staff is unresponsive. Perhaps it needs time to recharge." (589076).

  An archived Jabbithole page (item 45900) has the Vengeful Elemental of level 19 in both zones.

  Guesses (docs/design/designed-values.md, "Summoning objects"): where it comes, that the Dustdevil stands there until
  then, how long the object recharges, and how long an elemental that nobody fights stays.
  """
  use BezgelorWorld.Script, creature: [37_613, 62_997]

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerUnitInUse}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.BossKit
  alias BezgelorWorld.Zone.Respawn

  # `sign`: what stands at the place until the creature comes. `at`: the unit it comes out of; without one it comes
  # `@ahead` in front of the object. `spent`: the client's text for a use before the object is ready; an object without
  # one is shown in use for that time.
  @objects %{
    37_613 => %{calls: 62_991, sign: 37_631, at: nil, spent: 589_076},
    62_997 => %{calls: 62_992, sign: nil, at: 62_990, spent: nil}
  }

  @ravel_signal 0x51

  @ahead 6.0
  @at_range 30.0
  @look_ms 2_000
  @idle_ms 60_000
  @panel_ms 5_000

  @doc "The objects, by Creature2 id: `%{calls: creature, sign: creature | nil, at: creature | nil, spent: text | nil}`."
  def objects, do: @objects

  @doc "How long a called creature that nobody fights stays (ms)."
  def idle_ms, do: @idle_ms

  @doc "The time from the use of an object to the creature (ms): the delay of its activate spell's RavelSignal row."
  @spec comes_ms(pos_integer()) :: non_neg_integer()
  def comes_ms(object) do
    with {:ok, %{spell4IdActivate00: spell}} <- Store.get_creature_full(object),
         %{} = row <-
           Enum.find(
             Store.get_spell4_effects(spell),
             &(Map.get(&1, :effectType) == @ravel_signal)
           ) do
      Map.get(row, :delayTime) || 0
    else
      _ -> 0
    end
  end

  # `phase`: `:ready`, `:called` (used, the creature is still to come), `:out` (it is there) or `:recharging`.
  # `idle_since`: since when nobody fights the creature.
  @impl true
  def on_load(_ctx), do: {[], %{phase: :ready, idle_since: nil}}

  @impl true
  def on_activate(player, %{creature_id: id, guid: unit} = object, :activate, ctx)
      when is_map_key(@objects, id) do
    case Context.state(ctx) do
      %{phase: :ready} = state ->
        spec = @objects[id]
        spot = spot(object, spec, ctx)
        yaw = BossKit.yaw_toward(spot, player.position)

        {[
           {:log, :info, "[Summon] #{Map.get(player, :name)} uses object #{id}"},
           {:timer, :comes, comes_ms(id), {spot, yaw}}
         ] ++ sign(spec, spot) ++ in_use(spec, unit, true), %{state | phase: :called}}

      _ ->
        spent(@objects[id], player.guid)
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:comes, {spot, yaw}, ctx) do
    calls = spec(ctx).calls

    {[
       {:despawn, {:spawned, :sign}},
       # (without a level of its own it would take the object's, 1)
       {:spawn, calls, spot,
        tag: :called, yaw: yaw, ground: true, level: level(calls), loot: true},
       {:timer, :look, @look_ms}
     ], %{Context.state(ctx) | phase: :out, idle_since: Context.now(ctx)}}
  end

  def on_timer(:look, _data, ctx) do
    state = Context.state(ctx)
    now = Context.now(ctx)

    case {state.phase, living(ctx)} do
      {:out, nil} ->
        recharge([], ctx)

      {:out, %{in_combat?: true}} ->
        {[{:timer, :look, @look_ms}], %{state | idle_since: now}}

      {:out, %{guid: guid}} ->
        if now - state.idle_since >= @idle_ms,
          do: recharge([{:despawn, guid}], ctx),
          else: {[{:timer, :look, @look_ms}], state}

      _ ->
        :ok
    end
  end

  def on_timer(:charged, _data, ctx),
    do: {in_use(spec(ctx), ctx.owner, false), %{Context.state(ctx) | phase: :ready}}

  def on_timer(_name, _data, _ctx), do: :ok

  # As long as a creature of its rank stays dead in the open world.
  defp recharge(actions, ctx) do
    calls = spec(ctx).calls
    ms = Respawn.for_creature(Respawn.placeholder_ms(), row(calls, :creature2DifficultyId), calls)
    {actions ++ [{:timer, :charged, ms}], %{Context.state(ctx) | phase: :recharging}}
  end

  defp living(ctx) do
    Enum.find_value(Context.spawned(ctx, :called), fn guid ->
      with %{alive?: true} = creature <- Context.creature(ctx, guid),
           do: creature,
           else: (_ -> nil)
    end)
  end

  defp spec(ctx), do: @objects[Context.owner(ctx).creature_id]

  # (a unit it comes out of that is not there: in front of the object, as without one)
  defp spot(object, %{at: at}, ctx) do
    near =
      for %{position: position} <- if(at, do: Context.living(ctx, at), else: []),
          Context.distance(position, object.position) <= @at_range,
          do: position

    Enum.min_by(near, &Context.distance(&1, object.position), fn ->
      BossKit.offset(object.position, BossKit.yaw(object), 0, @ahead)
    end)
  end

  defp sign(%{sign: nil}, _spot), do: []

  defp sign(%{sign: sign}, spot) do
    [
      {:spawn, sign, spot, tag: :sign, ground: true},
      {:set_flags, {:spawned, :sign}, %{passive: true, invulnerable: true, stationary: true}}
    ]
  end

  defp spent(%{spent: nil}, _player), do: :ok

  defp spent(%{spent: text}, player),
    do: [
      {:packet, player, ServerStoryPanelCustomShow.new(:default, text, duration_ms: @panel_ms)}
    ]

  defp in_use(%{spent: nil}, unit, used?),
    do: [{:packet, :players, %ServerUnitInUse{unit_id: unit, in_use: used?}}]

  defp in_use(_spec, _unit, _used?), do: []

  defp level(creature), do: row(creature, :minLevel)

  defp row(creature, field) do
    case Store.get_creature_full(creature) do
      {:ok, row} -> Map.get(row, field)
      _ -> nil
    end
  end
end
