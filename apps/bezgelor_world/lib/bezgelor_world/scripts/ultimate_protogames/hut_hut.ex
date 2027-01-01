defmodule BezgelorWorld.Scripts.UltimateProtogames.HutHut do
  @moduledoc """
  Hut-Hut (objective 2675; Creature2 61417): the encounter block in `ultimate-protogames.json` (Swipe, Tackle, the
  linemen and special teams) plus **Going All The Way** and the football (`Football`). Research:
  `docs/dungeons/ultimate-protogames.md`, `docs/research/2026-10-12-ultimate-protogames.md`.

  Every 45 s (32 s in the last phase) he charges (Spell4 71261, a line that knocks down) behind an absorb shield
  (72695, 35 s), a share of his health (`extra.charge.shield_share`, a guess) that the group has to take off him:

    * the shield broken: **Fumble** - Butterfingers (72698, he is stunned), the 15 s Touchdown Vulnerability (71612), and the
      Protostar Intern flies out of his hands; the map script hears `fumble` (and `fumble_30` within 30 s of the pull: 2878);
    * the shield held: **he scores** and dances (Celebration Dance 71709, Lowered Morale 71710); the map script hears
      `hut_scored` (the optional "Shut Out", 2882, is lost).

  Who walks up to the Intern holds him, rooted, with the client's bar of one button, "The Forward Pass" (71373, 71353). The
  group passes him into the end zone at the far end of the field. **Touchdown**: the map script hears `touchdown`, and
  `teamwork` when the Intern never fell to the ground (2879).
  Then another one lies in the group's half for 45 s: the **extra point** (`extra_point`, 4541; `slick_moves` without a fall,
  2880). When his next charge begins, Hut-Hut takes back an Intern that is still in play. A Force Fumble (72772) of the Special
  Teams that hits the holder makes them drop him.
  """
  use BezgelorWorld.Scripts.UltimateProtogames.Boss

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.UltimateProtogames.{Boss, Football}

  @fumble_window_ms 30_000

  # Creature2 61714 "Hut-Hut - Football", the root and the bar of its holder, and the Special Teams' Force Fumble.
  @intern 61_714
  @friendly 219
  @holds 71_373
  @force_fumble 72_772
  @look_ms 250

  # The announcer's lines. Nothing in the tables says who speaks them: Hut-Hut's unit does here.
  @rushes 623_030
  @free 656_661
  @scored 656_668
  @extra 589_671
  @extra_failed 623_450

  @impl true
  def on_load(ctx), do: Encounter.chain(Boss.on_load(ctx), ctx, fn ctx -> {[], Map.merge(state(ctx), %{charge: nil, scored: 0, fumbles: 0, balls: %{}, thrown: 0, looking: false})} end)

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(Boss.on_enter_combat(target, ctx), ctx, fn ctx ->
      {[{:timer, :charge_begin, cfg(ctx)["first_ms"] || 20_000}], state(ctx)}
    end)
  end

  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(Boss.on_damaged(attacker, amount, ctx), ctx, fn ctx -> absorb(ctx, amount) end)
  end

  @impl true
  def on_timer(:charge_begin, _data, ctx) do
    s = state(ctx)
    c = cfg(ctx)

    case {s.phase, s.charge, owner(ctx)} do
      {phase, nil, %{max_health: max}} when phase != nil and is_integer(max) ->
        shield = trunc(max * (c["shield_share"] || 0.035))
        {taken_back, s} = clear(s, &(&1.kind == :play))

        {taken_back ++ [line(@rushes), {:cast, :self, c["spell"], :target}, {:timer, :charge_end, c["shield_ms"] || 35_000}],
         %{s | charge: %{left: shield, at: now(ctx)}}}

      _ ->
        :ok
    end
  end

  # The shield held: he scores.
  def on_timer(:charge_end, _data, ctx) do
    s = state(ctx)
    c = cfg(ctx)

    if s.charge do
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: args(ctx).name, mechanic: "going all the way", outcome: "scored"})

      {[{:cast, :self, c["dance_spell"], :self}, Boss.map_event(ctx, "hut_scored"), {:timer, :charge_begin, every(ctx) + (c["dance_ms"] || 5_000)}],
       %{s | charge: nil, scored: s.scored + 1}}
    else
      :ok
    end
  end

  # The Interns in play: who picks one up, catches one, loses one or scores.
  def on_timer(:football, _data, ctx) do
    s = %{state(ctx) | looking: false}
    players = for p <- Context.players(ctx), p.alive?, into: %{}, do: {p.guid, p.position}

    {actions, s} = Enum.reduce(s.balls, {[], s}, fn {tag, _}, {actions, s} -> played(s, actions, tag, players, ctx) end)
    {look, s} = look(s)
    {actions ++ look, s}
  end

  # The Intern of an extra point, unless the fight is over.
  def on_timer(:extra_point, _data, ctx) do
    case state(ctx) do
      %{phase: nil} ->
        :ok

      s ->
        at = Football.ahead(field(ctx), football(ctx)["extra_at"])
        {actions, s} = put(s, Football.extra(at, now(ctx), now(ctx) + football(ctx)["extra_ms"]))
        {look, s} = look(s)
        {[line(@extra) | actions] ++ look, s}
    end
  end

  def on_timer(name, data, ctx), do: Boss.on_timer(name, data, ctx)

  # The bar's button (`ForwardPass`).
  @impl true
  def on_signal(:intern_thrown, player, ctx) do
    s = state(ctx)

    with {tag, ball} <- held(s, player),
         %{alive?: true, position: from, rotation: {yaw, _, _}} <- Context.player(ctx, player) do
      {actions, s} = put(%{s | balls: Map.delete(s.balls, tag)}, Football.pass(ball, field(ctx), from, yaw, now(ctx)))
      {let_go(player) ++ actions, s}
    else
      _ -> :ok
    end
  end

  def on_signal(:spell_hit, %{spell: @force_fumble, hit: hit}, ctx) do
    s = state(ctx)

    Enum.reduce(hit, {[], s}, fn player, {actions, s} ->
      case held(s, player) do
        {tag, ball} ->
          {more, s} = put(%{s | balls: Map.delete(s.balls, tag)}, Football.drop(ball, now(ctx)))
          {actions ++ let_go(player) ++ more, s}

        nil ->
          {actions, s}
      end
    end)
  end

  def on_signal(name, data, ctx), do: Boss.on_signal(name, data, ctx)

  @impl true
  def on_evade(ctx), do: Encounter.chain(Boss.on_evade(ctx), ctx, &reset/1)

  @impl true
  def on_death(killer, ctx), do: Encounter.chain(Boss.on_death(killer, ctx), ctx, &reset/1)

  defp reset(ctx) do
    {actions, s} = clear(state(ctx), fn _ -> true end)
    {[{:cancel_timer, :extra_point}, {:cancel_timer, :football} | actions], %{s | charge: nil, looking: false}}
  end

  # Damage taken breaks the shield; the last point is the Fumble.
  defp absorb(ctx, amount) do
    s = state(ctx)

    case s.charge do
      %{left: left} = charge ->
        left = left - amount

        if left > 0 do
          {[], %{s | charge: %{charge | left: left}}}
        else
          c = cfg(ctx)
          since = now(ctx) - (s.engaged_at || now(ctx))
          Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: args(ctx).name, mechanic: "going all the way", outcome: "fumble"})
          fast = if since <= @fumble_window_ms, do: [Boss.map_event(ctx, "fumble_30")], else: []

          {ball, s} = lose_intern(%{s | charge: nil, fumbles: s.fumbles + 1}, ctx)

          {[{:cancel_timer, :charge_end}, {:cast, :self, c["fumble_spell"], :self}, {:cast, :self, c["moo_spell"], :self}, Boss.map_event(ctx, "fumble")] ++ fast ++
             [{:timer, :charge_begin, every(ctx)}, line(@free)] ++ ball, s}
        end

      _ ->
        :ok
    end
  end

  # -- the football -----------------------------------------------------------------------------------

  defp lose_intern(s, ctx) do
    [least, most] = football(ctx)["fumble_metres"]
    ball = Football.fumble(field(ctx), owner(ctx).position, :rand.uniform() * 2 * :math.pi(), least + :rand.uniform() * (most - least), now(ctx))
    {actions, s} = put(s, ball)
    {look, s} = look(s)
    {actions ++ look, s}
  end

  # An Intern comes into play, in the air or on the ground: a unit of its own for each way it goes.
  defp put(s, ball) do
    tag = {:intern, s.thrown}

    flies =
      case ball.where do
        {:flies, _} ->
          {to, speed} = Football.flies_to(ball)
          [{:move_to, {:spawned, tag}, to, speed}]

        _ ->
          []
      end

    {[
       {:spawn, @intern, ball.at, %{tag: tag, keep_height: true, aggro: false, faction: @friendly}},
       {:set_flags, {:spawned, tag}, %{invulnerable: true, passive: true, never_fights: true}},
       {:auto_attack, {:spawned, tag}, false}
     ] ++ flies, %{s | balls: Map.put(s.balls, tag, ball), thrown: s.thrown + 1}}
  end

  defp played(s, actions, tag, players, ctx) do
    # (nobody holds two)
    free = Map.drop(players, for({other, %{where: {:held, guid}}} <- s.balls, other != tag, do: guid))
    was = s.balls[tag].where
    {ball, what} = Football.look(s.balls[tag], field(ctx), free, now(ctx))
    s = put_in(s.balls[tag], ball)
    gone = [{:despawn, {:spawned, tag}}]
    out = %{s | balls: Map.delete(s.balls, tag)}

    case {what, was} do
      {nil, _} ->
        {actions, s}

      {{:taken, player}, _} ->
        {actions ++ gone ++ [{:apply_aura, player, @holds}], s}

      # Its holder fell or left.
      {:down, {:held, player}} ->
        {more, s} = put(out, ball)
        {actions ++ let_go(player) ++ more, s}

      # (its unit lies where it came down)
      {:down, _} ->
        {actions, s}

      {:scored, {:held, player}} ->
        {actions ++ let_go(player) ++ scored(ball, ctx), out}

      {:over, _} ->
        {actions ++ gone ++ holder(ball) ++ [line(@extra_failed)], out}
    end
  end

  defp scored(%{kind: :play} = ball, ctx) do
    mechanic(ctx, "touchdown")

    [line(@scored), Boss.map_event(ctx, "touchdown"), {:timer, :extra_point, football(ctx)["extra_after_ms"]}] ++
      clean(ball, ctx, "teamwork")
  end

  defp scored(%{kind: :extra} = ball, ctx) do
    mechanic(ctx, "extra point")
    [line(@scored), Boss.map_event(ctx, "extra_point")] ++ clean(ball, ctx, "slick_moves")
  end

  defp clean(%{dropped?: true}, _ctx, _event), do: []
  defp clean(_ball, ctx, event), do: [Boss.map_event(ctx, event)]

  # Those that `leaves?` picks are out of play.
  defp clear(s, leaves?) do
    {out, left} = Enum.split_with(s.balls, fn {_, ball} -> leaves?.(ball) end)
    {Enum.flat_map(out, fn {tag, ball} -> holder(ball) ++ [{:despawn, {:spawned, tag}}] end), %{s | balls: Map.new(left)}}
  end

  defp held(s, player), do: Enum.find(s.balls, fn {_, ball} -> ball.where == {:held, player} end)

  # The root and the bar go with the Intern.
  defp let_go(player), do: [{:remove_aura, player, @holds}]
  defp holder(%{where: {:held, player}}), do: let_go(player)
  defp holder(_ball), do: []

  # One timer for all of them, while there is one.
  defp look(%{looking: false, balls: balls} = s) when map_size(balls) > 0, do: {[{:timer, :football, @look_ms}], %{s | looking: true}}
  defp look(s), do: {[], s}

  defp line(id), do: {:yell, :self, {:line, id}}
  defp mechanic(ctx, outcome), do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: args(ctx).name, mechanic: "football", outcome: outcome})

  defp football(ctx), do: Map.get(args(ctx).extra || %{}, "football", %{})
  defp field(ctx), do: Football.field(football(ctx)["middle"], football(ctx)["end_zone"])

  defp cfg(ctx), do: Map.get(args(ctx).extra || %{}, "charge", %{})

  defp every(ctx) do
    list = cfg(ctx)["every_ms"] || [45_000]
    Enum.at(list, min(max((state(ctx).phase || 1) - 1, 0), length(list) - 1))
  end
end

defmodule BezgelorWorld.Scripts.UltimateProtogames.ForwardPass do
  @moduledoc "\"The Forward Pass\" (Spell4 71353), the button of who holds the Protostar Intern: he flies (`UltimateProtogames.HutHut`)."
  use BezgelorWorld.Script, spell: 71_353

  @impl true
  def on_cast(player, _spell4_id, _targets, _ctx), do: [{:signal, {:creature_id, 61_417}, :intern_thrown, player}]
end
