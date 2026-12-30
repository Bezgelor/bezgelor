defmodule BezgelorWorld.Scripts.WarplotBattle do
  @moduledoc """
  The warplot battle (world 1610): the map script that turns the rules of `BezgelorWorld.Warplots.Battle` into units,
  public events and the finish, with the data of the client's tables (`BezgelorData.Warplots`).

  ## In the order of a match

    * **load**: the five Nano-Pak nodes stand on the field;
    * **initialized**: the two warplots are known (`BezgelorWorld.Warplots.Field`): the building of each plug stands on
      its plot, and the two generators of each side;
    * **preparation**: public events 253 (Energy, Nano-Paks, generators, nodes) and 531 (its sub event) start, with the
      sub events of the plugs that stand;
    * **in progress**: the guards appear and the battle is fought. Once a second the rules move on, and every player
      gets their team's Nano-Paks, what their rank may do, the bar of the abilities and the buffs of the small plugs;
    * **finish**: the last generator or the last Energy of a team. The events end, the warparties are paid
      (`{:pvp, :warplot_result, ...}`), and the group finder announces the result and pays each player.

  ## Units

  Each is spawned with a tag that says what it is: `{:node, id}`, `{:generator, team, sector}`, `{:structure, team, plot}`,
  `{:guard, slot}` with `slot = {team, plot, :stationed | :mobile, n}`, `{:reinforcement, team}`, `{:boss, team}` and
  `{:strike, team}`. A structure never dies: at the end of its health it gives up (`yields_at`), its plug stops working
  and it stays there to be repaired. An upgrade puts it down again, because the client reads a structure's tier only as
  the unit is created.

  ## What players do

    * a **node** is used (the client's ten second cast);
    * the **abilities** of the plugs, the repair (43715) and the upgrade (43718) are spells of the client's: their cast is
      an ordinary one, whose price is a vital (the team's Nano-Paks) and whose permission is a prerequisite.
      `on_player_spell/5` does what they are for;
    * a **boss token** is the spell it summons with (`Handler.GuildHandler`);
    * `/c warplot ...` asks for the same things without a cast (`on_signal(:warplot, ...)`), for a battle of one or two
      testers. Its answer is the `reply` of the state.

  Test options (`Warplots.Field.sides/2`, `/c warplot battle fast`): `rules` for `Battle.new/2`, `structures` and `guards`
  scale the health of the buildings and the guards, `guard_damage` what the guards deal, `posted` the share of the guards.
  """
  use BezgelorWorld.Script, map: 1610

  alias BezgelorData.Warplots, as: Data
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.Packets.World.Warplot.ServerWarPlotPlugState
  alias BezgelorWorld.Pvp.Rules
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Warplots.{Battle, Field}

  @event 253
  @sub_event 531
  @prepare 2432
  # The objective of the fight itself (text 526825): the upgrade asks for it to be active.
  @participate 2431
  # The count of the objectives that show each team its Energy (text 405358).
  @full 10_000
  # Warplot Plug Repair and Warplot Plug Upgrade.
  @repair 43_715
  @upgrade 43_718
  # Generator Fracture: 5% more damage taken for each node the other team holds.
  @fracture {70_269, 70_270, 70_271, 70_272, 70_273}
  # PvP Warplot Capture Beam: what a node looks like held, and on its way from one owner to the next.
  @held %{nil => 62_846, 0 => 62_844, 1 => 62_845}
  @turning %{{0, 1} => 62_847, {1, 0} => 62_848, {nil, 0} => 62_849, {nil, 1} => 62_850}
  @beams Map.values(@held) ++ Map.values(@turning)
  # The client's own announcements (Red, Blue).
  @texts %{
    capturing: {425_185, 425_186},
    captured: {425_204, 425_205},
    boss_summoned: {533_900, 533_899},
    boss_sent: {447_856, 447_857},
    boss_returned: {425_206, 425_207},
    boss_dead: {425_208, 425_209},
    north: {335_120, 335_123},
    south: {408_784, 408_785}
  }
  @tick_ms 1_000
  @level 50
  # A generator under attack is announced at most this often.
  @alarm_ms 30_000
  # Metres: the ring the guards of a plug stand on, and what a guard follows a player for.
  @ring 11.0
  @leash 30.0
  # The client enforces the range of a node's cast; the server tolerates a little drift.
  @node_range 15.0
  @object %{
    stationary: true,
    passive: true,
    never_fights: true,
    no_loot: true,
    no_experience: true
  }
  @unhurt Map.put(@object, :invulnerable, true)
  # HousingGameCommand 23 opens the battle window from the bar.
  @window {3, 23}
  @spell 6

  # -- hooks -------------------------------------------------------------------------------

  @impl true
  def on_load(_ctx) do
    nodes =
      Enum.flat_map(Data.battle().nodes, fn n ->
        [
          {:spawn, n.creature_id, n.position, tag: {:node, n.id}},
          {:set_flags, {:spawned, {:node, n.id}}, @unhurt}
        ]
      end)

    {nodes ++
       for(n <- Data.battle().nodes, do: {:apply_aura, {:spawned, {:node, n.id}}, @held[nil]}),
     new_state()}
  end

  defp new_state do
    %{
      battle: nil,
      sides: nil,
      opts: %{},
      events?: false,
      # Guards that died, `%{slot => when the next one comes}`, and who uses which node.
      fallen: %{},
      capturers: %{},
      # The health of each structure as a share, for a structure that is put down again.
      shares: %{},
      strikes: [],
      # What each player was sent: `%{guid => %{plugs, buffs, looked, permissions}}`.
      seen: %{},
      alarms: %{},
      ticks: 0,
      reply: :ok
    }
  end

  @impl true
  def on_pvp_match_state(:initialized, ctx), do: setup(state(ctx), ctx)

  def on_pvp_match_state(:preparation, ctx) do
    {built, s} = setup(state(ctx), ctx)
    {started, s} = ensure_events(s)
    {built ++ started, s}
  end

  def on_pvp_match_state(:in_progress, ctx) do
    {built, s} = setup(state(ctx), ctx)
    {started, s} = ensure_events(s)
    {battle, events} = Battle.start(s.battle, Context.now(ctx))
    s = %{s | battle: battle}
    {actions, s} = carry_out(events, s, ctx)

    guards = for slot <- slots(s), action <- post(slot, s), do: action

    objectives =
      for {team, side} <- battle.sides,
          {index, _plot} <- side.plots,
          action <- plug_objective(s, team, index, :activate),
          do: action

    gates = for team <- [0, 1], action <- gates(s, team), do: action
    # (The bar and the ranks' permissions at once: the tick is a second away.)
    {told, s} = sync(s, ctx)

    {built ++
       started ++
       [
         {:public_event, :succeed, @sub_event, @prepare},
         {:public_event, :activate, @sub_event, @participate}
       ] ++
       objectives ++ gates ++ actions ++ guards ++ told ++ [{:timer, :tick, @tick_ms}], s}
  end

  # (Only a match a tester gave a length: the game type of the warplots has none.)
  def on_pvp_match_state(:time_expired, ctx) do
    s = state(ctx)

    {[
       {:match, :finish,
        {:pvp, if(s.battle, do: Battle.leader(s.battle), else: :draw), :time_expired}}
     ], s}
  end

  def on_pvp_match_state(_state, _ctx), do: :ok

  @impl true
  def on_pvp_match_finish(winner, reason, ctx) do
    s = state(ctx)
    result = if winner == :draw or reason == :cancelled, do: :failure, else: :success

    destroyed =
      if s.battle,
        do: Map.new([0, 1], &{&1, s.battle.sides[&1].plugs_destroyed}),
        else: %{0 => 0, 1 => 0}

    fighters =
      for {tag, _guids} <- ctx.spawned,
          elem(tag, 0) in [:guard, :reinforcement, :boss, :strike],
          do: tag

    actions =
      [{:cancel_timer, :tick}, {:pvp, :truce, true}] ++
        for(tag <- fighters, do: {:despawn, {:alive, {:spawned, tag}}}) ++
        for({guid, seen} <- s.seen, spell <- seen.buffs, do: {:remove_aura, guid, spell}) ++
        for(
          id <- plug_events(s) ++ [@sub_event, @event],
          s.events?,
          do: {:public_event, :complete, id, result}
        ) ++
        if(reason == :cancelled, do: [], else: [{:pvp, :warplot_result, winner, destroyed}])

    {actions, %{s | strikes: []}}
  end

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = state(ctx)

    if s.battle && Battle.fighting?(s.battle) do
      now = Context.now(ctx)
      s = %{s | ticks: s.ticks + 1}
      {battle, events} = Battle.tick(s.battle, now)
      {moved, s} = carry_out(events, %{s | battle: battle}, ctx)
      {mended, s} = structures(s, ctx)
      {posted, s} = reinforce(s, now)
      {struck, s} = strikes(s, now, ctx)
      {told, s} = sync(s, ctx)
      {moved ++ mended ++ posted ++ struck ++ told ++ [{:timer, :tick, @tick_ms}], s}
    else
      :ok
    end
  end

  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # The health and the strength of what the battle spawns: the plug's tier and the test options.
  @impl true
  def on_add_to_map(%{type: :creature, guid: guid, max_health: max}, ctx) when is_integer(max) do
    s = state(ctx)

    case tag_of(ctx, guid) do
      {kind, team, _} when kind in [:structure, :generator] and team in [0, 1] ->
        scale_health(guid, max, s.opts[:structures])

      {:guard, {team, index, _kind, _n}} ->
        strengthen(guid, max, tier(s, team, index), s)

      {:reinforcement, _team, tier} ->
        strengthen(guid, max, tier, s)

      {:boss, _team} ->
        scale_health(guid, max, s.opts[:guards])

      _ ->
        :ok
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  defp scale_health(_guid, _max, scale) when scale in [nil, 1, 1.0], do: []
  defp scale_health(guid, max, scale), do: [{:set_max_health, guid, max(round(max * scale), 1)}]

  # Plug tiers make the guards stronger (`guard_boost`), in health and, from the last tier on, in what they deal.
  defp strengthen(guid, max, tier, s) do
    boost = elem(s.battle.rules.guard_boost, tier - 1)
    damage = (s.opts[:guard_damage] || 1.0) * if(tier == 3, do: boost, else: 1.0)

    [{:set_leash, guid, @leash}] ++
      scale_health(guid, max, boost * (s.opts[:guards] || 1.0)) ++
      if(damage == 1.0, do: [], else: [{:set_damage_scale, guid, damage}])
  end

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    s = state(ctx)
    {[], %{s | seen: Map.delete(s.seen, guid)}}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # A player used a node (the client's cast ran).
  @impl true
  def on_activate(player, unit, kind, ctx) when kind in [:activate, :plain] do
    s = state(ctx)

    with %{} = node <- Enum.find(Data.battle().nodes, &(&1.creature_id == unit.creature_id)),
         team when team in [0, 1] <- player.team,
         true <- Context.distance(player.position, unit.position) <= @node_range do
      use_node(s, node.id, player, ctx) |> answered(player, ctx)
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :player, team: team}, _killer, ctx) when team in [0, 1] do
    s = state(ctx)
    if s.battle, do: moved(s, Battle.died(s.battle, team), ctx), else: :ok
  end

  def on_unit_death(%{type: :creature, guid: guid}, _killer, ctx) do
    s = state(ctx)

    case s.battle && tag_of(ctx, guid) do
      {:generator, team, sector} ->
        moved(s, Battle.generator_destroyed(s.battle, team, sector), ctx)

      {:boss, team} ->
        moved(s, Battle.boss_died(s.battle, team), ctx)

      {:guard, slot} ->
        {[],
         %{
           s
           | fallen: Map.put(s.fallen, slot, Context.now(ctx) + s.battle.rules.guard_respawn_ms)
         }}

      _ ->
        :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The last of a structure's health: its plug is destroyed. The building stays, to be repaired: it keeps the flags of
  # one that gave up but for the one that keeps every aura off it, the repair's too.
  @impl true
  def on_unit_yield(%{guid: guid}, _attacker, ctx) do
    s = state(ctx)

    case s.battle && tag_of(ctx, guid) do
      {:structure, team, index} ->
        s = %{s | shares: Map.put(s.shares, {team, index}, 0.0)}
        {actions, s} = moved(s, Battle.plug_destroyed(s.battle, team, index), ctx)
        {[{:clear_flags, guid, [:yielded]}, {:set_flags, guid, @unhurt}] ++ actions, s}

      _ ->
        :ok
    end
  end

  # -- spells --------------------------------------------------------------------------------

  @impl true
  def on_player_spell(%{team: team} = player, spell4_id, hit, aimed, ctx) when team in [0, 1] do
    s = state(ctx)

    cond do
      s.battle == nil or not Battle.fighting?(s.battle) ->
        :ok

      spell4_id == @repair ->
        s |> pay(team, s.battle.rules.repair, ctx) |> answered(player, ctx)

      spell4_id == @upgrade ->
        s
        |> upgrade(team, structure_plot(ctx, team, hit ++ List.wrap(player.target)), ctx)
        |> answered(player, ctx)

      ability = Enum.find(Battle.abilities(s.battle, team), &(&1.spell4_id == spell4_id)) ->
        s |> ability(player, ability, aimed || player.position, ctx) |> answered(player, ctx)

      token = Enum.find(Data.boss_tokens(), &(&1.spell4_id == spell4_id)) ->
        s |> summon(player, token, ctx) |> answered(player, ctx)

      true ->
        :ok
    end
  end

  def on_player_spell(_player, _spell4_id, _hit, _aimed, _ctx), do: :ok

  # -- what `/c warplot` asks for ------------------------------------------------------------

  @impl true
  def on_signal(:warplot, {guid, request}, ctx) do
    s = state(ctx)

    with %{team: team} = player when team in [0, 1] <-
           Context.player(ctx, guid) || {:error, :no_player},
         %Battle{} = battle <- s.battle || {:error, :not_fighting},
         true <- Battle.fighting?(battle) || {:error, :not_fighting} do
      case request(request, s, player, ctx) do
        {:error, reason} -> {[], %{s | reply: {:error, reason}}}
        {:text, text} -> {[], %{s | reply: {:ok, text}}}
        {actions, s} -> {actions, %{s | reply: :ok}}
      end
    else
      {:error, reason} -> {[], %{s | reply: {:error, reason}}}
      _ -> {[], %{s | reply: {:error, :no_team}}}
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp request(:score, s, %{team: team}, ctx), do: {:text, score(s, team, ctx)}

  defp request({:paks, n}, s, %{team: team}, ctx),
    do: moved(s, Battle.give(s.battle, team, n), ctx)

  defp request({:node, id}, s, player, ctx), do: use_node(s, id, player, ctx)

  # The ability of plot `index` (Direct Boss: 8), at the player's target or where they stand.
  defp request({:ability, index}, s, player, ctx) do
    case Enum.find(Battle.abilities(s.battle, player.team), &(&1.index == index)) do
      nil -> {:error, :no_ability}
      ability -> ability(s, player, ability, at_target(player, ctx), ctx)
    end
  end

  defp request({:upgrade, index}, s, player, ctx),
    do:
      upgrade(
        s,
        player.team,
        index || structure_plot(ctx, player.team, List.wrap(player.target)),
        ctx
      )

  # A share of a building's health, given back at once.
  defp request({:repair, index}, s, player, ctx) do
    with index when is_integer(index) <-
           index || structure_plot(ctx, player.team, List.wrap(player.target)) ||
             {:error, :no_plug},
         %{} = unit <- unit(ctx, {:structure, player.team, index}) || {:error, :no_plug},
         {actions, s} <- pay(s, player.team, s.battle.rules.repair, ctx) do
      {[{:set_health, unit.guid, {:pct, min(unit.health_pct + 25.0, 100.0)}} | actions], s}
    end
  end

  # Strike the other team: a plug by its plot, or a generator that is open, by `pct` of its health.
  defp request({:strike, what, pct}, s, player, ctx) do
    enemy = Battle.other(player.team)
    tag = if is_atom(what), do: {:generator, enemy, what}, else: {:structure, enemy, what}

    cond do
      is_atom(what) and not Battle.open?(s.battle, enemy, what) ->
        {:error, :shut}

      unit = unit(ctx, tag) ->
        {[{:hurt, unit.guid, ceil(unit.max_health * pct / 100), player.guid}], s}

      true ->
        {:error, :no_plug}
    end
  end

  defp request({:drain, share}, s, player, ctx) do
    enemy = Battle.other(player.team)
    moved(s, Battle.lose_share(s.battle, enemy, share), ctx)
  end

  defp request({:token, token}, s, player, ctx), do: summon(s, player, token, ctx, :free)
  defp request(_request, _s, _player, _ctx), do: {:error, :unknown}

  # The battle in words, the asker's team first.
  defp score(s, team, ctx) do
    b = s.battle

    sides =
      for side <- [team, Battle.other(team)] do
        plots =
          Enum.map_join(Enum.sort(b.sides[side].plots), ", ", fn {index, p} ->
            health =
              if unit = unit(ctx, {:structure, side, index}), do: round(unit.health_pct), else: 0

            "#{index} #{p.family} tier #{p.tier} #{health}%#{unless p.working?, do: " (destroyed)"}"
          end)

        generators =
          Enum.map_join([:north, :south], ", ", fn sector ->
            health =
              if unit = unit(ctx, {:generator, side, sector}), do: round(unit.health_pct), else: 0

            "#{sector} #{health}%#{if Battle.open?(b, side, sector), do: " (open)"}"
          end)

        "#{if side == 0, do: "Red", else: "Blue"}#{if side == team, do: " (you)"}: #{Battle.energy(b, side)} Energy, " <>
          "#{Battle.paks(b, side)} Nano-Paks, #{Battle.nodes_held(b, side)} nodes. Generators: #{generators}. Plugs: #{plots}."
      end

    Enum.join(sides, "\n")
  end

  defp at_target(player, ctx) do
    case player.target && Context.creature(ctx, player.target) do
      %{position: position} -> position
      _ -> player.position
    end
  end

  # -- doing it ------------------------------------------------------------------------------

  defp use_node(s, id, player, ctx) do
    with {%Battle{}, _} = result <-
           Battle.use_node(s.battle || Battle.new(%{}), id, player.team, Context.now(ctx)) do
      moved(%{s | capturers: Map.put(s.capturers, id, player.guid)}, result, ctx)
    end
  end

  defp pay(s, team, cost, ctx),
    do:
      with(
        {%Battle{}, _} = result <- Battle.spend(s.battle, team, cost),
        do: moved(s, result, ctx)
      )

  defp upgrade(_s, _team, nil, _ctx), do: {:error, :no_plug}

  defp upgrade(s, team, index, ctx),
    do:
      with(
        {%Battle{}, _} = result <- Battle.upgrade(s.battle, team, index),
        do: moved(s, result, ctx)
      )

  # (Its spell teleports the player: nothing else to do.)
  defp ability(s, _player, %{kind: :travel}, _at, _ctx), do: {[], s}

  defp ability(s, player, %{index: index, spell4_id: spell, kind: kind}, at, ctx) do
    team = player.team
    now = Context.now(ctx)
    {cost, cooldown} = price(spell)

    with :ok <-
           if(kind == :boss and s.battle.sides[team].boss == nil,
             do: {:error, :no_boss},
             else: :ok
           ),
         {%Battle{} = battle, paid} <-
           Battle.use_ability(s.battle, team, index, cost, cooldown, now) do
      {actions, s} = moved(s, {battle, paid}, ctx)
      {more, s} = effect(kind, s, team, index, at, ctx)
      {actions ++ more, s}
    end
  end

  defp price(spell) do
    cost =
      Enum.find_value(BezgelorWorld.Spell.Vital.costs(spell), 0, &(&1.vital == 23 && &1.amount))

    case BezgelorData.get_spell(spell) do
      {:ok, row} -> {cost, Map.get(row, :cooldown) || 0}
      _ -> {cost, 0}
    end
  end

  defp effect(:boss, s, team, _index, _at, ctx),
    do: moved(s, Battle.direct_boss(s.battle, team), ctx)

  # Reinforcements: the plug's mobile guards once more, from the entrance on its side.
  defp effect(:large, s, team, index, _at, _ctx) do
    plot = Battle.plot(s.battle, team, index)
    plug = Data.battle_plug(plot.plug)
    tag = {:reinforcement, team, plot.tier}

    actions =
      for {creature, position, n} <- crew(plug, team, plug.mobile, exits(team, plot.sector)),
          action <- walker(creature, position, tag, team, plot.sector, n),
          do: action

    {actions, s}
  end

  defp effect(:super, s, team, index, at, ctx) do
    plot = Battle.plot(s.battle, team, index)
    %{strike: strike} = Data.battle_plug(plot.plug)
    caster = Enum.at(strike.casters, team)
    now = Context.now(ctx)

    if strike.every_ms do
      # (The ability's own spell summons these: they are put there only when it did not, at the next tick.)
      {[],
       %{
         s
         | strikes: [
             %{
               team: team,
               creature: caster,
               spell: Enum.at(strike.spells, plot.tier - 1),
               at: at,
               until: now + strike.ms,
               summon?: true
             }
             | s.strikes
           ]
       }}
    else
      tag = {:strike, team, now}

      {[
         {:spawn, caster, at,
          tag: tag, level: @level, faction: Rules.team_faction(team), keep_height: true},
         {:set_flags, {:spawned, tag}, @unhurt},
         {:cast, {:spawned, tag}, Enum.at(strike.spells, plot.tier - 1), :self,
          [keep_aura_open: true]},
         {:timer, {:gone, tag}, strike.ms}
       ], s}
    end
  end

  defp effect(_kind, s, _team, _index, _at, _ctx), do: {[], s}

  # The ships of an Attack Ship fire once a second while they stand.
  defp strikes(s, now, ctx) do
    Enum.flat_map_reduce(s.strikes, %{s | strikes: []}, fn strike, s ->
      ships = Context.creatures(ctx, strike.creature)
      tag = {:strike, strike.team, :ship}

      cond do
        now >= strike.until ->
          {[{:despawn, {:spawned, tag}}], s}

        ships == [] and strike.summon? ->
          {[
             {:spawn, strike.creature, {:around, strike.at, 6.0},
              tag: tag, count: 3, level: @level, faction: Rules.team_faction(strike.team)},
             {:set_flags, {:spawned, tag}, @unhurt}
           ], %{s | strikes: [%{strike | summon?: false} | s.strikes]}}

        true ->
          {for(ship <- ships, do: {:cast, ship.guid, strike.spell, :self}),
           %{s | strikes: [%{strike | summon?: false} | s.strikes]}}
      end
    end)
  end

  defp summon(s, player, token, ctx, how \\ :token) do
    team = player.team

    with creature when is_integer(creature) <-
           Data.boss(token.id, team) || {:error, :no_such_token},
         {%Battle{}, _} = result <- Battle.summon_boss(s.battle, team, token.id, Context.now(ctx)) do
      {actions, s} = moved(s, result, ctx)

      {actions ++
         if(how == :token, do: [{:pvp, :warplot_token, player.guid, token.item_id}], else: []), s}
    end
  end

  # What a player did was done, or they are told why not.
  defp answered({:error, reason}, player, _ctx) do
    [
      {:log, :debug, "#{player.name}: refused (#{reason})"},
      {:packet, player.guid, ServerChat.system(refusal(reason))}
    ]
  end

  defp answered({actions, s}, _player, _ctx), do: {actions, s}

  @doc "What a player is told when the battle refuses them something."
  @spec refusal(atom()) :: String.t()
  def refusal(:not_fighting), do: "The battle has not begun."
  def refusal(:already_held), do: "Your team holds this node."
  def refusal(:already_capturing), do: "Your team is capturing this node."
  def refusal(:no_paks), do: "Your team does not have enough Nano-Paks."
  def refusal(:max_tier), do: "This plug can't be upgraded any more."
  def refusal(:destroyed), do: "This plug is destroyed: it has to be repaired first."
  def refusal(:cooldown), do: "Your team has to wait before it can do that again."
  def refusal(:no_boss), do: "Your team has no boss."
  def refusal(:boss_out), do: "Your team already has a boss."
  def refusal(:no_summoner), do: "Your team needs a working Boss Summoner."
  def refusal(:no_plug), do: "Select the building of one of your team's plugs."
  def refusal(:no_ability), do: "No working plug of your team on that plot has an ability."
  def refusal(:shut), do: "This generator can't be damaged while the plugs of its side stand."
  def refusal(_reason), do: "You can't do that now."

  # -- the rules' events ---------------------------------------------------------------------

  # A step of the rules: the new battle and what its events do.
  defp moved(_s, {:error, _} = error, _ctx), do: error

  defp moved(s, {%Battle{} = battle, events}, ctx),
    do: carry_out(events, %{s | battle: battle}, ctx)

  defp carry_out(events, s, ctx) do
    {actions, s} = Enum.flat_map_reduce(events, s, &happened(&1, &2, ctx))
    {actions, s}
  end

  defp happened({:energy, team}, s, _ctx),
    do:
      {[
         {:public_event, :set, @event,
          {Data.battle().sides[team].energy, round(Battle.energy_share(s.battle, team) * @full)}}
       ], s}

  # (The client's bar and window read a team's Nano-Paks here.)
  defp happened({:paks, team}, s, ctx) do
    paks = Battle.paks(s.battle, team)

    {[{:public_event, :set, @event, {Data.battle().sides[team].nano_paks, paks}}] ++
       for(p <- present(ctx), p.team == team, do: {:pvp, :warplot, p.guid, %{nano_paks: paks}}),
     s}
  end

  defp happened({:capturing, id, team, _ms}, s, _ctx) do
    owner = s.battle.nodes[id].owner
    {[announce(:capturing, team, field_node(id).label) | beam(id, @turning[{owner, team}])], s}
  end

  defp happened({:capture_stopped, id}, s, _ctx) do
    owner = s.battle.nodes[id].owner
    {beam(id, @held[owner]), %{s | capturers: Map.delete(s.capturers, id)}}
  end

  defp happened({:node, id, team, _previous}, s, _ctx) do
    credit =
      case s.capturers[id] do
        nil ->
          []

        guid ->
          [
            {:pvp, :stat, guid, :objectives, 1},
            {:pvp, :objective, guid, :point_captured, team, id}
          ]
      end

    {[
       announce(:captured, team, field_node(id).label),
       {:public_event, :owner, @event, {field_node(id).objective_id, Rules.event_team(team)}}
     ] ++ beam(id, @held[team]) ++ credit ++ fractures(s),
     %{s | capturers: Map.delete(s.capturers, id)}}
  end

  defp happened({:plug_down, team, index}, s, _ctx) do
    {[say("#{side_name(team)}'s #{plug_name(s, team, index)} has been destroyed!")] ++
       plug_objective(s, team, index, :deactivate) ++ gates(s, team), s}
  end

  defp happened({:plug_up, team, index}, s, _ctx) do
    who = {:spawned, {:structure, team, index}}

    {[
       say("#{side_name(team)}'s #{plug_name(s, team, index)} is working again!"),
       {:clear_flags, who, [:invulnerable]}
     ] ++ plug_objective(s, team, index, :activate) ++ gates(s, team), s}
  end

  # The building of the next tier, in the health the last one had, and its guards made stronger.
  defp happened({:tier, team, index, tier}, s, ctx) do
    old = {:spawned, {:structure, team, index}}
    share = Map.get(s.shares, {team, index}, 100.0)

    {before, after_} =
      {elem(s.battle.rules.guard_boost, tier - 2), elem(s.battle.rules.guard_boost, tier - 1)}

    guards =
      for {{:guard, {^team, ^index, _, _}} = tag, _} <- ctx.spawned,
          before != after_ or tier == 3,
          unit = unit(ctx, tag) do
        [{:set_max_health, unit.guid, round(unit.max_health * after_ / before)}] ++
          if(tier == 3,
            do: [{:set_damage_scale, unit.guid, (s.opts[:guard_damage] || 1.0) * after_}],
            else: []
          )
      end

    {[
       say("#{side_name(team)}'s #{plug_name(s, team, index)} is now tier #{tier}."),
       {:despawn, old}
     ] ++
       structure(s, team, index) ++
       [{:set_health, old, {:pct, share}}] ++ List.flatten(guards) ++ gates(s, team), s}
  end

  defp happened({:generator, team, sector, :destroyed}, s, _ctx) do
    g = Data.battle().sides[team].generators[sector]

    {[
       say("#{side_name(team)}'s #{sector_name(sector)} Generator has been destroyed!"),
       {:public_event, :succeed, @event, g.objective_id}
     ], s}
  end

  defp happened({:generator, team, sector, :open}, s, _ctx) do
    {[
       say("#{side_name(team)}'s #{sector_name(sector)} Generator can now be damaged!"),
       {:clear_flags, {:spawned, {:generator, team, sector}}, [:invulnerable]}
     ], s}
  end

  defp happened({:generator, team, sector, :shut}, s, _ctx) do
    {[
       say("#{side_name(team)}'s #{sector_name(sector)} Generator is protected again."),
       {:set_flags, {:spawned, {:generator, team, sector}}, @unhurt}
     ], s}
  end

  defp happened({:boss, team, :summoned}, s, _ctx) do
    {[announce(:boss_summoned, team)] ++
       boss(s, team, Data.battle().sides[team].boss.summon, 100.0) ++ boss_objectives(s, team), s}
  end

  # Direct Boss: it is gone from one place and stands at the other in the health it had. In the other warplot it walks
  # the three points in the middle.
  defp happened({:boss, team, where}, s, ctx) when where in [:sent, :returned] do
    share = if(unit = unit(ctx, {:boss, team}), do: unit.health_pct, else: 100.0)
    other = Data.battle().sides[Battle.other(team)].boss

    placed =
      if where == :sent,
        do:
          boss(s, team, other.arrival, share) ++
            [{:patrol, {:spawned, {:boss, team}}, other.patrol, pause_ms: 4_000}],
        else: boss(s, team, Data.battle().sides[team].boss.summon, share)

    {[
       announce(if(where == :sent, do: :boss_sent, else: :boss_returned), team),
       {:despawn, {:spawned, {:boss, team}}}
     ] ++
       placed ++ boss_objectives(s, team), s}
  end

  defp happened({:boss, team, :dead}, s, _ctx),
    do: {[announce(:boss_dead, team)] ++ boss_objectives(s, team), s}

  defp happened({:won, winner, reason}, s, _ctx) do
    {[
       {:log, :info, "the battle is over (#{reason}): #{inspect(winner)}"},
       {:match, :finish, {:pvp, winner, :completed}}
     ], s}
  end

  defp happened(_event, s, _ctx), do: {[], s}

  defp boss(s, team, position, share) do
    creature = Data.boss(s.battle.sides[team].boss.token, team)
    tag = {:boss, team}

    [
      {:spawn, creature, position,
       tag: tag,
       level: @level,
       faction: Rules.team_faction(team),
       yaw: facing(team),
       experience: false},
      {:set_flags, {:spawned, tag}, %{no_loot: true, own_abilities: true}}
    ] ++
      if(share < 100.0, do: [{:set_health, {:spawned, tag}, {:pct, max(share, 1.0)}}], else: [])
  end

  # -- once a second -------------------------------------------------------------------------

  # What the health of the structures and the generators says: repaired plugs, attacked generators.
  defp structures(s, ctx) do
    now = Context.now(ctx)

    {actions, s} =
      Enum.flat_map_reduce(
        for({t, side} <- s.battle.sides, {i, _} <- side.plots, do: {t, i}),
        s,
        fn {team, index}, s ->
          case unit(ctx, {:structure, team, index}) do
            nil ->
              {[], s}

            unit ->
              s = %{s | shares: Map.put(s.shares, {team, index}, unit.health_pct)}
              moved(s, Battle.plug_health(s.battle, team, index, unit.health_pct / 100), ctx)
          end
        end
      )

    {alarms, s} =
      Enum.flat_map_reduce(
        for(t <- [0, 1], sector <- [:north, :south], do: {t, sector}),
        s,
        fn {team, sector}, s ->
          last = s.alarms[{team, sector}] || %{health: nil, at: nil}

          case unit(ctx, {:generator, team, sector}) do
            %{health: health}
            when is_integer(last.health) and health < last.health and
                   (last.at == nil or now - last.at >= @alarm_ms) ->
              {[announce(sector, team)],
               put_in(s.alarms[{team, sector}], %{health: health, at: now})}

            %{health: health} ->
              {[], put_in(s.alarms[{team, sector}], %{last | health: health})}

            nil ->
              {[], s}
          end
        end
      )

    {actions ++ alarms, s}
  end

  # The guards that fell come back, while their plug works.
  defp reinforce(s, now) do
    due =
      for {{team, index, _, _} = slot, at} <- s.fallen,
          now >= at,
          match?(%{working?: true}, Battle.plot(s.battle, team, index)),
          do: slot

    {Enum.flat_map(due, &post(&1, s)), %{s | fallen: Map.drop(s.fallen, due)}}
  end

  # What every player of the match sees and may do.
  defp sync(s, ctx) do
    Enum.flat_map_reduce(present(ctx), s, fn p, s ->
      seen = Map.get(s.seen, p.guid, %{plugs: nil, buffs: [], permissions: nil})
      plugs = plug_states(s, p.team, ctx)

      # (A rank can change during the battle: looked up again now and then.)
      permissions =
        if seen.permissions == nil or rem(s.ticks, 15) == 0,
          do: Field.permissions(s.sides[p.team], p.character_id),
          else: seen.permissions

      fields = %{
        nano_paks: Battle.paks(s.battle, p.team),
        permissions: permissions,
        bar: bar(s, p.team)
      }

      wanted = if p.alive?, do: buffs(s, p.team), else: seen.buffs

      actions =
        [{:pvp, :warplot, p.guid, fields}] ++
          if(plugs != seen.plugs,
            do: [{:packet, p.guid, %ServerWarPlotPlugState{plugs: plugs}}],
            else: []
          ) ++
          for(spell <- seen.buffs -- wanted, do: {:remove_aura, p.guid, spell}) ++
          for(
            spell <- wanted,
            p.alive?,
            not Context.has_aura?(ctx, p.guid, spell),
            rem(s.ticks, 5) == 0 or spell not in seen.buffs,
            do: {:apply_aura, p.guid, spell}
          )

      {actions,
       %{
         s
         | seen: Map.put(s.seen, p.guid, %{plugs: plugs, buffs: wanted, permissions: permissions})
       }}
    end)
  end

  # Players of the two teams whose client is there.
  defp present(ctx), do: for(p <- Context.players(ctx), p.team in [0, 1], not p.arriving?, do: p)

  defp plug_states(s, team, ctx) do
    for {index, plot} <- Enum.sort(s.battle.sides[team].plots),
        unit = unit(ctx, {:structure, team, index}) do
      %{index: index, health: unit.health, max_health: unit.max_health, tier: plot.tier}
    end
  end

  # The buttons of a team's battle bar: the abilities of its working plugs, the repair, the upgrade and the window.
  defp bar(s, team) do
    abilities = for a <- Battle.abilities(s.battle, team), do: {@spell, a.spell4_id}
    Enum.take(abilities, 12) ++ [{@spell, @repair}, {@spell, @upgrade}, @window]
  end

  defp buffs(s, team) do
    for(
      {_index, %{working?: true, tier: tier, plug: plug}} <- s.battle.sides[team].plots,
      spell = Enum.at(Data.battle_plug(plug).buffs, tier - 1),
      do: spell
    )
    |> Enum.uniq()
    |> Enum.sort()
  end

  # -- units ---------------------------------------------------------------------------------

  # The structures and the generators, once the warplots are known.
  defp setup(%{battle: %Battle{}} = s, _ctx), do: {[], s}

  defp setup(s, ctx) do
    pvp = Map.get(ctx.z, :pvp) || %{}
    sides = Map.get(pvp, :warplots) || Field.sides(%{0 => nil, 1 => nil})
    opts = Map.get(pvp, :warplot_opts) || %{}

    battle =
      Battle.new(
        Map.new(sides, fn {team, side} -> {team, side.layout} end),
        Map.get(opts, :rules, %{})
      )

    s = %{s | battle: battle, sides: sides, opts: opts}

    structures =
      for {team, side} <- battle.sides,
          {index, _} <- side.plots,
          action <- structure(s, team, index),
          do: action

    generators =
      for {team, side} <- Data.battle().sides, {sector, g} <- side.generators do
        tag = {:generator, team, sector}

        [
          {:spawn, g.creature_id, g.position,
           tag: tag,
           level: @level,
           faction: Rules.team_faction(team),
           keep_height: true,
           experience: false},
          {:set_flags, {:spawned, tag}, @unhurt}
        ]
      end

    {structures ++ List.flatten(generators), s}
  end

  defp structure(s, team, index) do
    plot = Battle.plot(s.battle, team, index)
    plug = Data.battle_plug(plot.plug)
    position = middle(team, index, plot.plug)
    tag = {:structure, team, index}

    [
      {:spawn, plug.structure, position,
       tag: tag,
       entity_type: ServerEntityCreate.structured_plug_type(),
       plug_tier: plot.tier - 1,
       plug_info_id: Data.plug_info(plot.plug).info_id,
       level: @level,
       faction: Rules.team_faction(team),
       yaw: facing(team),
       keep_height: true,
       experience: false,
       yields_at: 1},
      {:set_flags, {:spawned, tag}, @object}
    ]
  end

  # Every guard a team's plugs have: `{team, plot, :stationed | :mobile, n}`.
  defp slots(s) do
    share = s.opts[:posted] || 1.0

    for {team, side} <- s.battle.sides,
        {index, plot} <- side.plots,
        plug = Data.battle_plug(plot.plug),
        kind <- [:stationed, :mobile],
        count = plug[kind],
        count > 0,
        n <- 0..(max(round(count * share), 1) - 1),
        do: {team, index, kind, n}
  end

  # A guard at its post: around its plug, or on its way from the entrance to the other warplot's.
  defp post({team, index, kind, n} = slot, s) do
    plot = Battle.plot(s.battle, team, index)
    plug = Data.battle_plug(plot.plug)
    creature = Enum.at(plug.guards[team], rem(n, max(length(plug.guards[team]), 1)))
    tag = {:guard, slot}

    if kind == :stationed do
      guard(creature, station(team, index, plot.plug, n, plug.stationed), tag, team)
    else
      walker(creature, spread(hd(exits(team, plot.sector)), n), tag, team, plot.sector, n)
    end
  end

  # The middle of a plot, on the ground the plug on it has there.
  defp middle(team, index, plug) do
    %{position: {x, y, z}, socket_id: socket} = Data.battle().sides[team].plots[index]
    {x, if(ground = Data.battle_ground(plug, socket), do: ground.floor, else: y), z}
  end

  # Where the `n`th of the `count` guards of a plug stands: one of the free places around its building.
  defp station(team, index, plug, n, count) do
    %{position: {x, y, z}, socket_id: socket} = Data.battle().sides[team].plots[index]

    case Data.battle_ground(plug, socket) do
      %{posts: [_ | _] = posts} ->
        {dx, y, dz} = Enum.at(posts, div(n * length(posts), max(count, 1)))
        {x + dx, y, z + dz}

      _ ->
        angle = 2 * :math.pi() * n / max(count, 1)
        {x + @ring * :math.cos(angle), y, z + @ring * :math.sin(angle)}
    end
  end

  defp guard(creature, position, tag, team) do
    [
      {:spawn, creature, position,
       tag: tag,
       level: @level,
       faction: Rules.team_faction(team),
       yaw: facing(team),
       keep_height: true,
       experience: false},
      {:set_flags, {:spawned, tag}, %{no_loot: true, own_abilities: true}}
    ]
  end

  defp walker(creature, position, tag, team, sector, n) do
    enemy = Battle.other(team)
    # (North and south are the same sides of the field for both.)
    goal = spread(hd(exits(enemy, sector)), n)

    guard(creature, position, tag, team) ++
      [{:patrol, {:spawned, tag}, [goal, position], ground: true, pause_ms: 5_000, speed: 5.0}]
  end

  defp crew(plug, team, count, [exit | _]) do
    creatures = plug.guards[team]

    for n <- 0..(max(count, 1) - 1),
        creatures != [],
        do: {Enum.at(creatures, rem(n, length(creatures))), spread(exit, n), n}
  end

  defp exits(team, sector) when sector in [:north, :south],
    do: Data.battle().sides[team].exits[sector]

  defp exits(team, _centre), do: Data.battle().sides[team].exits.north

  # Side by side, across the way they go.
  defp spread({x, y, z}, n),
    do: {x, y, z + 3.0 * div(n + 1, 2) * if(rem(n, 2) == 0, do: 1, else: -1)}

  # Red's warplot looks east, Blue's west: at each other.
  defp facing(0), do: -:math.pi() / 2
  defp facing(1), do: :math.pi() / 2

  # The other look of a node: whatever beam it had goes.
  defp beam(id, spell) do
    who = {:spawned, {:node, id}}

    for(beam <- @beams, beam != spell, do: {:remove_aura, who, beam, :any}) ++
      [{:apply_aura, who, spell}]
  end

  # Each generator takes 5% more damage for every node the other team holds.
  defp fractures(s) do
    for team <- [0, 1],
        sector <- [:north, :south],
        not s.battle.sides[team].generators[sector].destroyed? do
      who = {:spawned, {:generator, team, sector}}
      held = Battle.nodes_held(s.battle, Battle.other(team))
      on = for spell <- Tuple.to_list(@fracture), do: {:remove_aura, who, spell, :any}
      if held > 0, do: on ++ [{:apply_aura, who, elem(@fracture, held - 1)}], else: on
    end
    |> List.flatten()
  end

  # -- public events -------------------------------------------------------------------------

  defp ensure_events(%{events?: true} = s), do: {[], s}

  defp ensure_events(s) do
    full =
      for team <- [0, 1],
          do: {:public_event, :set, @event, {Data.battle().sides[team].energy, @full}}

    {for(id <- [@event, @sub_event | plug_events(s)], do: {:public_event, :start, id}) ++ full,
     %{s | events?: true}}
  end

  # The sub events of the plugs that stand.
  defp plug_events(%{battle: nil}), do: []

  defp plug_events(s) do
    for(
      {team, side} <- s.battle.sides,
      {_index, plot} <- side.plots,
      id = Data.battle_plug(plot.plug).event[team],
      do: id
    )
    |> Enum.uniq()
    |> Enum.sort()
  end

  # "Destroy ...": the objective of a plug, one for each side of the base for the kinds that stand on two plots.
  defp plug_objective(s, team, index, op) do
    plot = Battle.plot(s.battle, team, index)
    plug = Data.battle_plug(plot.plug)

    objective =
      case {plug.objectives[team], plot.sector} do
        {[_north, south], :south} -> south
        {[first | _], _} -> first
        {[], _} -> nil
      end

    if objective && plug.event[team],
      do: [{:public_event, op, plug.event[team], objective}],
      else: []
  end

  # The objectives that the prerequisites of a team's abilities ask to be active: on while the plug works.
  defp gates(s, team) do
    side = Data.battle().sides[team]
    working = for {_index, %{working?: true} = plot} <- s.battle.sides[team].plots, do: plot
    large = fn sector -> Enum.any?(working, &(&1.kind == :large and &1.sector == sector)) end

    gate(side.super_weapon, Enum.any?(working, &(&1.kind == :super))) ++
      gate(side.teleport_center, Enum.any?(working, &(&1.family == "teleport_center"))) ++
      Enum.flat_map(side.reinforcements.north, &gate(&1, large.(:north))) ++
      Enum.flat_map(side.reinforcements.south, &gate(&1, large.(:south))) ++
      boss_objectives(s, team)
  end

  defp gate(objective, true), do: [{:public_event, :activate, @event, objective}]
  defp gate(objective, false), do: [{:public_event, :deactivate, @event, objective}]

  # The objective to summon a boss (text 421056) is open while a team may summon one and done while it has one, which Direct Boss asks for;
  # the second objective counts where it is: 0 at home, 1 away.
  defp boss_objectives(s, team) do
    side = s.battle.sides[team]
    %{may_summon: choose, place: place} = Data.battle().sides[team].boss
    works? = Enum.any?(side.plots, fn {_index, p} -> p.working? and p.kind == :boss end)

    case side.boss do
      nil when works? ->
        [{:public_event, :reopen, @event, choose}, {:public_event, :deactivate, @event, place}]

      nil ->
        [
          {:public_event, :reopen, @event, choose},
          {:public_event, :deactivate, @event, choose},
          {:public_event, :deactivate, @event, place}
        ]

      %{at: at} ->
        [
          {:public_event, :succeed, @event, choose},
          {:public_event, :activate, @event, place},
          {:public_event, :set, @event, {place, if(at == :away, do: 1, else: 0)}}
        ]
    end
  end

  # -- helpers -------------------------------------------------------------------------------

  defp tag_of(ctx, guid),
    do: Enum.find_value(ctx.spawned, fn {tag, guids} -> if guid in guids, do: tag end)

  # The one living unit of a tag.
  defp unit(ctx, tag), do: ctx |> Context.spawned(tag) |> Enum.find_value(&living(ctx, &1))

  defp living(ctx, guid) do
    case Context.creature(ctx, guid) do
      %{alive?: true} = unit -> unit
      _ -> nil
    end
  end

  # The plot of the first of `guids` that is a building of the team.
  defp structure_plot(ctx, team, guids) do
    Enum.find_value(guids, fn guid ->
      case tag_of(ctx, guid) do
        {:structure, ^team, index} -> index
        _ -> nil
      end
    end)
  end

  defp tier(%{battle: %Battle{} = battle}, team, index), do: Battle.plot(battle, team, index).tier
  defp tier(_s, _team, _index), do: 1

  defp field_node(id), do: Enum.find(Data.battle().nodes, &(&1.id == id))

  defp plug_name(s, team, index) do
    name =
      BezgelorData.Housing.name(
        BezgelorData.Housing.plug(Battle.plot(s.battle, team, index).plug)
      )

    name |> String.split(":") |> hd()
  end

  defp side_name(0), do: "The Red Team"
  defp side_name(1), do: "The Blue Team"

  defp sector_name(sector), do: sector |> Atom.to_string() |> String.capitalize()

  # A line of the client's own, for the team it is about; `name` is the unit it speaks of.
  defp announce(what, team, name \\ "") do
    case BezgelorData.get_text(elem(@texts[what], team)) do
      {:ok, text} when is_binary(text) -> say(String.replace(text, "$(sender.name)", name))
      _ -> say("#{side_name(team)}: #{what} #{name}")
    end
  end

  defp say(text), do: {:packet, :players, ServerChat.system(text)}
end
