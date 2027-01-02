defmodule BezgelorWorld.Scripts.InfestationCyclopean do
  @moduledoc """
  The Cyclopean Parasite (Creature2 26833, veteran 69019), Infestation's last boss: the encounter block in
  `infestation.json` (its abilities on the generic runner) plus the two spells that the runner cannot do alone.

    * **Divide and Conquer** (Spell4 57345, cast 2 s), once, when the boss's health reaches 25 % (a community
      tester on retail; the archived page lists no such spell, so it is not in the rotation): the boss goes into the ground and three Spawnlings
      (Creature2 53325) come out of the spell's three telegraphs (TelegraphDamage 8362-8364: 6 m ahead, 6 m to
      either side; they end 2.8, 3.05 and 3.3 s after the cast begins, so the Spawnlings come 0.8, 1.05 and
      1.3 s after it is done: derived). The spell's SummonCreature rows are the engine's, but a creature with a
      script of its own leaves its summons to that script, so they never came. The boss stays in the ground,
      cannot be hurt and casts nothing until all three Spawnlings are dead (a community tester on retail); all
      timed from the cast's start, since the cast-completed hook came seconds late in a client test. It is cast
      once: casting it again to keep the boss down showed its telegraphs again (a client test).
    * **Splattering Slime** (Spell4 57008, cast 5.25 s): the slam (TelegraphDamage 8275, 10 m round the boss,
      its damage row in phases 1-9), and Splattering Slime 57129 (TelegraphDamage 8276, 8 m) three times: three
      circles in a line (retail screenshot). On retail (a community tester) it all happens within the cast: a spin,
      a step towards the target a little shorter than the circle's radius, a spin, another step, a last spin. The
      spell is multiphase (SpellPhase: phases at 2000 ms, then 375 ms apart, the last 250 ms; the spin's visual
      27350 and the Proxy row are in phases 1, 4 and 7: derived). Its own ForcedMove rows (kind 5 in phases 1 and
      7, kind 4 in phase 4) took the boss 15 m back on the server, so the circles came behind it, and listed for
      the client the kind 5 rows turned it only half a turn (client tests): they move nothing now
      (`scripted_moves`). The turns are the script's, counted in a retail video (a community tester): half a turn
      while the circle charges (no damage), then two and three quarter turns, a step forward, two and three
      quarters, a step, three and a half. In phases 1, 4 and 7 the script turns it so, lets an invisible unit
      cast 57129 where it stands, and after the first two it steps 7 m towards the target (the times designed). The encounter's leash is 200 m
      (designed): the jumps carried it past 70 m.
    * **Burrowing Assault** (Spell4 38501, cast 3 s, at a random player): multiphase, phase 1 at 2000 ms takes
      the boss into the ground and to its target (ForcedMove kind 9, no time), phase 2 at 3100 ms brings it out
      and hits 5 m round it; the circle at the target (TelegraphDamage 9298) shows until 2100 ms, the one round
      the boss (9299) from 2100 ms (derived). The server's blended move slid the boss there under its circle (a
      client test: on retail only the player's spot has one), so the row moves nothing (`scripted_moves`) and
      the script puts the boss where its target stands at 2000 ms, at once.

  Script state: `divided` (Divide and Conquer was cast this fight), `burrowed` (the Spawnlings live), `slime_from`
  (where the boss stood and faced when it began Splattering Slime).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.Expedition

  @divide 57_345
  @spawnling 53_325
  # TelegraphDamage 8362-8364: {x offset, z offset} (z ahead of the caster) and the end of each telegraph after the
  # cast begins (derived), less the 2 s cast.
  @spawnling_offsets [{{0.0, 6.0}, 800}, {{6.0, 0.0}, 1_050}, {{-6.0, 0.0}, 1_300}]
  @check_ms 1_000
  @busy_retry_ms 1_000
  @divide_at_pct 25.0

  @slime 57_008
  @slime_landing 57_129
  # The spins are the spell's phases 1, 4 and 7 (SpellPhase of 57008: 2000, 3125 and 4250 ms; the spin's visual 27350
  # and the Proxy row are in those phases: derived). The slime lands where the boss stands then; after the first two
  # it steps 7 m (under the 8 m of TelegraphDamage 8276, so the circles overlap: a community tester on retail) in
  # the ForcedMove rows' 900 ms (dataBits03: derived).
  @step 7.0
  @landing_ms [2_000, 3_125, 4_250]
  # The spins of phases 1, 4 and 7 in whole turns (a retail video, a community tester) and how long each takes; then the
  # step, before the next phase (1125 ms on): the times designed. Half a turn while the circle charges.
  @spins [2.75, 2.75, 3.5]
  @spin_ms [650, 650, 900]
  @charge_turn_ms 600
  @step_ms 450
  @burrowing 38_501
  # Burrowing Assault's phase 1 (SpellPhase of 38501: derived).
  @burrow_ms 2_000
  # Splattering Slime's cast and Divide and Conquer's (derived: Spell4 castTime).
  @divide_cast_ms 2_000
  @leash 200.0
  # The invisible unit that lands 57129, as the boss's Burrowing Assault does (Creature2 56572).
  @invisible 56_572
  @hazard_faction 691
  # (the boss's own level on normal, one above the instance's creatures; a veteran run's is the instance's)
  @normal_level 21
  @world 1232
  @landing_linger_ms 3_500

  @doc """
  Where the Spawnlings come out: the telegraphs' offsets from the boss's position and yaw, as the client places
  them (`BezgelorCore.Telegraph`: a z offset is ahead of the caster, an x offset to its side).
  """
  def spawnling_places(position, yaw) do
    for {{x_off, z_off}, _ms} <- @spawnling_offsets do
      td = %{xPositionOffset: x_off, yPositionOffset: 0.0, zPositionOffset: z_off}
      BezgelorCore.Telegraph.new(td, position, yaw).position
    end
  end

  @doc "Splattering Slime's three landings: where the boss stands, one and two steps (7 m) along `yaw`."
  def slime_landings(position, yaw), do: for(k <- 0..2, do: forward(position, yaw, @step * k))

  # Where the boss looks in the client: at its target (the client turns it, SetRotationFaceUnit, while the server's
  # own rotation stays the one it was last given); without one, that rotation.
  defp facing(ctx, %{position: p, rotation: {yaw, _, _}} = owner) do
    target = Map.get(owner, :target)
    seen = is_integer(target) && (Context.player(ctx, target) || Context.creature(ctx, target))

    case seen do
      %{position: at} when at != p -> BezgelorCore.Telegraph.angle_to(p, at)
      _ -> yaw / 1
    end
  end

  defp level(ctx) do
    case Expedition.difficulty(ctx) do
      :veteran -> Expedition.creature_level(@world, ctx)
      :normal -> @normal_level
    end
  end

  # (Spell.SupportEffects' forward: yaw 0 looks towards -z)
  defp forward({x, y, z}, yaw, distance), do: {x - :math.sin(yaw) * distance, y, z - :math.cos(yaw) * distance}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[{:set_flags, :self, %{scripted_proxies: [@slime_landing], scripted_moves: [@slime, @burrowing]}}], Map.merge(state(ctx), %{divided: false, burrowed: false, slime_from: nil})}
    end)
  end

  # Splattering Slime moves the boss 30 m each time, and a run of them took it past the encounter's leash (70 m
  # from where the fight began): it reset, health and all (a client test). The room is the leash.
  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn _ctx -> [{:set_leash, :self, @leash}] end)
  end

  # -- Divide and Conquer at 25 % ---------------------------------------------------------------------------------

  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      s = state(ctx)

      case Context.owner(ctx) do
        %{health_pct: pct, alive?: true} when pct <= @divide_at_pct ->
          if Map.get(s, :divided, false),
            do: :ok,
            else: {[{:cast, :self, @divide, :self}, {:timer, :burrow, @divide_cast_ms}], Map.put(s, :divided, true)}

        _ ->
          :ok
      end
    end)
  end

  # -- the rotation: nothing while it is in the ground; Splattering Slime remembers where it began --------------

  @impl true
  def on_timer({:ability, _index} = name, data, ctx) do
    s = state(ctx)

    if s.burrowed do
      [{:timer, name, @busy_retry_ms}]
    else
      actions = actions_of(super(name, data, ctx))

      burrow_at =
        Enum.find_value(actions, fn
          {:cast, :self, @burrowing, guid} when is_integer(guid) -> guid
          _ -> nil
        end)

      cond do
        burrow_at != nil ->
          actions ++ [{:timer, :burrow_to, @burrow_ms, burrow_at}]

        Enum.any?(actions, &match?({:cast, :self, @slime, _}, &1)) -> slime(actions, s, ctx)

        true ->
          actions
      end
    end
  end

  # -- Divide and Conquer -----------------------------------------------------------------------------------------

  def on_timer({:spawnling, k}, _data, ctx) do
    s = state(ctx)

    case {s.burrowed, Context.owner(ctx)} do
      {true, %{position: p, rotation: {yaw, _, _}}} ->
        at = Enum.at(spawnling_places(p, yaw), k)
        # (the room is their leash too: it stays in the ground until the last of them is dead)
        [
          {:spawn, @spawnling, at, %{tag: :spawnlings, level: level(ctx), aggro: true, experience: length(@spawnling_offsets)}},
          {:set_leash, {:spawned, :spawnlings}, @leash}
        ]

      _ ->
        :ok
    end
  end

  def on_timer(:spawnlings_check, _data, ctx) do
    s = state(ctx)

    cond do
      not s.burrowed ->
        :ok

      spawnlings_alive(ctx) == 0 and Context.spawned(ctx, :spawnlings) != [] ->
        Logger.info("[Script] Cyclopean Parasite: the Spawnlings are dead, it comes up", zone_id: ctx.world_id)
        mechanic(ctx, "divide_and_conquer", "spawnlings_dead")

        {[
           {:set_flags, :self, %{invulnerable: false, untargetable: false, stationary: false}},
           {:auto_attack, :self, true}
         ], %{s | burrowed: false}}

      true ->
        [{:timer, :spawnlings_check, @check_ms}]
    end
  end

  # -- Splattering Slime ------------------------------------------------------------------------------------------

  # A spin of phases 1, 4 and 7: its turns, and the slime lands at the boss's planned place (height from where it
  # stands); after the turn it steps to the next one (none after the last).
  def on_timer({:landing, k}, {{x, _y, z}, next}, ctx) do
    tag = {:slime_landing, k}

    case Context.owner(ctx) do
      %{position: {_, y, _}, alive?: true} ->
        [
          {:turn, :self, 2 * :math.pi() * Enum.at(@spins, k - 1), Enum.at(@spin_ms, k - 1)},
          {:spawn, @invisible, {x, y, z},
           %{
             tag: tag,
             count: 1,
             level: level(ctx),
             faction: @hazard_faction,
             inherit_stats: true
           }},
          {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
          {:auto_attack, {:spawned, tag}, false},
          {:cast, {:spawned, tag}, @slime_landing, {:spawned, tag}},
          {:timer, {:landing_gone, k}, @landing_linger_ms}
        ] ++ if(next, do: [{:timer, {:step, k}, Enum.at(@spin_ms, k - 1), {next, y}}], else: [])

      _ ->
        :ok
    end
  end

  def on_timer({:landing_gone, k}, _data, _ctx), do: [{:despawn, {:spawned, {:slime_landing, k}}}]

  def on_timer({:step, _k}, {{x, _, z}, y}, ctx) do
    case Context.owner(ctx) do
      %{alive?: true} -> [{:move_to, :self, {x, y, z}, @step / (@step_ms / 1000)}]
      _ -> :ok
    end
  end

  # -- Burrowing Assault ------------------------------------------------------------------------------------------

  # Phase 1: the boss is in the ground now; it is put where its target stands (at once: its circle is drawn round
  # it from 2100 ms), still facing the way it looked.
  def on_timer(:burrow_to, guid, ctx) do
    case {Context.owner(ctx), Context.player(ctx, guid)} do
      {%{alive?: true, position: {bx, _by, bz}}, %{position: {px, py, pz}}} ->
        look = {px + (px - bx), py, pz + (pz - bz)}
        [{:pose, :self, [{0, {px, py, pz}, look}]}]

      _ ->
        :ok
    end
  end

  # Divide and Conquer's cast is done (timed from its start: the cast-completed hook came seconds late in a client test).
  def on_timer(:burrow, _data, ctx) do
    s = state(ctx)

    if s.burrowed do
      :ok
    else
      Logger.info("[Script] Cyclopean Parasite: Divide and Conquer, three Spawnlings", zone_id: ctx.world_id)
      mechanic(ctx, "divide_and_conquer", "burrowed")

      spawns = for {{_off, ms}, k} <- Enum.with_index(@spawnling_offsets), do: {:timer, {:spawnling, k}, ms}

      # (not passive: a passive boss drops its threat and resets, health and all; and no `cast_range`: one that stands
      # still gives up who is beyond its spells or out of its sight, and nobody can hit it here to be kept, so it reset
      # when its last player fought the Spawnlings elsewhere. A reset brings the range back)
      {[
         {:despawn, {:spawned, :spawnlings}},
         {:set_flags, :self, %{invulnerable: true, untargetable: true, stationary: true, cast_range: nil}},
         {:auto_attack, :self, false}
       ] ++ spawns ++ [{:timer, :spawnlings_check, 2_000}], %{s | burrowed: true}}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # Splattering Slime begins: half a turn while the circle charges; the three spins are timed from the cast's start,
  # the steps go towards its target.
  defp slime(actions, s, ctx) do
    case Context.owner(ctx) do
      %{position: p} = owner ->
        yaw = facing(ctx, owner)
        landings = slime_landings(p, yaw)

        timers =
          for {{at, ms}, k} <- Enum.with_index(Enum.zip(landings, @landing_ms), 1),
              do: {:timer, {:landing, k}, ms, {at, Enum.at(landings, k)}}

        {[{:turn, :self, :math.pi(), @charge_turn_ms} | actions] ++ timers, %{s | slime_from: {p, yaw}}}

      _ ->
        actions
    end
  end

  # An interrupted cast lands nothing: Splattering Slime's landings are called off; Divide and Conquer comes again
  # with the next blow.
  @impl true
  def on_interrupted(spell4_ids, ctx) do
    s = state(ctx)

    cond do
      @slime in spell4_ids ->
        {[{:cancel_timer, {:landing, 1}}, {:cancel_timer, {:landing, 2}}, {:cancel_timer, {:landing, 3}}, {:cancel_timer, {:step, 1}},
          {:cancel_timer, {:step, 2}}],
         %{s | slime_from: nil}}

      @burrowing in spell4_ids ->
        [{:cancel_timer, :burrow_to}]

      @divide in spell4_ids and not s.burrowed ->
        {[{:cancel_timer, :burrow}], %{s | divided: false}}

      true ->
        :ok
    end
  end

  # -- the end of the fight ---------------------------------------------------------------------------------------

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {gone() ++ [{:set_flags, :self, %{invulnerable: false, untargetable: false, stationary: false}}, {:auto_attack, :self, true}],
       Map.merge(state(ctx), %{divided: false, burrowed: false, slime_from: nil})}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx -> {gone(), Map.merge(state(ctx), %{burrowed: false, slime_from: nil})} end)
  end

  defp gone, do: [{:despawn, {:spawned, :spawnlings}}, {:despawn, {:spawned, {:slime_landing, 1}}}, {:despawn, {:spawned, {:slime_landing, 2}}}, {:despawn, {:spawned, {:slime_landing, 3}}}]

  defp spawnlings_alive(ctx), do: Context.spawned(ctx, :spawnlings) |> Enum.count(&match?(%{alive?: true}, Context.creature(ctx, &1)))

  defp actions_of({actions, _state}) when is_list(actions), do: actions
  defp actions_of(actions) when is_list(actions), do: actions
  defp actions_of(_), do: []

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)

    Bezgelor.Events.emit(:encounter_mechanic, %{
      character_id: nil,
      name: "Cyclopean Parasite",
      mechanic: mechanic,
      outcome: outcome,
      world_id: ctx.world_id,
      instance_id: instance_id
    })
  end
end
