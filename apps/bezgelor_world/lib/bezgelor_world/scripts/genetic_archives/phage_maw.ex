defmodule BezgelorWorld.Scripts.GeneticArchives.PhageMaw do
  @moduledoc """
  Phage Maw (Genetic Archives, objective 411; Creature2 52974), the encounter
  block in `genetic-archives.json` plus the batteries, the bombs and the air
  phase. Research: `docs/raids/genetic-archives.md` ("4. Phage Maw").

    * **The pull** (reference): he starts out of reach (invulnerable, passive)
      behind his augmented shield. The raid carries Plasma Storage Tanks
      ("batteries", Creature2 53173) into three Plasma Shield Generators
      (53102), six each. A player who walks onto a battery (3 m, designed) holds
      it: "Give Action Bar" (56780, reference) roots them and shows the bar of
      one button, "Throw Plasma Tank" (57760). The tank flies where they look
      (`TankFlight`): into a generator, into the hands of a player in its way,
      who then holds it the same way, or to the floor, where it can be picked
      up again. A holder who dies or leaves drops it; one who is moved to a
      generator (6 m) puts it in. The positions are guesses (generators 120
      degrees apart at 25 m, batteries on a 40 m ring).
    * **18 batteries in**: "The augmented shield has been destroyed!"
      (RaidCore), he lands (Bombardment 56517) and the ground phase starts.
    * **Ground phase** (the JSON's phase "ground": Laser Blast, Plasma Flower,
      Obliterate): Detonation Bombs (60612) at 20, 49 and 78 s (reference,
      RaidCore), four bombs (54289) the first time, five after (reference,
      ws-strategies); a bomb killed is harmless; at 104 s every bomb left
      detonates (60614) and hurts everyone (10 % of health per bomb,
      designed), and he takes off.
    * **Air phase** (reference): untargetable, Aerial Bombardment (57215, 45 s)
      with rockets (57225, a 3 m circle on a random player every 3 s, guess);
      then one player is made the Augmentation Candidate (56985: a healer, else
      anyone but the tank; designed) and raises the Impenetrable Plasma Shield
      (56945, r8.6); Crater (60442, 7.5 s) kills everyone outside it. He lands
      and the ground phase starts again. "Clear The Air" (2499, airborne 30 s)
      fails: the harpoon terminals that shorten the flight (57255) are not
      built.

  Script state for the simulator: `stage` (`:shielded`, `:ground`, `:air`,
  `:crater`), `carrying` (`%{player => position}`), `charges` (per generator),
  `shield_carrier`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.GeneticArchives.TankFlight

  @generator 53_102
  @battery 53_173
  @bomb 54_289
  @per_generator 6
  @batteries 18

  # "Plasma Tank" (the tank in the air), "Give Action Bar" (the root and the bar; the player casts it on themselves, as
  # its caster is gone a moment later) and the green burst of "Plasma Tank VFX" where a tank goes in (its use is a guess).
  @tank 54_351
  @holds 56_780
  @burst 57_846
  @friendly 219
  @room 42.0
  @look_ms 250

  @bombardment_land 56_517
  @detonation_bombs 60_612
  @detonation 60_614
  @aerial 57_215
  @rocket 57_225
  @candidate 56_985
  @super_shield 56_945
  @crater 60_442

  @bomb_waves [20_000, 49_000, 78_000]
  @ground_ms 104_000
  @air_ms 45_000
  @crater_ms 7_500
  @rocket_every 3_000
  @shield_radius 8.6
  @bomb_pct 0.10
  @bomb_health 150_000

  @doc "Generator and battery positions around the anchor (guess)."
  def layout({ax, ay, az}) do
    generators = for k <- 0..2, a = k * 2 * :math.pi() / 3, do: {ax + 25.0 * :math.cos(a), ay, az + 25.0 * :math.sin(a)}

    batteries =
      for k <- 0..(@batteries - 1), a = k * 2 * :math.pi() / @batteries + 0.17, do: {ax + 40.0 * :math.cos(a), ay, az + 40.0 * :math.sin(a)}

    {generators, batteries}
  end

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      anchor = anchor(ctx)
      {spawns, _} = arena(anchor)

      {spawns ++ shielded(),
       Map.merge(state(ctx), %{anchor: anchor, stage: :shielded, carrying: %{}, tanks: %{}, thrown: 0, looking: false, charges: %{}, deposited: 0, delivered: MapSet.new(), wave: 0, bombs_per_wave: 4, shield_carrier: nil, airborne_at: nil})}
    end)
  end

  defp arena(anchor) do
    {generators, batteries} = layout(anchor)

    spawns =
      Enum.with_index(generators, &{:spawn, @generator, &1, %{tag: {:generator, &2}}}) ++
        Enum.map(batteries, &{:spawn, @battery, &1, %{tag: :battery}})

    {spawns, generators}
  end

  defp shielded, do: [{:set_flags, :self, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, :self, false}, {:timer, :props, 200}]

  defp anchor(ctx) do
    case Context.owner(ctx) do
      %{spawn_position: {_, _, _} = p} -> p
      %{position: p} -> p
      _ -> {0.0, 0.0, 0.0}
    end
  end

  # -- the batteries ---------------------------------------------------------------------

  @impl true
  def on_signal(:battery_touched, %{battery: battery, player: player}, ctx) do
    s = state(ctx)

    with true <- s.stage == :shielded and not Map.has_key?(s.carrying, player) and battery in Context.spawned(ctx, :battery),
         %{alive?: true, position: at} <- Context.player(ctx, player) do
      {look, s} = look(%{s | carrying: Map.put(s.carrying, player, at)})
      {[{:apply_aura, player, @holds}, {:despawn, battery}] ++ look, s}
    else
      _ -> :ok
    end
  end

  def on_signal(:generator_reached, %{generator: generator, player: player}, ctx) do
    s = state(ctx)

    if s.stage == :shielded and Map.has_key?(s.carrying, player) and open?(s, generator) do
      {actions, s} = put_in_generator(ctx, %{s | carrying: Map.delete(s.carrying, player)}, generator, player)
      {let_go(player) ++ actions, s}
    else
      :ok
    end
  end

  # The bar's button (`ThrowPlasmaTank`).
  def on_signal(:tank_thrown, player, ctx) do
    s = state(ctx)

    with true <- s.stage == :shielded and Map.has_key?(s.carrying, player),
         %{alive?: true, position: from, rotation: {yaw, _, _}} <- Context.player(ctx, player) do
      flight = TankFlight.new(player, from, yaw, now(ctx), {s.anchor, @room})
      tag = {:tank, s.thrown}
      {look, s} = look(%{s | carrying: Map.delete(s.carrying, player), tanks: Map.put(s.tanks, tag, flight), thrown: s.thrown + 1})

      {let_go(player) ++
         [
           {:spawn, @tank, from, %{tag: tag, yaw: yaw, keep_height: true, aggro: false, faction: @friendly}},
           {:set_flags, {:spawned, tag}, %{invulnerable: true, passive: true, never_fights: true}},
           {:auto_attack, {:spawned, tag}, false},
           {:move_to, {:spawned, tag}, TankFlight.lands_at(flight), TankFlight.speed()}
         ] ++ look, s}
    else
      _ -> :ok
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  defp open?(s, generator), do: Map.get(s.charges, generator, 0) < @per_generator

  defp put_in_generator(ctx, s, generator, player) do
    deposited = s.deposited + 1
    s = %{s | charges: Map.update(s.charges, generator, 1, &(&1 + 1)), deposited: deposited, delivered: MapSet.put(s.delivered, player)}
    Logger.info("[Script] Phage Maw: battery #{deposited}/#{@batteries} in", zone_id: ctx.world_id)
    burst = [{:apply_aura, generator, @burst}]

    if deposited >= @batteries do
      {actions, s} = shield_down(%{ctx | state: s})
      {burst ++ actions, s}
    else
      {burst, s}
    end
  end

  # The root and the bar go with the battery.
  defp let_go(player), do: [{:remove_aura, player, @holds}]

  defp drop(at), do: [{:spawn, @battery, at, %{tag: :battery}}, {:timer, :props, 200}]

  # One timer for all holders and tanks.
  defp look(%{looking: true} = s), do: {[], s}
  defp look(s), do: {[{:timer, :look, @look_ms}], %{s | looking: true}}

  # A holder who died or left: the battery lies where they were.
  defp holders(ctx, s) do
    Enum.reduce(s.carrying, {[], s}, fn {player, last}, {actions, s} ->
      case Context.player(ctx, player) do
        %{alive?: true, position: at} -> {actions, put_in(s.carrying[player], at)}
        gone -> {actions ++ let_go(player) ++ drop((gone && gone.position) || last), %{s | carrying: Map.delete(s.carrying, player)}}
      end
    end)
  end

  defp tanks(ctx, s) do
    Enum.reduce(s.tanks, {[], s}, fn {tag, flight}, {actions, s} ->
      generators = for k <- 0..2, g <- Context.spawned(ctx, {:generator, k}), open?(s, g), %{position: at} <- [Context.creature(ctx, g)], do: {g, at}
      players = for p <- Context.players(ctx), p.alive?, not Map.has_key?(s.carrying, p.guid), do: {p.guid, p.position}
      landed = %{s | tanks: Map.delete(s.tanks, tag)}
      gone = [{:despawn, {:spawned, tag}}]

      case TankFlight.look(flight, now(ctx), generators, players) do
        {:flies, flight} ->
          {actions, put_in(s.tanks[tag], flight)}

        {:generator, generator} ->
          {more, s} = put_in_generator(ctx, landed, generator, flight.by)
          {actions ++ gone ++ more, s}

        {:player, player} ->
          at = List.keyfind(players, player, 0) |> elem(1)
          {actions ++ gone ++ [{:apply_aura, player, @holds}], put_in(landed.carrying[player], at)}

        {:lands, at} ->
          {actions ++ gone ++ drop(at), landed}
      end
    end)
  end

  defp shield_down(ctx) do
    s = state(ctx)
    Logger.info("[Script] Phage Maw: the augmented shield has been destroyed", zone_id: ctx.world_id)
    mechanic(ctx, "augmented_shield", "destroyed")

    nearest = Context.players_in_range(ctx, s.anchor, 120.0) |> Enum.min_by(&Context.distance(&1.position, s.anchor), fn -> nil end)

    engage = if nearest, do: [{:hurt, :self, 1, nearest.guid}], else: []

    {[
       {:say, :self, "The augmented shield has been destroyed!"},
       {:set_flags, :self, %{invulnerable: false, passive: false, stationary: false}},
       {:auto_attack, :self, true},
       {:cast, :self, @bombardment_land, :self}
     ] ++ engage, %{s | stage: :ground}}
  end

  # -- the fight ---------------------------------------------------------------------------

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx -> ground(ctx) end)
  end

  defp ground(ctx) do
    s = state(ctx)
    waves = for {at, n} <- Enum.with_index(@bomb_waves, 1), do: {:timer, {:bomb_wave, n}, at}
    {waves ++ [{:timer, :take_off, @ground_ms}], %{s | stage: :ground, wave: 0}}
  end

  @impl true
  def on_timer(:props, _data, ctx) do
    for tag <- [{:generator, 0}, {:generator, 1}, {:generator, 2}, :battery], u <- Context.spawned(ctx, tag), reduce: [] do
      acc -> acc ++ [{:set_flags, u, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, u, false}]
    end
  end

  def on_timer(:look, _data, ctx) do
    {dropped, s} = holders(ctx, %{state(ctx) | looking: false})
    {moved, s} = tanks(ctx, s)
    {again, s} = if s.carrying == %{} and s.tanks == %{}, do: {[], s}, else: look(s)
    {dropped ++ moved ++ again, s}
  end

  def on_timer({:bomb_wave, n}, _data, ctx) do
    s = state(ctx)

    if s.stage == :ground do
      {bx, by, bz} = Context.owner(ctx).position
      Logger.info("[Script] Phage Maw: Detonation Bombs (wave #{n}, #{s.bombs_per_wave})", zone_id: ctx.world_id)

      bombs =
        for _k <- 1..s.bombs_per_wave do
          a = :rand.uniform() * 2 * :math.pi()
          d = 12.0 + :rand.uniform() * 20.0
          {:spawn, @bomb, {bx + d * :math.cos(a), by, bz + d * :math.sin(a)}, %{tag: :bombs, aggro: false, faction: 1209}}
        end

      {[{:cast, :self, @detonation_bombs, :self}] ++ bombs ++ [{:timer, :bomb_setup, 300}], %{s | wave: n}}
    else
      :ok
    end
  end

  def on_timer(:bomb_setup, _data, ctx) do
    for b <- Context.spawned(ctx, :bombs), %{alive?: true, max_health: m} <- [Context.creature(ctx, b)], m != @bomb_health, reduce: [] do
      acc -> acc ++ [{:set_max_health, b, @bomb_health}, {:set_flags, b, %{passive: true, stationary: true}}, {:auto_attack, b, false}]
    end
  end

  # Ground phase over: the bombs left go off, he flies.
  def on_timer(:take_off, _data, ctx) do
    s = state(ctx)

    if s.stage == :ground do
      left = Enum.filter(Context.spawned(ctx, :bombs), &match?(%{alive?: true}, Context.creature(ctx, &1)))

      blast =
        if left == [] do
          []
        else
          mechanic(ctx, "detonation_bombs", "#{length(left)}_detonated")

          for p <- Context.players(ctx), p.alive?,
              do: {:hurt, p.guid, round((p.max_health || 1) * min(@bomb_pct * length(left), 10.0)), nil}
        end

      Logger.info("[Script] Phage Maw: takes off (Aerial Bombardment), #{length(left)} bombs detonated", zone_id: ctx.world_id)
      mechanic(ctx, "air_phase", "started")

      {[{:despawn, {:spawned, :bombs}}] ++ Enum.map(left, &{:cast, &1, @detonation, &1}) ++ blast ++
         [
           {:set_flags, :self, %{invulnerable: true, stationary: true}},
           {:auto_attack, :self, false},
           {:signal, :self, :phase, "air"},
           {:cast, :self, @aerial, :self},
           {:timer, :rocket, @rocket_every},
           {:timer, :crater, @air_ms},
           {:timer, :clear_the_air, 30_000}
         ], %{s | stage: :air, airborne_at: now(ctx)}}
    else
      :ok
    end
  end

  def on_timer(:rocket, _data, ctx) do
    if state(ctx).stage == :air do
      case Encounter.resolve_target(:random_player, ctx) do
        guid when is_integer(guid) -> [{:cast, :self, @rocket, guid}, {:timer, :rocket, @rocket_every}]
        _ -> [{:timer, :rocket, @rocket_every}]
      end
    else
      :ok
    end
  end

  def on_timer(:clear_the_air, _data, ctx) do
    if state(ctx).stage in [:air, :crater],
      do: [{:signal, :map, :challenge_failed, %{objective: 2499, why: "Clear The Air: Phage Maw airborne for 30 s"}}],
      else: :ok
  end

  # Crater: the Augmentation Candidate raises the shield.
  def on_timer(:crater, _data, ctx) do
    s = state(ctx)

    if s.stage == :air do
      carrier = pick_carrier(ctx)
      Logger.info("[Script] Phage Maw begins charging an orbital strike (Crater)", zone_id: ctx.world_id)

      shield = if carrier, do: [{:apply_aura, carrier, @candidate}, {:apply_aura, carrier, @super_shield}], else: []

      {[{:say, :self, "Phage Maw begins charging an orbital strike!"}] ++ shield ++
         [{:cast, :self, @crater, :self}, {:timer, :crater_hit, @crater_ms + 100}], %{s | stage: :crater, shield_carrier: carrier}}
    else
      :ok
    end
  end

  def on_timer(:crater_hit, _data, ctx) do
    s = state(ctx)

    if s.stage == :crater do
      safe_at = s.shield_carrier && Context.player(ctx, s.shield_carrier)

      outside =
        for p <- Context.players(ctx), p.alive?,
            safe_at == nil or not safe_at.alive? or Context.distance(p.position, safe_at.position) > @shield_radius,
            do: p

      Logger.info("[Script] Phage Maw: Crater, #{length(outside)} outside the shield", zone_id: ctx.world_id)
      mechanic(ctx, "crater", if(outside == [], do: "all_shielded", else: "#{length(outside)}_killed"))

      kills = for p <- outside, do: {:hurt, p.guid, 100_000_000, nil}

      {kills ++
         [
           {:set_flags, :self, %{invulnerable: false, stationary: false}},
           {:auto_attack, :self, true},
           {:cast, :self, @bombardment_land, :self},
           {:signal, :self, :phase, "ground"}
         ] ++ elem(ground(ctx), 0), %{s | stage: :ground, wave: 0, bombs_per_wave: 5, shield_carrier: nil, airborne_at: nil}}
    else
      :ok
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  defp pick_carrier(ctx) do
    tank = Context.tank(ctx)
    players = Enum.filter(Context.players(ctx), &(&1.alive? and &1.guid != tank))
    healer = Enum.find(players, &(&1.class in [3, 4]))

    cond do
      healer -> healer.guid
      players != [] -> Enum.random(players).guid
      true -> nil
    end
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      s = state(ctx)
      {spawns, _} = arena(s.anchor)
      gone = [{:despawn, {:spawned, :bombs}}, {:despawn, {:spawned, :battery}}] ++ for(k <- 0..2, do: {:despawn, {:spawned, {:generator, k}}})
      held = Enum.flat_map(Map.keys(s.carrying), &let_go/1) ++ for(tag <- Map.keys(s.tanks), do: {:despawn, {:spawned, tag}})

      {held ++ gone ++ spawns ++ shielded(),
       %{s | stage: :shielded, carrying: %{}, tanks: %{}, looking: false, charges: %{}, deposited: 0, delivered: MapSet.new(), wave: 0, bombs_per_wave: 4, shield_carrier: nil, airborne_at: nil}}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn _ctx -> [{:despawn, {:spawned, :bombs}}] end)
  end

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Phage Maw", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end
end

defmodule BezgelorWorld.Scripts.GeneticArchives.PlasmaStorageTank do
  @moduledoc "A Plasma Storage Tank (Creature2 53173) of Phage Maw's pull: a player walking onto it picks it up (`GeneticArchives.PhageMaw`)."
  use BezgelorWorld.Script, creature: [53_173], range: 3.0

  @impl true
  def on_enter_range(player, ctx), do: [{:signal, {:creature_id, 52_974}, :battery_touched, %{battery: ctx.owner, player: player.guid}}]
end

defmodule BezgelorWorld.Scripts.GeneticArchives.PlasmaShieldGenerator do
  @moduledoc "A Plasma Shield Generator (Creature2 53102) of Phage Maw's pull: a player carrying a battery puts it in by walking up to it (`GeneticArchives.PhageMaw`)."
  use BezgelorWorld.Script, creature: [53_102], range: 6.0

  @impl true
  def on_enter_range(player, ctx), do: [{:signal, {:creature_id, 52_974}, :generator_reached, %{generator: ctx.owner, player: player.guid}}]
end

defmodule BezgelorWorld.Scripts.GeneticArchives.ThrowPlasmaTank do
  @moduledoc "\"Throw Plasma Tank\" (Spell4 57760), the button of who holds a battery of Phage Maw's pull: the tank flies (`GeneticArchives.PhageMaw`)."
  use BezgelorWorld.Script, spell: 57_760

  @impl true
  def on_cast(player, _spell4_id, _targets, _ctx), do: [{:signal, {:creature_id, 52_974}, :tank_thrown, player}]
end
