defmodule BezgelorWorld.Scripts.SquirgAttack do
  @moduledoc """
  The squirg a player sends at the other side's soldiers: "The Squirg and I" (Quest2 8811 Exile, 8817 Dominion; Whitevale;
  GitHub #2994, #2563) and "The Enemy of My Enemy" (9596 Exile, 9597 Dominion; The Defile). The step (type 11) counts ten
  casts of "Squirg Attack!" (Spell4 45285, 45317, 72895, 72896), whose one row is a Fluff on the caster; what is seen was
  the server's.

  From the client's tables:

    * **The companion**, a Creature2 of its own: Odd Squirg 46538, Corrupted Squirg 63209 ("... - Companion").
    * **On the head:** "Squirg Helm" (45290, 72894), a DisguiseOutfit on the target with its stunned animation ("There's a
      Squirg on its head!"). A target under it is refused (prerequisites 18880, 31183).
    * **One at a time:** the attack leaves an aura on its caster until it is taken off ("Your Squirg is attacking a member
      of the opposite faction!"), and a caster under it is refused ("Your Squirg is attacking another target", 18877).
    * **The soldiers of Whitevale** are level 60, and each has a level 25 twin, "... - Q8811/Q8817" (48380 to 48382). Those
      of the Sonic Plaza have the quest's level, and no twin.
    * **The receiver** of 8811 and 8817 is a third Odd Squirg (46670), and Quest2 names no place for it.

  A recording of 8817 (https://www.youtube.com/watch?v=uueIsInCGe8&t=1150, to 24:58) shows the squirg join its player as
  the quest is accepted, follow for as long as it is held and go as it is abandoned. A player's guide of 2014
  (https://www.youtube.com/watch?v=YFmyiAOrZ6w) tells the rest: the soldiers are level 25 for the quest, "the squirg will
  go and suck on their head and then you'll just have to fight them".

  So the squirg runs to the target; a soldier with a twin leaves the player's view and the twin stands in his place, for
  that player alone (nobody waits for a soldier another player fights); he wears the squirg and fights the player. The
  squirg comes back when the fight is over, and the aura is off by then. Once 8811 or 8817 is achieved the player's
  squirg is the receiver. An enemy player wears it for `player_ms/0`. No recording of an attack or of
  the hand-in is known: how fast it runs, when a soldier is back and that the receiver walks along are designed
  (docs/design/designed-values.md).

  `BezgelorWorld.Scripts.SquirgAttack.Cast` hears the casts, in every world.
  """
  use BezgelorWorld.Script, map: [51, 1061]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.VanityPets

  @accepted 1
  @achieved 2

  @quests [
    %{
      quest: 8811,
      objective: 15_814,
      world: 51,
      spell: 45_285,
      helm: 45_290,
      giver: 46_520,
      companion: 46_538,
      receiver: 46_670,
      enemy: 166,
      soldiers: [25_028, 24_309],
      twins: %{25_028 => 48_381, 24_309 => 48_382}
    },
    %{
      quest: 8817,
      objective: 15_823,
      world: 51,
      spell: 45_317,
      helm: 45_290,
      giver: 46_520,
      companion: 46_538,
      receiver: 46_670,
      enemy: 167,
      soldiers: [24_033],
      twins: %{24_033 => 48_380}
    },
    %{
      quest: 9596,
      objective: 18_364,
      world: 1061,
      spell: 72_895,
      helm: 72_894,
      giver: nil,
      companion: 63_209,
      receiver: nil,
      enemy: 166,
      soldiers: Enum.to_list(54_840..54_845) ++ Enum.to_list(54_850..54_855),
      twins: %{}
    },
    %{
      quest: 9597,
      objective: 18_365,
      world: 1061,
      spell: 72_896,
      helm: 72_894,
      giver: nil,
      companion: 63_209,
      receiver: nil,
      enemy: 167,
      soldiers:
        Enum.to_list(54_824..54_829) ++
          Enum.to_list(54_834..54_839) ++ [63_693, 63_694, 63_695, 63_697, 63_698],
      twins: %{}
    }
  ]

  @tick_ms 500
  # A leg of its walk: a little more than the time to the next look (as `BezgelorWorld.Scripts.QuestCompanions`).
  @leg_ms 600
  # A giver nearer than this to who accepts is the one the squirg takes the place of.
  @giver_m 15.0
  # Within this of the receiver that stands in the pond the player's own is not needed.
  @pond_m 20.0

  # Designed. A squirg farther than `@behind_m` from its player is put beside them before it is sent.
  @behind_m 15.0
  @run_speed 12.0
  @player_ms 10_000
  # A player farther than this from who wears the squirg has got away.
  @lost_m 60.0

  @inert %{passive: true, stationary: true, invulnerable: true, untargetable: true}
  # The house rule for a unit a script brings against a player; no recording shows what a twin gave.
  @twin %{no_loot: true, no_experience: true, own_abilities: true}

  # The same enemy player counts again after this, as a soldier does after his respawn time.
  @same_player_ms 300_000

  @doc """
  The quests, each with its spells and units: `enemy` is the faction and `soldiers` the creatures its step counts (the
  TargetGroup of its QuestObjective).
  """
  def quests, do: @quests

  @doc "How fast the squirg runs to its target (m/s)."
  def run_speed, do: @run_speed

  @doc "How long an enemy player wears the squirg (ms)."
  def player_ms, do: @player_ms

  @doc "The quest whose attack Spell4 `spell4_id` is."
  def by_spell(spell4_id), do: Enum.find(@quests, &(&1.spell == spell4_id))

  @doc "Does the step of quest `q` count `unit` (a view of `Script.Context`)?"
  def counts?(q, %{type: :player, faction: faction}), do: faction == q.enemy

  def counts?(q, %{creature_id: id, faction: faction}),
    do: id in q.soldiers or faction == q.enemy

  @doc "How long a use of `unit` holds (ms)."
  def holds_ms(_ctx, %{type: :player}), do: @same_player_ms
  def holds_ms(ctx, %{guid: guid}), do: Context.use_ms(ctx, guid)

  @impl true
  def on_load(ctx) do
    quests = Enum.filter(@quests, &(&1.world == ctx.world_id))
    # `used`: per player, the units whose use does not count again yet, with the time it does.
    {[{:timer, :tick, @tick_ms}],
     %{quests: quests, runs: %{}, used: %{}, pond: pond(ctx.world_id)}}
  end

  # -- its player's quest ------------------------------------------------------------------------

  @impl true
  def on_quest_state_change(%{guid: guid}, quest_id, new, _old, ctx) do
    s = state(ctx)

    case Enum.find(s.quests, &(&1.quest == quest_id)) do
      nil -> :ok
      q when new == @accepted -> join(s, q, guid, ctx)
      _q when new == @achieved -> change(s, guid, ctx)
      _ -> leave(%{s | used: Map.delete(s.used, guid)}, guid)
    end
  end

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx), do: leave(state(ctx), guid)
  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- the attack ----------------------------------------------------------------------------------

  @impl true
  def on_signal({:squirg_sent, spell4_id}, %{player: guid, target: target}, ctx) do
    s = state(ctx)

    with %{} = q <- Enum.find(s.quests, &(&1.spell == spell4_id)),
         false <- used?(s, guid, target, ctx),
         %{position: to, alive?: true} = unit <- unit(ctx, target),
         true <- counts?(q, unit),
         %{} = player <- Context.player(ctx, guid) do
      {placed, from} = starts(s, q, player, ctx)
      ms = max(round(Context.distance(from, to) / @run_speed * 1000), 1)
      run = %{quest: q, phase: :runs, target: target}

      {placed ++
         [
           {:move_to, {:spawned, tag(guid)}, to, @run_speed},
           {:timer, {:lands, guid}, ms}
         ], put_run(s, guid, run)}
    else
      _ -> home(s, guid, nil, ctx)
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = state(ctx)

    {actions, s} =
      for(guid <- Context.players_on_quests(ctx, Enum.map(s.quests, & &1.quest)), do: guid)
      |> Enum.reduce({[], s}, fn guid, {actions, s} ->
        {more, s} = look(s, guid, ctx)
        {actions ++ more, s}
      end)

    {actions ++ [{:timer, :tick, @tick_ms}], s}
  end

  def on_timer({:lands, guid}, _data, ctx) do
    s = state(ctx)

    with %{phase: :runs, target: target} = run <- s.runs[guid],
         %{alive?: true} = unit <- unit(ctx, target) do
      {actions, run} = sits(run, guid, unit)

      {[{:despawn, {:spawned, tag(guid)}} | actions],
       s |> put_run(guid, run) |> mark_used(guid, unit, ctx)}
    else
      _ -> home(s, guid, nil, ctx)
    end
  end

  # An enemy player's time is up.
  def on_timer({:lets_go, guid}, target, ctx) do
    s = state(ctx)

    case s.runs[guid] do
      %{phase: :sits, target: ^target} -> home(s, guid, position(ctx, target), ctx)
      _ -> :ok
    end
  end

  # The soldier a twin stood in for is there again.
  def on_timer({:back, guid, soldier}, _data, _ctx), do: [{:show_to, guid, soldier}]
  def on_timer(_name, _data, _ctx), do: :ok

  # One whose use does not count again yet can still be seen and pressed: the squirg is not sent at them a second time.
  defp used?(s, guid, target, ctx) do
    case s.used[guid][target] do
      nil -> false
      until -> now(ctx) < until
    end
  end

  defp mark_used(s, guid, unit, ctx) do
    until = now(ctx) + holds_ms(ctx, unit)
    %{s | used: Map.update(s.used, guid, %{unit.guid => until}, &Map.put(&1, unit.guid, until))}
  end

  # The squirg sits on the head of `unit`, who fights the player.
  defp sits(run, guid, %{type: :player, guid: target}) do
    {[
       {:advance_objective, guid, run.quest.objective, 1},
       {:apply_aura, target, run.quest.helm},
       {:timer, {:lets_go, guid}, @player_ms, target}
     ], %{run | phase: :sits}}
  end

  defp sits(run, guid, unit) do
    case run.quest.twins[unit.creature_id] do
      nil ->
        # (`keep_cast`: a cast he has under way goes on)
        {[
           {:apply_aura, unit.guid, run.quest.helm, unit.guid, keep_cast: true},
           {:engage, unit.guid, guid}
         ], %{run | phase: :sits}}

      twin ->
        who = {:spawned, twin_tag(guid)}

        {[
           # (from an earlier fight with him, which would show him in this one)
           {:cancel_timer, {:back, guid, unit.guid}},
           {:hide_from, guid, unit.guid},
           {:spawn, twin, unit.position,
            only_for: guid,
            tag: twin_tag(guid),
            yaw: elem(unit.rotation, 0),
            wears: outfit(run.quest.helm)},
           {:set_flags, who, @twin},
           {:apply_aura, who, run.quest.helm},
           {:engage, who, guid}
         ], %{run | phase: :sits, target: :twin} |> Map.put(:soldier, unit.guid)}
    end
  end

  # The Creature2OutfitInfo the helm puts on (its DisguiseOutfit row).
  defp outfit(helm) do
    Enum.find_value(BezgelorData.Store.get_spell4_effects(helm), fn row ->
      if row.effectType == 112, do: Map.get(row, :dataBits00)
    end)
  end

  # -- the end of the fight ------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player, guid: guid}, _killer, ctx), do: leave(state(ctx), guid)
  def on_unit_death(unit, _killer, ctx), do: over(unit, ctx)

  # (a soldier of the plaza can be fought by more than one player)
  defp over(unit, ctx) do
    s = state(ctx)

    # A dead one's next life counts at once.
    s = %{
      s
      | used: Map.new(s.used, fn {player, used} -> {player, Map.delete(used, unit.guid)} end)
    }

    for({guid, run} <- s.runs, victim?(run, guid, unit.guid, ctx), do: {guid, run})
    |> Enum.reduce({[], s}, fn {guid, run}, {actions, s} ->
      {more, s} = home(s, guid, unit.position, ctx)
      {actions ++ soldier_back(run, guid, :dead, ctx) ++ more, s}
    end)
  end

  defp victim?(%{phase: :sits, target: :twin}, guid, unit, ctx),
    do: unit in Context.spawned(ctx, twin_tag(guid))

  defp victim?(%{phase: :sits, target: target}, _guid, unit, _ctx), do: target == unit
  defp victim?(_run, _guid, _unit, _ctx), do: false

  # The soldier is back one respawn time after the fight. A dead twin lies there as any corpse does; one who lost his player
  # goes.
  defp soldier_back(%{soldier: soldier}, guid, how, ctx) do
    gone = if how == :evades, do: [{:despawn, {:spawned, twin_tag(guid)}}], else: []
    gone ++ [{:timer, {:back, guid, soldier}, Context.use_ms(ctx, soldier)}]
  end

  defp soldier_back(_run, _guid, _how, _ctx), do: []

  # The squirg is with its player again, from `from` (nil: where it is now); the next attack can be sent.
  defp home(s, guid, from, ctx) do
    run = s.runs[guid]
    s = %{s | runs: Map.delete(s.runs, guid)}
    ends = if run, do: let_go(run, guid), else: []

    back =
      with true <- from != nil or Context.spawned(ctx, tag(guid)) == [],
           %{alive?: true} = player <- Context.player(ctx, guid),
           id when id != nil <- squirg(s, player, ctx) do
        appear(id, guid, from || beside(player))
      else
        _ -> []
      end

    {ends ++ ready(s, guid, ctx) ++ back, s}
  end

  defp ready(s, guid, ctx),
    do:
      for(q <- s.quests, Context.has_aura?(ctx, guid, q.spell), do: {:remove_aura, guid, q.spell})

  defp let_go(%{phase: :sits, target: :twin, quest: q}, guid),
    do: [{:remove_aura, {:spawned, twin_tag(guid)}, q.helm, :any}]

  defp let_go(%{phase: :sits, target: target, quest: q}, _guid),
    do: [{:remove_aura, target, q.helm, :any}]

  defp let_go(_run, _guid), do: []

  # -- with its player -----------------------------------------------------------------------------

  defp look(s, guid, ctx) do
    player = Context.player(ctx, guid)

    cond do
      player == nil or not player.alive? or player.arriving? ->
        {[], s}

      Map.has_key?(s.runs, guid) ->
        out(s, s.runs[guid], player, ctx)

      # (an aura with no attack under way must not stay: a relog, a death or another zone with the squirg out)
      true ->
        with({actions, s} <- follow(s, player, ctx), do: {ready(s, guid, ctx) ++ actions, s})
    end
  end

  # The fight is over also when whoever wears the squirg has given up (at his leash, or with nobody to fight), and for a
  # player who has got away.
  defp out(s, %{phase: :sits} = run, %{guid: guid} = player, ctx) do
    case victim(run, guid, ctx) do
      %{type: :player} ->
        {[], s}

      victim ->
        if victim != nil and victim.in_combat? and
             Context.distance(victim.position, player.position) <= @lost_m do
          {[], s}
        else
          {actions, s} = home(s, guid, beside(player), ctx)
          {soldier_back(run, guid, :evades, ctx) ++ actions, s}
        end
    end
  end

  defp out(s, _run, _player, _ctx), do: {[], s}

  defp victim(%{target: :twin}, guid, ctx) do
    # (the last: the bodies of earlier twins lie under the same tag)
    case List.last(Context.spawned(ctx, twin_tag(guid))) do
      nil -> nil
      twin -> Context.creature(ctx, twin)
    end
  end

  defp victim(%{target: target}, _guid, ctx), do: unit(ctx, target)

  defp follow(s, %{guid: guid} = player, ctx) do
    wanted = squirg(s, player, ctx)

    case {wanted, Enum.map(Context.spawned(ctx, tag(guid)), &Context.creature(ctx, &1))} do
      {nil, []} ->
        {[], s}

      {nil, _} ->
        {[{:despawn, {:spawned, tag(guid)}}], s}

      {_, []} ->
        {appear(wanted, guid, beside(player)), s}

      {_, [%{creature_id: ^wanted} = squirg]} ->
        {walk(squirg, player), s}

      {_, [%{position: here} | _]} ->
        {[{:despawn, {:spawned, tag(guid)}} | appear(wanted, guid, here)], s}

      _ ->
        {[], s}
    end
  end

  defp walk(%{guid: squirg, creature_id: id, position: here}, player) do
    case VanityPets.leg(here, player.position, @leg_ms) do
      nil -> []
      {:walk, to, speed} -> [{:move_to, squirg, to, speed}]
      {:place, to} -> [{:despawn, squirg} | appear(id, player.guid, to)]
    end
  end

  # The squirg the player should have beside them now: the companion while the quest is open, the receiver once it is
  # achieved, but beside the one that stands in the pond none.
  defp squirg(s, player, ctx) do
    Enum.find_value(s.quests, fn q ->
      case Context.quest_state(ctx, player.guid, q.quest) do
        @accepted -> q.companion
        @achieved -> if q.receiver && not at_pond?(s, player), do: q.receiver
        _ -> nil
      end
    end)
  end

  # The place of the receiver that stands in the pond, read once from the designed spawns.
  defp pond(world_id) do
    Enum.find_value(BezgelorWorld.DesignedSpawns.for_world(world_id), fn spawn ->
      if spawn.creature_id in Enum.map(@quests, & &1.receiver), do: List.to_tuple(spawn.position)
    end)
  end

  defp at_pond?(%{pond: nil}, _player), do: false

  defp at_pond?(%{pond: pond}, player),
    do: Context.distance(pond, player.position) <= @pond_m

  defp join(s, q, guid, ctx) do
    with %{} = player <- Context.player(ctx, guid),
         [] <- Context.spawned(ctx, tag(guid)) do
      near = if q.giver, do: ctx |> Context.creatures(q.giver) |> Enum.filter(&close?(&1, player))

      case near do
        [giver | _] -> {appear(q.companion, guid, giver.position, elem(giver.rotation, 0)), s}
        _ -> {appear(q.companion, guid, beside(player)), s}
      end
    else
      _ -> {[], s}
    end
  end

  defp close?(giver, player), do: Context.distance(giver.position, player.position) <= @giver_m

  # The step is done: a squirg that is out comes back as the receiver, one that follows is it now.
  defp change(s, guid, ctx) do
    if Map.has_key?(s.runs, guid), do: {[], s}, else: look(s, guid, ctx)
  end

  defp leave(s, guid) do
    actions =
      case s.runs[guid] do
        nil -> []
        run -> let_go(run, guid) ++ lost(run, guid)
      end

    {actions ++
       [{:despawn, {:spawned, tag(guid)}} | for(q <- s.quests, do: {:remove_aura, guid, q.spell})],
     %{s | runs: Map.delete(s.runs, guid)}}
  end

  defp lost(%{soldier: soldier}, guid),
    do: [{:despawn, {:spawned, twin_tag(guid)}}, {:show_to, guid, soldier}]

  defp lost(_run, _guid), do: []

  defp appear(id, guid, position, yaw \\ 0.0) do
    [
      {:spawn, id, position, only_for: guid, tag: tag(guid), yaw: yaw},
      {:set_flags, {:spawned, tag(guid)}, @inert}
    ]
  end

  defp beside(%{position: {x, y, z}}), do: {x + VanityPets.follow_distance(), y, z}

  # Where the squirg starts from, and what puts it there: its own place, or beside its player when it has not caught up
  # with them yet (they came by a mount or a teleport), so that nobody waits for it to cross the zone.
  defp starts(s, q, %{guid: guid} = player, ctx) do
    with [squirg | _] <- Context.spawned(ctx, tag(guid)),
         %{position: here} <- Context.creature(ctx, squirg),
         true <- Context.distance(here, player.position) <= @behind_m do
      {[], here}
    else
      _ ->
        at = beside(player)
        # (the last attack of a quest with no receiver: the step is done as it is sent)
        id = squirg(s, player, ctx) || q.companion
        {[{:despawn, {:spawned, tag(guid)}} | appear(id, guid, at)], at}
    end
  end

  defp unit(ctx, guid), do: Context.creature(ctx, guid) || Context.player(ctx, guid)
  defp position(ctx, guid), do: with(%{position: at} <- unit(ctx, guid), do: at)

  defp tag(guid), do: {:squirg, guid}
  defp twin_tag(guid), do: {:twin, guid}
  defp put_run(s, guid, run), do: %{s | runs: Map.put(s.runs, guid, run)}
