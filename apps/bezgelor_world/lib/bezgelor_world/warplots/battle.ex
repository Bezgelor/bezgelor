defmodule BezgelorWorld.Warplots.Battle do
  @moduledoc """
  The rules of a warplot battle, pure: the two teams' Energy and Nano-Paks, the nodes, the plugs and their tiers, the
  generators, the abilities, the bosses and who wins. `BezgelorWorld.Scripts.WarplotBattle` runs it in the zone and
  turns its events into units, public event progress and the finish. Teams are the group finder's: 0 Red, 1 Blue.

  ## The game (docs/research/2026-12-25-warplots.md)

    * a team **wins** when both generators of the other are destroyed, or when the other's Energy is used up; there is
      no time limit;
    * **Energy** drains steadily, and with every death of the team, every plug it loses and its boss;
    * **Nano-Paks** start at 0 and come from the five nodes a team holds; they pay for repairs, upgrades and abilities;
    * a **node** is taken by using it: after the cast, the capture runs for 15 seconds (30 when the other team holds it)
      and changes hands at its end; the other team stops it by using the node in the meantime;
    * a **plug** starts each battle at tier 1 and in full health. Destroyed, it works no more, until it is repaired to
      a tenth of its health. Two upgrades take it to tier 3;
    * a **generator** can be damaged once both plugs of its side of the base, the small and the large, are down (an empty
      plot is down). Every node the other team holds adds 5% to the damage it takes;
    * a **boss** is summoned with a token at a working Boss Summoner, one at a time for each team; Direct Boss sends it
      to the other warplot, or back.

  Every number is in `rules/0`, and which of them are ours in docs/design/designed-values.md ("Warplots").

  ## Events (the second element of every result)

  `{:energy, team}`, `{:paks, team}` (the numbers changed: read them from the state), `{:capturing, node, team, ms}`,
  `{:capture_stopped, node}`, `{:node, node, owner, previous}`, `{:plug_down, team, index}`, `{:plug_up, team, index}`,
  `{:tier, team, index, tier}`, `{:generator, team, sector, :open | :shut | :destroyed}`, `{:boss, team, :summoned |
  :sent | :returned | :dead}`, `{:won, team | :draw, :generators | :energy}`. A refusal is `{:error, reason}` and
  changes nothing.
  """

  alias BezgelorData.Warplots

  @nodes 1..5
  @max_tier 3
  @sectors [:north, :south]
  @plot_boss 8

  defstruct rules: %{},
            phase: :idle,
            last_tick: nil,
            drain_at: nil,
            sides: %{},
            nodes: %{},
            winner: nil

  @type team :: 0 | 1
  @type t :: %__MODULE__{}
  @type events :: [tuple()]

  @doc """
  The numbers of a battle (`config :bezgelor_world, :warplot_battle, %{...}` overrides them):

    * `energy` a team's Energy at the start, `drain` taken every `drain_ms`, `death` for a player, `plug` for a plug
      destroyed, `boss` for a boss killed, `terminal` what a Respawn Terminal takes off a death by its tier;
    * `node_paks` Nano-Paks a second from each node held, `repair` the price of a repair;
    * `capture_ms`, `recapture_ms` a neutral node's capture and an enemy's, `refinery` the share a working Refinery
      takes off by its tier;
    * `restored` the share of its health at which a destroyed plug works again;
    * `boss_cooldown_ms` before a team's next boss, `guard_boost` what a guard's health (and, from tier 3, damage)
      gains by tier, `guard_respawn_ms`.
  """
  def rules do
    Map.merge(
      %{
        energy: 144_000,
        drain: 100,
        drain_ms: 2_000,
        death: 32,
        plug: 2_500,
        boss: 4_320,
        terminal: {4, 8, 12},
        node_paks: 1.0,
        repair: 60,
        capture_ms: 15_000,
        recapture_ms: 30_000,
        refinery: {0.10, 0.20, 0.30},
        restored: 0.10,
        boss_cooldown_ms: 900_000,
        guard_boost: {1.0, 1.15, 1.15},
        guard_respawn_ms: 60_000
      },
      Application.get_env(:bezgelor_world, :warplot_battle, %{})
    )
  end

  @doc """
  A battle between two warplots: `layouts` is `%{0 => %{plot index => plug item id}, 1 => ...}`, the plugs that are no
  plugs of a battle (the foundation, a vehicle's) left out. `rules` overrides `rules/0`.
  """
  @spec new(%{team() => %{non_neg_integer() => pos_integer()}}, map()) :: t()
  def new(layouts, rules \\ %{}) do
    rules = Map.merge(rules(), rules)

    %__MODULE__{
      rules: rules,
      nodes: Map.new(@nodes, &{&1, %{owner: nil, capture: nil}}),
      sides:
        Map.new([0, 1], fn team ->
          plots =
            for {index, plug_id} <- Map.get(layouts, team, %{}),
                plug = Warplots.battle_plug(plug_id),
                plot = Warplots.battle().sides[team].plots[index],
                into: %{},
                do:
                  {index,
                   %{
                     plug: plug_id,
                     family: plug.family,
                     kind: plug.kind,
                     sector: plot.sector,
                     tier: 1,
                     working?: true
                   }}

          {team,
           %{
             energy: rules.energy,
             paks: 0.0,
             plots: plots,
             generators: Map.new(@sectors, &{&1, %{destroyed?: false}}),
             cooldowns: %{},
             boss: nil,
             boss_ready_at: nil,
             plugs_destroyed: 0
           }}
        end)
    }
  end

  # -- reading ----------------------------------------------------------------------------

  @doc "The other team."
  def other(team), do: 1 - team

  @doc "Is the battle being fought?"
  def fighting?(%__MODULE__{phase: phase}), do: phase == :fight

  @doc "A team's Energy, whole."
  def energy(b, team), do: max(b.sides[team].energy, 0)

  @doc "A team's Energy as the share of its pool."
  @spec energy_share(t(), team()) :: float()
  def energy_share(b, team), do: energy(b, team) / b.rules.energy

  @doc "A team's Nano-Paks, whole."
  @spec paks(t(), team()) :: non_neg_integer()
  def paks(b, team), do: trunc(b.sides[team].paks)

  @doc "How many nodes a team holds."
  def nodes_held(b, team), do: Enum.count(b.nodes, fn {_id, n} -> n.owner == team end)

  @doc "The plug on a team's plot (`%{plug, family, kind, sector, tier, working?}`), or nil."
  def plot(b, team, index), do: b.sides[team].plots[index]

  @doc "The tier of a team's working plug of `family`, 0 when it has none."
  @spec tier_of(t(), team(), String.t()) :: 0..3
  def tier_of(b, team, family) do
    Enum.reduce(b.sides[team].plots, 0, fn
      {_index, %{family: ^family, working?: true, tier: tier}}, best -> max(tier, best)
      _plot, best -> best
    end)
  end

  @doc "Can the generator of a side of a team's base be damaged: are the plugs of that side down?"
  @spec open?(t(), team(), :north | :south) :: boolean()
  def open?(b, team, sector) do
    not Enum.any?(b.sides[team].plots, fn {_index, p} -> p.sector == sector and p.working? end)
  end

  @doc "What a death costs a team: `death` less what its Respawn Terminal saves."
  def death_cost(b, team),
    do: b.rules.death - by_tier(b.rules.terminal, tier_of(b, team, "respawn_terminal"))

  @doc "How long a team's capture of a node runs."
  def capture_ms(b, team, node) do
    base =
      if b.nodes[node].owner == other(team), do: b.rules.recapture_ms, else: b.rules.capture_ms

    round(base * (1 - by_tier(b.rules.refinery, tier_of(b, team, "refinery"))))
  end

  defp by_tier(_values, 0), do: 0
  defp by_tier(values, tier), do: elem(values, tier - 1)

  @doc """
  The spell of a plug's ability at its tier, or nil: `sector` picks the entrance of a guard plug's Reinforcements. The
  client's list holds Red's three tiers, then Blue's; for a plug with guards, first the south plot's and then the north's
  for Red (plots 2 and 6), whose spells name the entrance.
  """
  @spec ability(t(), team(), non_neg_integer()) :: pos_integer() | nil
  def ability(b, team, index) do
    with %{plug: plug_id, tier: tier} <- plot(b, team, index),
         %{abilities: abilities} when abilities != [] <- Warplots.plug_info(plug_id) do
      half = if length(abilities) > 6 and index == 6, do: 6, else: 0
      Enum.at(abilities, half + team * 3 + tier - 1)
    else
      _ -> nil
    end
  end

  @doc "The abilities a team can use now: `[%{index, spell4_id, kind}]`, those of its working plugs."
  def abilities(b, team) do
    for {index, %{working?: true, kind: kind}} <- Enum.sort(b.sides[team].plots),
        spell = ability(b, team, index),
        do: %{index: index, spell4_id: spell, kind: kind}
  end

  # -- time -------------------------------------------------------------------------------

  @doc "The battle begins."
  @spec start(t(), integer()) :: {t(), events()}
  def start(%__MODULE__{phase: :idle} = b, now) do
    b = %{b | phase: :fight, last_tick: now, drain_at: now + b.rules.drain_ms}

    opened =
      for team <- [0, 1],
          sector <- @sectors,
          open?(b, team, sector),
          do: {:generator, team, sector, :open}

    {b, [{:energy, 0}, {:energy, 1}, {:paks, 0}, {:paks, 1} | opened]}
  end

  def start(b, _now), do: {b, []}

  @doc "Time passes: the drain, the Nano-Paks of the nodes, the captures that end."
  @spec tick(t(), integer()) :: {t(), events()}
  def tick(%__MODULE__{phase: :fight} = b, now) do
    {b, captured} = captures(b, now)
    {b, paid} = pay_nodes(b, max(now - b.last_tick, 0))
    {b, drained} = drain(%{b | last_tick: now}, now, [])
    settle(b, captured ++ paid ++ drained)
  end

  def tick(b, _now), do: {b, []}

  defp captures(b, now) do
    Enum.reduce(b.nodes, {b, []}, fn
      {id, %{capture: %{team: team, until: until}, owner: previous}}, {b, events}
      when now >= until ->
        {put_in(b.nodes[id], %{owner: team, capture: nil}),
         events ++ [{:node, id, team, previous}]}

      _node, acc ->
        acc
    end)
  end

  defp pay_nodes(b, ms) do
    Enum.reduce([0, 1], {b, []}, fn team, {b, events} ->
      case nodes_held(b, team) * b.rules.node_paks * ms / 1000 do
        +0.0 -> {b, events}
        paks -> {update_in(b.sides[team].paks, &(&1 + paks)), events ++ [{:paks, team}]}
      end
    end)
  end

  defp drain(%{drain_at: at} = b, now, _events) when now >= at do
    b = %{b | drain_at: at + b.rules.drain_ms}
    drain(lose(lose(b, 0, b.rules.drain), 1, b.rules.drain), now, [{:energy, 0}, {:energy, 1}])
  end

  defp drain(b, _now, events), do: {b, events}

  defp lose(b, team, energy), do: update_in(b.sides[team].energy, &(&1 - energy))

  # The battle is over as a team's Energy, or its second generator, is gone.
  defp settle(%{phase: :fight} = b, events) do
    fallen = for team <- [0, 1], both_down?(b, team), do: team
    empty = for team <- [0, 1], b.sides[team].energy <= 0, do: team

    case {fallen, empty} do
      {[], []} -> {b, events}
      {[], [team]} -> win(b, other(team), :energy, events)
      # Both run out in the same moment: the one with more left before it wins, level is a draw.
      {[], [_, _]} -> win(b, leader(b), :energy, events)
      {[team], _} -> win(b, other(team), :generators, events)
      {[_, _], _} -> win(b, :draw, :generators, events)
    end
  end

  defp settle(b, events), do: {b, events}

  defp both_down?(b, team),
    do: Enum.all?(b.sides[team].generators, fn {_sector, g} -> g.destroyed? end)

  @doc "The team with more Energy left, or `:draw`: who wins a battle that is cut short."
  @spec leader(t()) :: team() | :draw
  def leader(b) do
    cond do
      b.sides[0].energy > b.sides[1].energy -> 0
      b.sides[1].energy > b.sides[0].energy -> 1
      true -> :draw
    end
  end

  defp win(b, winner, reason, events),
    do: {%{b | phase: :over, winner: winner}, events ++ [{:won, winner, reason}]}

  # -- what happens -----------------------------------------------------------------------

  @doc "A player of `team` died."
  @spec died(t(), team()) :: {t(), events()}
  def died(%__MODULE__{phase: :fight} = b, team),
    do: b |> lose(team, death_cost(b, team)) |> settle([{:energy, team}])

  def died(b, _team), do: {b, []}

  @doc """
  A player of `team` has used a node (the cast is over): their capture begins, or, when the other team's runs, it stops
  that one. A node the team holds, or is capturing, is refused.
  """
  @spec use_node(t(), 1..5, team(), integer()) :: {t(), events()} | {:error, atom()}
  def use_node(%__MODULE__{phase: phase}, _node, _team, _now) when phase != :fight,
    do: {:error, :not_fighting}

  def use_node(b, id, team, now) do
    case b.nodes[id] do
      nil ->
        {:error, :unknown_node}

      %{capture: %{team: ^team}} ->
        {:error, :already_capturing}

      %{owner: ^team, capture: nil} ->
        {:error, :already_held}

      # The holder's own node: the capture is stopped and the node stays theirs.
      %{owner: ^team} = node ->
        {put_in(b.nodes[id], %{node | capture: nil}), [{:capture_stopped, id}]}

      node ->
        ms = capture_ms(b, team, id)
        stopped = if node.capture, do: [{:capture_stopped, id}], else: []

        {put_in(b.nodes[id], %{node | capture: %{team: team, until: now + ms}}),
         stopped ++ [{:capturing, id, team, ms}]}
    end
  end

  @doc "A plug of `team` is destroyed."
  @spec plug_destroyed(t(), team(), non_neg_integer()) :: {t(), events()}
  def plug_destroyed(%__MODULE__{phase: :fight} = b, team, index) do
    case plot(b, team, index) do
      %{working?: true, sector: sector} ->
        b = put_in(b.sides[team].plots[index].working?, false)
        b = update_in(b.sides[other(team)].plugs_destroyed, &(&1 + 1))

        opened =
          if sector != :centre and open?(b, team, sector),
            do: [{:generator, team, sector, :open}],
            else: []

        b
        |> lose(team, b.rules.plug)
        |> settle([{:plug_down, team, index}, {:energy, team} | opened])

      _ ->
        {b, []}
    end
  end

  def plug_destroyed(b, _team, _index), do: {b, []}

  @doc "The health of a plug of `team`, as a share: a destroyed one works again from `restored` on."
  @spec plug_health(t(), team(), non_neg_integer(), number()) :: {t(), events()}
  def plug_health(%__MODULE__{phase: :fight} = b, team, index, share) do
    case plot(b, team, index) do
      %{working?: false, sector: sector} when share >= b.rules.restored ->
        shut =
          if sector != :centre and open?(b, team, sector),
            do: [{:generator, team, sector, :shut}],
            else: []

        {put_in(b.sides[team].plots[index].working?, true), [{:plug_up, team, index} | shut]}

      _ ->
        {b, []}
    end
  end

  def plug_health(b, _team, _index, _share), do: {b, []}

  @doc "A generator of `team` is destroyed."
  @spec generator_destroyed(t(), team(), :north | :south) :: {t(), events()}
  def generator_destroyed(%__MODULE__{phase: :fight} = b, team, sector) do
    if b.sides[team].generators[sector].destroyed? do
      {b, []}
    else
      b
      |> put_in([Access.key(:sides), team, :generators, sector, :destroyed?], true)
      |> settle([{:generator, team, sector, :destroyed}])
    end
  end

  def generator_destroyed(b, _team, _sector), do: {b, []}

  # -- what Nano-Paks buy ------------------------------------------------------------------

  @doc "`team` pays `cost` Nano-Paks."
  @spec spend(t(), team(), non_neg_integer()) :: {t(), events()} | {:error, :no_paks}
  def spend(b, team, cost) do
    if b.sides[team].paks >= cost,
      do: {update_in(b.sides[team].paks, &(&1 - cost)), [{:paks, team}]},
      else: {:error, :no_paks}
  end

  @doc "`team` is given Nano-Paks (a tester's)."
  def give(b, team, paks),
    do: {update_in(b.sides[team].paks, &max(&1 + paks, 0.0)), [{:paks, team}]}

  @doc "`team` loses a share (0 to 1) of a full pool of Energy (a tester's)."
  @spec lose_share(t(), team(), number()) :: {t(), events()}
  def lose_share(%__MODULE__{phase: :fight} = b, team, share),
    do: b |> lose(team, round(b.rules.energy * share)) |> settle([{:energy, team}])

  def lose_share(b, _team, _share), do: {b, []}

  @doc "The price of a plug's next tier, or nil at the last one."
  def upgrade_cost(b, team, index) do
    with %{plug: plug_id, tier: tier} when tier < @max_tier <- plot(b, team, index),
         %{upgrade_costs: costs} <- Warplots.plug_info(plug_id) do
      elem(costs, tier)
    else
      _ -> nil
    end
  end

  @doc "A plug goes up a tier, and its team pays for it."
  @spec upgrade(t(), team(), non_neg_integer()) :: {t(), events()} | {:error, atom()}
  def upgrade(%__MODULE__{phase: :fight} = b, team, index) do
    with %{working?: working?, tier: tier} <- plot(b, team, index) || {:error, :no_plug},
         {:working, true} <- {:working, working?},
         cost when cost != nil <- upgrade_cost(b, team, index),
         {%__MODULE__{} = b, paid} <- spend(b, team, cost) do
      {put_in(b.sides[team].plots[index].tier, tier + 1),
       paid ++ [{:tier, team, index, tier + 1}]}
    else
      nil -> {:error, :max_tier}
      {:working, false} -> {:error, :destroyed}
      {:error, reason} -> {:error, reason}
    end
  end

  def upgrade(_b, _team, _index), do: {:error, :not_fighting}

  @doc """
  `team` uses the ability of the plug on plot `index`: it must work. The cast itself has the client's cooldown; `key` and
  `cooldown_ms` hold it for the whole team, since the ability is the plug's and not the player's.
  """
  @spec use_ability(
          t(),
          team(),
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          integer()
        ) ::
          {t(), events()} | {:error, atom()}
  def use_ability(%__MODULE__{phase: :fight} = b, team, index, cost, cooldown_ms, now) do
    cond do
      not match?(%{working?: true}, plot(b, team, index)) ->
        {:error, :destroyed}

      not ready?(b.sides[team].cooldowns[index], now) ->
        {:error, :cooldown}

      true ->
        with {%__MODULE__{} = b, paid} <- spend(b, team, cost),
             do: {put_in(b.sides[team].cooldowns[index], now + cooldown_ms), paid}
    end
  end

  def use_ability(_b, _team, _index, _cost, _cooldown_ms, _now), do: {:error, :not_fighting}

  # (The clock is the VM's monotonic one, which can be negative: "never" is nil, not 0.)
  defp ready?(nil, _now), do: true
  defp ready?(at, now), do: now >= at

  # -- bosses -----------------------------------------------------------------------------

  @doc "Can `team` summon a boss now: a working Boss Summoner, no boss out, the last one long enough ago?"
  @spec may_summon(t(), team(), integer()) :: :ok | {:error, atom()}
  def may_summon(%__MODULE__{phase: phase}, _team, _now) when phase != :fight,
    do: {:error, :not_fighting}

  def may_summon(b, team, now) do
    side = b.sides[team]

    cond do
      not match?(%{working?: true, kind: :boss}, side.plots[@plot_boss]) -> {:error, :no_summoner}
      side.boss != nil -> {:error, :boss_out}
      not ready?(side.boss_ready_at, now) -> {:error, :cooldown}
      true -> :ok
    end
  end

  @doc "`team` summons the boss of a token."
  @spec summon_boss(t(), team(), pos_integer(), integer()) :: {t(), events()} | {:error, atom()}
  def summon_boss(b, team, token_id, now) do
    with :ok <- may_summon(b, team, now) do
      side = %{
        b.sides[team]
        | boss: %{token: token_id, at: :home},
          boss_ready_at: now + b.rules.boss_cooldown_ms
      }

      {put_in(b.sides[team], side), [{:boss, team, :summoned}]}
    end
  end

  @doc "Direct Boss: the boss of `team` goes to the other warplot, or comes back."
  @spec direct_boss(t(), team()) :: {t(), events()} | {:error, atom()}
  def direct_boss(b, team) do
    case b.sides[team].boss do
      nil -> {:error, :no_boss}
      %{at: :home} -> {put_in(b.sides[team].boss.at, :away), [{:boss, team, :sent}]}
      %{at: :away} -> {put_in(b.sides[team].boss.at, :home), [{:boss, team, :returned}]}
    end
  end

  @doc "The boss of `team` was killed."
  @spec boss_died(t(), team()) :: {t(), events()}
  def boss_died(%__MODULE__{phase: :fight} = b, team) do
    if b.sides[team].boss,
      do:
        put_in(b.sides[team].boss, nil)
        |> lose(team, b.rules.boss)
        |> settle([{:boss, team, :dead}, {:energy, team}]),
      else: {b, []}
  end

  def boss_died(b, _team), do: {b, []}
end
