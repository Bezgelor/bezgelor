defmodule BezgelorWorld.Scripts.GeneticArchives.PhagetechPrototypes do
  @moduledoc """
  The Phagetech Prototypes (Genetic Archives, objective 413): four bots, two
  active at a time. Research: `docs/raids/genetic-archives.md` ("3. Phagetech
  Prototypes").

  The Commander (Creature2 54032) is the encounter's unit and runs the
  rotation; the Augmentor (54029), Protector (54031) and Fabricator (54030)
  are the instance's `units` (`PhagetechPrototypes.Bot`), spawned by the
  Commander on the hub's other anchors (WorldLocation2 40130, 44680, 44681,
  derived; that they are the pedestals is a guess).

    * **Rotation** (reference, RaidCore `Prototypes.lua`): the Commander at
      the pull, the Augmentor at 20 s; then every 60 s the oldest active bot
      powers down (59801, 10 s channel) and the next powers up (59802, 5 s):
      Commander, Augmentor, Protector, Fabricator. An inactive bot stands on
      its pedestal and can't be hurt.
    * **Openers** when a bot powers up (reference): the Commander's Malicious
      Uplink (66646), the Augmentor's Reality Dissolution (66635: ChangePhase,
      which the zone does not support yet, so the phase realm is not built),
      the Protector's Gravitational Singularity (an orb, 58500, pulling with
      its 14.5-20 m ring 66475; "Event Horizon" fails when it lives 15 s), the
      Fabricator's Techno-Phage Catalyst (ten Catalyst Nodes, 58502, each a 3 m
      circle, 66487, that needs a player inside, or Catalytic Combustion 66490
      hurts everyone).
    * **Destroyed bots**: each bot has its own health (guess: the wiki's
      8,501,722 read as "each"; whether health was shared is open question 6).
      At 3 % a bot shuts down (invulnerable, silent, designed so that the four
      die together and the encounter's lockout is saved once); when all four
      are down they die.
    * **Berserk at 585 s** (reference, RaidCore): the JSON's enrage.

  Script state: `active` (guids), `down` (destroyed guids), `bots` (`%{role => guid}`).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @order [:commander, :augmentor, :protector, :fabricator]
  @ids %{commander: 54_032, augmentor: 54_029, protector: 54_031, fabricator: 54_030}
  # WorldLocation2 40130, 44680, 44681 (derived): the other pedestals (guess).
  @pedestals %{augmentor: {1936.7, -306.6, -66.8}, protector: {1917.9, -306.6, -121.1}, fabricator: {1873.1, -306.6, -59.8}}
  @second_at 20_000
  @rotate_every 60_000
  @power_up_ms 5_000
  @powering_down 59_801
  @powering_up 59_802
  @down_pct 3.0

  def creature_ids, do: Map.values(@ids)
  def role_of(creature_id), do: Enum.find_value(@ids, fn {role, id} -> if id == creature_id, do: role end)

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      spawns =
        for role <- [:augmentor, :protector, :fabricator] do
          {:spawn, @ids[role], @pedestals[role], %{tag: role, faction: 1209}}
        end

      {spawns ++ [{:timer, :inactive_setup, 100}], Map.merge(state(ctx), fresh())}
    end)
  end

  defp fresh, do: %{active: [], down: MapSet.new(), next: 2, pulled_at: nil}

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      Logger.info("[Script] Phagetech Prototypes: the Commander is active", zone_id: ctx.world_id)
      {[{:timer, :second_bot, @second_at}], %{state(ctx) | active: [:commander], next: 1, pulled_at: now(ctx)}}
    end)
  end

  @impl true
  def on_timer(:inactive_setup, _data, ctx), do: Enum.flat_map([:augmentor, :protector, :fabricator], &deactivate(&1, ctx))

  def on_timer(:second_bot, _data, ctx) do
    s = state(ctx)
    {actions, s} = power_up(next_role(s), %{ctx | state: s})
    {actions ++ [{:timer, :rotate, @rotate_every}], s}
  end

  def on_timer(:rotate, _data, ctx) do
    s = state(ctx)

    if s.phase == nil do
      :ok
    else
      {down_actions, s} =
        case s.active do
          [oldest | rest] when length(s.active) >= 2 ->
            Logger.info("[Script] Phagetech Prototypes: #{oldest} powers down", zone_id: ctx.world_id)
            {[{:cast, unit(oldest, ctx), @powering_down, unit(oldest, ctx)}] ++ deactivate(oldest, ctx), %{s | active: rest}}

          _ ->
            {[], s}
        end

      {up_actions, s} = power_up(next_role(s), %{ctx | state: s})
      {down_actions ++ up_actions ++ [{:timer, :rotate, @rotate_every}], s}
    end
  end

  def on_timer({:activate, role}, _data, ctx) do
    if state(ctx).phase != nil and role in state(ctx).active, do: activate(role, ctx), else: :ok
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # The next bot in the order that isn't destroyed or already active.
  defp next_role(s) do
    candidates = for r <- @order, r not in s.active, not MapSet.member?(s.down, r), do: r
    n = length(@order)

    Enum.find_value(0..(n - 1), fn k ->
      r = Enum.at(@order, rem(s.next + k, n))
      if r in candidates, do: r
    end)
  end

  defp power_up(nil, ctx), do: {[], state(ctx)}

  defp power_up(role, ctx) do
    s = state(ctx)
    Logger.info("[Script] Phagetech Prototypes: #{role} powers up", zone_id: ctx.world_id)
    mechanic(ctx, "power_up", Atom.to_string(role))
    idx = Enum.find_index(@order, &(&1 == role))

    {[{:cast, unit(role, ctx), @powering_up, unit(role, ctx)}, {:timer, {:activate, role}, @power_up_ms}],
     %{s | active: s.active ++ [role], next: rem(idx + 1, length(@order))}}
  end

  # A bot comes alive: it can be hurt, fights the Commander's tank (a pet he fights is not on its list) and fires its opener.
  defp activate(:commander, _ctx), do: [{:set_flags, :self, %{invulnerable: false}}, {:hold, :self, 0}, {:signal, :self, :bot_activate, nil}]

  defp activate(role, ctx) do
    u = unit(role, ctx)

    [
      {:set_flags, u, %{invulnerable: false, passive: false, stationary: false}},
      {:hold, u, 0},
      {:fixate, u, Context.tank(ctx) || :target, 8_000},
      {:signal, {:creature_id, @ids[role]}, :bot_activate, nil}
    ]
  end

  defp deactivate(:commander, _ctx), do: [{:set_flags, :self, %{invulnerable: true}}, {:hold, :self, 600_000}, {:signal, :self, :bot_deactivate, nil}]

  defp deactivate(role, ctx) do
    u = unit(role, ctx)
    [{:set_flags, u, %{invulnerable: true, passive: true, stationary: true}}, {:hold, u, 600_000}, {:signal, {:creature_id, @ids[role]}, :bot_deactivate, nil}]
  end

  defp unit(:commander, _ctx), do: :self
  defp unit(role, _ctx), do: {:spawned, role}

  # -- signals ------------------------------------------------------------------------

  # The Commander's own opener and kit (its encounter phases "active" / "idle").
  @impl true
  def on_signal(:bot_activate, _data, ctx) do
    Encounter.chain(Encounter.on_signal(:phase, "active", ctx), ctx, fn ctx -> [{:cast, :self, 66_646, Encounter.resolve_target(:random_player, ctx)}] end)
  end

  def on_signal(:bot_deactivate, _data, ctx), do: Encounter.on_signal(:phase, "idle", ctx)

  # A bot shut down (3 %): when all four are, they die.
  def on_signal(:bot_down, role, ctx) do
    s = state(ctx)

    if MapSet.member?(s.down, role) do
      :ok
    else
      down = MapSet.put(s.down, role)
      Logger.info("[Script] Phagetech Prototypes: #{role} destroyed (#{MapSet.size(down)}/4)", zone_id: ctx.world_id)
      mechanic(ctx, "bot_destroyed", Atom.to_string(role))
      s = %{s | down: down, active: List.delete(s.active, role)}

      if MapSet.size(down) == 4 do
        Logger.info("[Script] Phagetech Prototypes: all four destroyed", zone_id: ctx.world_id)
        kills = for r <- [:augmentor, :protector, :fabricator], do: {:kill, {:spawned, r}}
        unflag = for r <- [:augmentor, :protector, :fabricator], do: {:set_flags, {:spawned, r}, %{invulnerable: false}}
        {unflag ++ [{:set_flags, :self, %{invulnerable: false}}] ++ kills ++ [{:kill, :self}], s}
      else
        # A replacement powers up at once when one of the two active bots goes.
        {up, s} = if length(s.active) < 2, do: power_up(next_role(s), %{ctx | state: s}), else: {[], s}
        {up, s}
      end
    end
  end

  # Event Horizon: the singularity lived 15 s.
  def on_signal(:singularity_survived, _data, _ctx),
    do: [{:signal, :map, :challenge_failed, %{objective: 2500, why: "Event Horizon: a Gravitational Singularity lived 15 s"}}]

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      case Context.owner(ctx) do
        %{health_pct: pct} when pct <= @down_pct ->
          if MapSet.member?(state(ctx).down, :commander),
            do: [],
            else: [{:set_flags, :self, %{invulnerable: true}}, {:hold, :self, 600_000}, {:signal, :self, :bot_deactivate, nil}, {:signal, :self, :bot_down, :commander}]

        _ ->
          []
      end
    end)
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      # A wipe: the bots come back as they spawned.
      respawn =
        for role <- [:augmentor, :protector, :fabricator] do
          [{:despawn, {:spawned, role}}, {:spawn, @ids[role], @pedestals[role], %{tag: role, faction: 1209}}]
        end
        |> List.flatten()

      {[{:despawn, {:spawned, :singularity}}, {:despawn, {:spawned, :catalyst}}, {:despawn, {:spawned, :adds}}] ++
         respawn ++ [{:timer, :inactive_setup, 300}, {:set_flags, :self, %{invulnerable: false}}, {:hold, :self, 0}],
       Map.merge(state(ctx), fresh())}
    end)
  end

  @doc false
  def mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Phagetech Prototypes", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end
end

defmodule BezgelorWorld.Scripts.GeneticArchives.PhagetechPrototypes.Bot do
  @moduledoc """
  The Augmentor (54029), Protector (54031) and Fabricator (54030) of the
  Phagetech Prototypes (`units` in `genetic-archives.json`): their kit runs
  only while the Commander has them active (phase "active"); on powering up
  each fires its opener; at 3 % health it shuts down and tells the Commander.
  See `GeneticArchives.PhagetechPrototypes`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.GeneticArchives.PhagetechPrototypes, as: Prototypes

  @commander 54_032
  @singularity 58_500
  @singularity_pull 66_475
  @catalyst_node 58_502
  @catalyst 66_487
  @catalyst_nodes 10
  @singularity_ms 15_000
  @singularity_health 150_000
  @down_pct 3.0

  @impl true
  def on_signal(:bot_activate, _data, ctx) do
    role = Prototypes.role_of(Context.owner(ctx).creature_id)
    Encounter.chain(Encounter.on_signal(:phase, "active", ctx), ctx, fn ctx -> opener(role, ctx) end)
  end

  def on_signal(:bot_deactivate, _data, ctx), do: Encounter.on_signal(:phase, "idle", ctx)
  def on_signal(name, data, ctx), do: super(name, data, ctx)

  defp opener(:augmentor, ctx), do: [{:cast, :self, 66_635, Encounter.resolve_target(:random_player, ctx)}]

  defp opener(:protector, ctx) do
    case Context.random_player(ctx, 60.0) do
      %{position: p} ->
        [
          {:spawn, @singularity, p, %{tag: :singularity, faction: 1209}},
          {:timer, :singularity_pull, 1_000},
          {:timer, :singularity_check, @singularity_ms}
        ]

      nil ->
        []
    end
  end

  defp opener(:fabricator, ctx) do
    {x, y, z} = Context.owner(ctx).position

    for k <- 1..@catalyst_nodes do
      a = k * 2 * :math.pi() / @catalyst_nodes
      d = 8.0 + rem(k, 3) * 6.0
      {:spawn, @catalyst_node, {x + d * :math.cos(a), y, z + d * :math.sin(a)}, %{tag: :catalyst}}
    end ++ [{:timer, :catalyst_cast, 2_500}]
  end

  defp opener(_role, _ctx), do: []

  @impl true
  def on_timer(:singularity_pull, _data, ctx) do
    case Context.spawned(ctx, :singularity) do
      [orb | _] ->
        # Its health (designed: "the orb dies within 15 s" is Event Horizon; the formula's would take minutes).
        health = if match?(%{max_health: @singularity_health}, Context.creature(ctx, orb)), do: [], else: [{:set_max_health, orb, @singularity_health}]
        health ++ [{:set_flags, orb, %{passive: true, stationary: true}}, {:auto_attack, orb, false}, {:cast, orb, @singularity_pull, orb}, {:timer, :singularity_pull, 3_000}]

      [] ->
        :ok
    end
  end

  def on_timer(:singularity_check, _data, ctx) do
    alive = Enum.filter(Context.spawned(ctx, :singularity), &match?(%{alive?: true}, Context.creature(ctx, &1)))
    if alive != [], do: [{:signal, {:creature_id, @commander}, :singularity_survived, nil}], else: :ok
  end

  def on_timer(:catalyst_cast, _data, ctx) do
    nodes = Context.spawned(ctx, :catalyst)

    Enum.flat_map(nodes, fn n -> [{:set_flags, n, %{passive: true, stationary: true, invulnerable: true}}, {:auto_attack, n, false}, {:cast, n, @catalyst, n}] end) ++
      [{:timer, :catalyst_gone, 6_000}]
  end

  def on_timer(:catalyst_gone, _data, _ctx), do: [{:despawn, {:spawned, :catalyst}}]

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      case Context.owner(ctx) do
        %{health_pct: pct, creature_id: id} when pct <= @down_pct ->
          if Map.get(state(ctx), :shut_down),
            do: {[], state(ctx)},
            else:
              {[{:set_flags, :self, %{invulnerable: true, passive: true, stationary: true}}, {:hold, :self, 600_000},
                {:signal, {:creature_id, @commander}, :bot_down, Prototypes.role_of(id)}], Map.put(state(ctx), :shut_down, true)}

        _ ->
          []
      end
    end)
  end

  @impl true
  def on_evade(_ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.GeneticArchives.CatalystNode do
  @moduledoc """
  A Phagetech Catalyst Node (Creature2 58502) of the Fabricator's opener: its
  3 m circle (66487, DistributedDamage) needs a player inside; when it lands
  on nobody, Catalytic Combustion (66490) hurts everyone (10 % of health,
  designed: 66490 has no telegraph to deliver it). Reference: the wiki.
  """
  use BezgelorWorld.Script, creature: [58_502]

  @catalyst 66_487
  @combustion 66_490
  @combustion_pct 0.10

  @impl true
  def on_spell_hit(@catalyst, hit, ctx) do
    players = Enum.filter(hit, &(BezgelorWorld.Script.Context.player(ctx, &1) != nil))

    if players == [] do
      for p <- BezgelorWorld.Script.Context.players(ctx), p.alive? do
        {:hurt, p.guid, round((p.max_health || 1) * @combustion_pct), nil}
      end ++ [{:cast, :self, @combustion, :self}, {:despawn, :self}]
    else
      [{:despawn, :self}]
    end
  end

  def on_spell_hit(_spell, _hit, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.GeneticArchives.DestructoConstruct do
  @moduledoc """
  The Fabricator's Destructo Construct X (Creature2 54056): it casts
  Self-Destruct (59709: 12 s, circle r25, derived) as it appears; "Cut the
  Red Wire" wants each dead within 5 s (reference). See
  `GeneticArchives.PhagetechPrototypes`.
  """
  use BezgelorWorld.Script, creature: [54_056]

  @impl true
  def on_load(_ctx), do: [{:set_flags, :self, %{stationary: true}}, {:auto_attack, :self, false}, {:cast, :self, 59_709, :self}, {:timer, :gone, 12_500}]

  @impl true
  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_n, _d, _ctx), do: :ok
end
