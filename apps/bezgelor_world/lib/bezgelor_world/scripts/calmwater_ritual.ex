defmodule BezgelorWorld.Scripts.CalmwaterRitual do
  @moduledoc """
  The ritual of The Calmwater Ritual (5853, Whitevale, both factions, GitHub #2586): "Remain in the circle until the
  ritual is complete" (QuestObjective 8994, an ActivateEntity with no `data` and no TargetGroup, whose marker is the
  circle). The marker stood in for the ritual, so the step was done the moment the last chanter had their scales.

  From two recordings of the retail quest (docs/design/designed-values.md, Quests), T0 the third gift:

    * each gift: the chanter thanks the player and says a line, and the beam over the crystal grows (one more Weather
      Beam 27009 for each gift, a guess);
    * T0: the client's timer bar, Hazard 91 "Calmwater Ritual" (type Timer, 105 s, 1 a second down; the client's
      Spell4 39956 "Ritual Timer" enables it for 105 s). The step is done at 100 s, with 0:05 on the bar;
    * the chanters call out nine lines: three at the start, four in the middle, two near the end, in a drawn order;
    * the Datachron says "Remain within the ritual's boundaries ...". The green sky is the client's own: ClientEvent 96
      "Q5853 - Calmwater Ritual" shows it in the Calmwater Commune for as long as this step is the player's current one;
    * lightning (Spell4 31813: 2 s cast, a 3 m circle, half the maximum health and a knockback) from 7 s on where the
      player stands, every 3.1 s, from 55 s every 1.4 s, and from 79 s more of it at random places in the circle;
    * at the end the bar goes, and the player has the Calmwater Buff (31847).

  Designed, because no recording shows it: a player who leaves the circle (the marker's radius) is warned with the
  client's own line 228288 and has `grace_ms/0` to return; one who stays away, dies or leaves the zone loses the ritual,
  and it begins again from the start when they stand in the circle.

  Each player has a ritual of their own. Its lightning can strike other players too, with or without the quest; the
  strikes at its player pause while they are out of the circle. Logs `[Ritual]`.
  """
  use BezgelorWorld.Script, map: 51, objectives: [8994]

  require Logger

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Hazard
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @quest 5853
  @objective 8994
  @gift_index 1

  @chanter 34_846
  @beam 27_009
  @bolt 26_509

  @hazard 91
  @lightning 31_813
  @buff 31_847

  # WorldLocation2 19605, the marker of 8895 and 8994.
  @center {2724.81, -1072.85, 1189.96}
  @radius 25.02

  @duration_ms 100_000
  @pulse_ms 1_000
  @grace_ms 10_000

  @thanks 277_568
  @gift_lines [234_980, 234_983, 234_922]
  @stages [
    {[1_000, 9_000, 12_000], [234_978, 234_981, 234_923]},
    {[26_000, 39_000, 46_500, 51_000], [234_979, 234_982, 234_935, 234_998]},
    {[68_000, 82_000], [234_997, 234_999]}
  ]

  @panel_ms 4_500
  @panel_text 229_281
  @leaving_text 228_288

  @first_strike_ms 7_000
  @fast_from_ms 55_000
  @scatter_from_ms 79_000
  @scatter_every_ms 700
  @scatter_radius 18.0
  @bolt_stays_ms 4_000
  # Hostile to every player, so that its telegraph is red and strikes them.
  @hostile 218

  # Spell4Effects 59753, the lightning's ForcedMove: 3 to 5 m, 1 s, 4 m high.
  @knock_min 3.0
  @knock_max 5.0
  @knock_flight %{ms: 1_000, height: 4.0}

  @doc "The ritual's circle: WorldLocation2 19605."
  def circle, do: %{world: 51, position: @center, radius: @radius}

  @doc "How long a player has to stay (ms)."
  def duration_ms, do: @duration_ms

  @doc "How long a player may be out of the circle before the ritual is lost (ms)."
  def grace_ms, do: @grace_ms

  @doc "The unit that casts the lightning, and the lightning's spell."
  def lightning, do: {@bolt, @lightning}

  @doc "The time from one strike at the player to the next, `elapsed` ms into the ritual."
  @spec strike_every_ms(non_neg_integer()) :: pos_integer()
  def strike_every_ms(elapsed) when elapsed < @fast_from_ms, do: 3_100
  def strike_every_ms(_elapsed), do: 1_400

  @doc "The chanters' lines of one ritual, `[{ms, text id}]`: each stage's lines in a drawn order."
  @spec lines() :: [{pos_integer(), pos_integer()}]
  def lines,
    do: Enum.flat_map(@stages, fn {times, texts} -> Enum.zip(times, Enum.shuffle(texts)) end)

  # -- the gifts -----------------------------------------------------------------------------------

  @impl true
  def on_load(_ctx), do: {[{:timer, :pulse, @pulse_ms}], %{runs: %{}, gifts: %{}}}

  @impl true
  # (accepting the quest reports a progress of 0, which is no gift)
  def on_objective_update(%{guid: guid} = player, @quest, @gift_index, progress, ctx)
      when progress >= 1 do
    s = Context.state(ctx)
    [line | rest] = with [] <- Map.get(s.gifts, guid, []), do: Enum.shuffle(@gift_lines)
    s = %{s | gifts: Map.put(s.gifts, guid, rest)}

    thanks = thanks(ctx, player, line)

    # The last gift begins the ritual, which brings the beams still missing.
    if open_step?(ctx, guid) do
      {started, s} = start(s, player, ctx)
      {thanks ++ started, s}
    else
      {thanks ++ [beam(guid)], s}
    end
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # The beams go when the quest is handed in or given up, or when the player leaves the zone.
  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, new, _old, ctx) when new not in [1, 2],
    do: forget(ctx, guid)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx), do: forget(ctx, guid, :clear)
  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- the ritual ----------------------------------------------------------------------------------

  @impl true
  def on_timer(:pulse, _data, ctx) do
    s = Context.state(ctx)

    {actions, s} =
      Enum.reduce(Map.keys(s.runs), {[], s}, fn guid, {actions, s} ->
        {more, s} = watch(s, guid, ctx)
        {actions ++ more, s}
      end)

    {actions, s} =
      for(
        p <- Context.players_in_range(ctx, @center, @radius),
        not is_map_key(s.runs, p.guid),
        begins?(ctx, p),
        do: p
      )
      |> Enum.reduce({actions, s}, fn player, {actions, s} ->
        {more, s} = start(s, player, ctx)
        {actions ++ more, s}
      end)

    {actions ++ [{:timer, :pulse, @pulse_ms}], s}
  end

  # The timers of a ritual's steps carry `from`, which tells them from an earlier ritual's.
  def on_timer({step, guid}, from, ctx), do: run_step(step, guid, from, ctx)
  def on_timer({:line, guid, text}, from, ctx), do: run_step({:line, text}, guid, from, ctx)
  def on_timer({:bolt_gone, name, n}, _data, _ctx), do: [{:despawn, {:spawned, {name, n}}}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp run_step(step, guid, from, ctx) do
    s = Context.state(ctx)

    with %{from: ^from} <- s.runs[guid],
         %{alive?: true} = player <- Context.player(ctx, guid) do
      step(step, player, from, s, ctx)
    else
      _ -> :ok
    end
  end

  defp step({:line, text}, _player, _from, _s, ctx), do: chant(ctx, text)

  defp step(:panel, %{guid: guid}, _from, _s, _ctx),
    do: [{:packet, guid, ServerStoryPanelCustomShow.new(:default, @panel_text)}]

  # No strike follows the player out of the circle, to people who have nothing to do with the ritual.
  defp step(:strike, %{guid: guid, position: at}, from, s, ctx) do
    bolt = if in_circle?(at), do: bolt(s.runs[guid], at), else: []
    bolt ++ [{:timer, {:strike, guid}, strike_every_ms(Context.now(ctx) - from), from}]
  end

  defp step(:scatter, %{guid: guid}, from, s, _ctx),
    do: bolt(s.runs[guid], scattered()) ++ [{:timer, {:scatter, guid}, @scatter_every_ms, from}]

  defp step(:done, %{guid: guid, name: name}, _from, s, _ctx) do
    Logger.info("[Ritual] #{name} has remained in the circle: the ritual is complete")

    {ended(guid) ++ [{:apply_aura, guid, @buff}, {:advance_objective, guid, @objective, 1}],
     %{s | runs: Map.delete(s.runs, guid)}}
  end

  defp step(_step, _player, _from, _s, _ctx), do: :ok

  defp start(s, %{guid: guid, name: name}, ctx) do
    Logger.info("[Ritual] #{name} begins the Calmwater Ritual")
    from = Context.now(ctx)

    timers =
      for({ms, text} <- lines(), do: {:timer, {:line, guid, text}, ms, from}) ++
        [
          {:timer, {:panel, guid}, @panel_ms, from},
          {:timer, {:strike, guid}, @first_strike_ms, from},
          {:timer, {:scatter, guid}, @scatter_from_ms, from},
          {:timer, {:done, guid}, @duration_ms, from}
        ]

    # The beams still missing: the third gift's, more after a relog, none when a lost ritual begins again.
    chanters = for c <- Context.creatures(ctx, @chanter), do: c.guid
    beams = List.duplicate(beam(guid), max(length(@gift_lines) - beams(ctx, guid), 0))

    {bar(guid, 0, :enable) ++ beams ++ timers,
     %{s | runs: Map.put(s.runs, guid, %{from: from, out: 0, chanters: chanters})}}
  end

  # Once a second: the bar, and whether the player is still there (`out`: the seconds out of the circle).
  defp watch(s, guid, ctx) do
    run = s.runs[guid]

    case Context.player(ctx, guid) do
      %{alive?: true, position: at} ->
        out = if in_circle?(at), do: 0, else: run.out + 1

        if out * @pulse_ms > @grace_ms do
          lose(s, guid, "left the circle")
        else
          warning =
            if out == 1,
              do: [{:packet, guid, ServerStoryPanelCustomShow.new(:urgent, @leaving_text)}],
              else: []

          {bar(guid, Context.now(ctx) - run.from, :update) ++ warning,
           put_in(s.runs[guid].out, out)}
        end

      _ ->
        lose(s, guid, "died or is gone")
    end
  end

  defp lose(s, guid, why) do
    Logger.info("[Ritual] player #{guid} #{why}: the ritual is lost")
    {ended(guid), %{s | runs: Map.delete(s.runs, guid)}}
  end

  defp ended(guid, bar \\ :remove), do: bar(guid, @duration_ms, bar)

  defp forget(ctx, guid, bar \\ :remove) do
    s = Context.state(ctx)
    running = if is_map_key(s.runs, guid), do: ended(guid, bar), else: []

    {running ++ [{:despawn, {:spawned, {:beam, guid}}}],
     %{s | runs: Map.delete(s.runs, guid), gifts: Map.delete(s.gifts, guid)}}
  end

  # -- the lightning -------------------------------------------------------------------------------

  # The tag's form, `{:hazard_..., integer}`, is the one the zone forgets with its unit (`Zone.ScriptHooks`). The chanters
  # are spared: the lightning's ForcedMove takes any unit within its circle and would throw them off their places.
  defp bolt(run, at) do
    {name, n} = tag = {:hazard_calmwater_lightning, System.unique_integer([:positive])}

    [
      {:spawn, @bolt, at, %{tag: tag, faction: @hostile}},
      {:set_flags, {:spawned, tag},
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:cast, {:spawned, tag}, @lightning, :self, spared: run.chanters},
      {:timer, {:bolt_gone, name, n}, @bolt_stays_ms}
    ]
  end

  # Within `@scatter_radius` of the centre, evenly over that area.
  defp scattered do
    {x, y, z} = @center
    r = @scatter_radius * :math.sqrt(:rand.uniform())
    angle = 2 * :math.pi() * :rand.uniform()
    {x + r * :math.cos(angle), y, z + r * :math.sin(angle)}
  end

  # The server moves no player for a creature's ForcedMove, so the knockback is made here.
  @impl true
  def on_creature_spell(%{creature_id: @bolt, position: from}, @lightning, hit, ctx) do
    for guid <- hit, %{alive?: true, position: at} <- [Context.player(ctx, guid)] do
      {:push, guid, on_ground(knocked_to(from, at)), flight: @knock_flight}
    end
  end

  def on_creature_spell(_caster, _spell, _hit, _ctx), do: :ok

  # Up a slope the flight ends on the ground, not inside it.
  defp on_ground({x, y, z}) do
    case BezgelorData.Terrain.height_at(51, x, z) do
      ground when is_number(ground) and ground > y -> {x, ground, z}
      _ -> {x, y, z}
    end
  end

  @doc "Where lightning at `from` throws a player at `at`: away from it, 3 to 5 m."
  @spec knocked_to({number(), number(), number()}, {number(), number(), number()}) ::
          {float(), float(), float()}
  def knocked_to({fx, _, fz}, {x, y, z}) do
    {dx, dz} = {x - fx, z - fz}
    length = :math.sqrt(dx * dx + dz * dz)

    {ux, uz} =
      if length < 0.1 do
        angle = 2 * :math.pi() * :rand.uniform()
        {:math.cos(angle), :math.sin(angle)}
      else
        {dx / length, dz / length}
      end

    metres = @knock_min + (@knock_max - @knock_min) * :rand.uniform()
    {x + ux * metres, y / 1, z + uz * metres}
  end

  defp in_circle?(at), do: Context.distance(at, @center) <= @radius

  # -- helpers -------------------------------------------------------------------------------------

  defp bar(guid, elapsed, action) do
    case Hazard.entry(@hazard) do
      nil -> []
      entry -> Hazard.packets(guid, entry, entry.meterMaxValue - elapsed / 1000, action)
    end
  end

  defp beam(guid),
    do: {:spawn, @beam, @center, %{tag: {:beam, guid}, only_for: guid, yaw: 0.0}}

  defp beams(ctx, guid), do: length(Context.spawned(ctx, {:beam, guid}))

  # The chanter the player gave the scales to is the one beside them.
  defp thanks(ctx, %{position: at}, line) do
    case Context.creatures(ctx, @chanter) do
      [] ->
        []

      chanters ->
        %{guid: chanter} = Enum.min_by(chanters, &Context.distance(&1.position, at))
        [{:say, chanter, {:text_id, @thanks}}, {:say, chanter, {:text_id, line}}]
    end
  end

  defp chant(ctx, text) do
    case Context.creatures(ctx, @chanter) do
      [] -> []
      chanters -> [{:say, Enum.random(chanters).guid, {:text_id, text}}]
    end
  end

  defp begins?(ctx, player),
    do: player.alive? and not player.arriving? and open_step?(ctx, player.guid)

  # The altars and the gifts done, the ritual not.
  defp open_step?(ctx, guid) do
    with 1 <- Context.quest_state(ctx, guid, @quest),
         [_, _, 0] <- Context.quest_objectives(ctx, guid, @quest) do
      log = Context.quest_log(ctx, guid)
      Enum.all?([0, @gift_index], &QuestLog.objective_complete?(log, @quest, &1))
    else
      _ -> false
    end
  end
end