end

defmodule BezgelorWorld.Scripts.SquirgAttack.Cast do
  @moduledoc """
  The casts of "Squirg Attack!" (`BezgelorWorld.Scripts.SquirgAttack`). In the quest's own world the squirg is sent. In any
  other the player has none with them, but the client offers the attack there too (the step takes enemy players and troops
  anywhere): the target wears the squirg at once, for `SquirgAttack.player_ms/0`, and the caster's aura ends with that.
  """
  use BezgelorWorld.Script, spell: [45_285, 45_317, 72_895, 72_896]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.SquirgAttack

  # `used`: per player, the players they had wear it and until when those do not count again.
  @impl true
  def on_load(_ctx), do: {[], %{used: %{}}}

  @impl true
  def on_cast(player, spell4_id, hit, ctx) do
    q = SquirgAttack.by_spell(spell4_id)
    target = Enum.find(hit, &(&1 != player))

    if ctx.world_id == q.world,
      do: [{:signal, :map, {:squirg_sent, spell4_id}, %{player: player, target: target}}],
      else: elsewhere(q, player, target && unit(ctx, target), ctx)
  end

  @impl true
  def on_timer({:lets_go, player, target}, {spell4_id, helm}, _ctx),
    do: [{:remove_aura, target, helm, :any}, {:remove_aura, player, spell4_id}]

  defp elsewhere(q, player, unit, ctx) do
    s = state(ctx)

    if unit == nil or not SquirgAttack.counts?(q, unit) or used?(s, player, unit, ctx) do
      [{:remove_aura, player, q.spell}]
    else
      let_go =
        {:timer, {:lets_go, player, unit.guid}, SquirgAttack.player_ms(), {q.spell, q.helm}}

      case unit do
        # (a creature the step counts has counted with the cast)
        %{type: :creature} ->
          [{:apply_aura, unit.guid, q.helm, unit.guid, keep_cast: true}, let_go]

        _ ->
          until = now(ctx) + SquirgAttack.holds_ms(ctx, unit)
          used = Map.update(s.used, player, %{unit.guid => until}, &Map.put(&1, unit.guid, until))

          {[
             {:advance_objective, player, q.objective, 1},
             {:apply_aura, unit.guid, q.helm},
             let_go
           ], %{s | used: used}}
      end
    end
  end

  defp used?(s, player, unit, ctx), do: now(ctx) < (s.used[player][unit.guid] || now(ctx))
  defp unit(ctx, guid), do: Context.creature(ctx, guid) || Context.player(ctx, guid)
end
