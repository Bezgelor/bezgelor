defmodule BezgelorWorld.Zone.Mobility do
  @moduledoc """
  Sprint and dash, as the zone instance runs them: pure decisions on a
  player's info (`info.mobility`); the instance casts and removes the spells
  they name. Evidence and designed values: docs/research/2026-10-13-sprint-and-dash.md.

  The client starts both itself and asks the server for the spell:

    * **Dash** (double-tapping a direction): the client checks the dash spell
      against its own Dash resource (Stat 9; "Dash is not ready" when short),
      fires DashCastSuccess and sends ClientDash with the direction
      (WildStar64.exe 0x14039f219). The spell is GameFormula 421 / 422 / 419 /
      420 `dataint0` for forward / back / left / right (0x14039ef50): Dash
      Forward 25295, Backward 25296, Left 25293, Right 25294, each costing 100
      Dash (vital 16) on a 250 ms cooldown. The client moves itself; the server
      casts the spell, which spends the charge.
    * **Sprint** (holding the sprint key, Shift): the client sends
      ClientSetSprintState(true) (0x1403980a0). In combat (and in some match
      types) it validates GameFormula 415 `dataint0`, Sprint 1316: +50% move
      speed, 25 Endurance (vital 5) every 250 ms, no Endurance regeneration,
      kept while Endurance is at least 25 (persistence prerequisite 38044).
      Out of combat it does so only in the Run movement mode, with GameFormula
      1227 `dataint0`, Sprint - Tier 2 80529: +50% and no cost ("Outside of
      combat, you'll constantly sprint, without tiring", text 410773). The
      server casts the same spell. Letting go sends ClientSpellStopCast for the
      sprint cast (reason 6), or ClientSetSprintState(false) when the client
      doesn't know the cast yet (0x1403981c0).
    * **Movement mode** (ClientPlayerMovementSpeedUpdate: 0 Walk, 1 Run, 2
      Sprint; the client's default is 2): out of combat in Sprint mode the
      player always sprints, so the server keeps Sprint - Tier 2 on it then;
      the client raises SprintStateUpdated for that spell only in Run mode,
      which fits: in Sprint mode its indicator already shows the sprint.
      Entering combat stops it (text 687255, "In combat, however, you will stop
      sprinting"); leaving combat in Sprint mode starts it again, and so does
      a sprint key still held from before the fight (the client sends nothing
      new then, so the server remembers the key: `state.key`).

  A ground mount's sprint follows the mode like the foot sprint (`ctx.mount_sprint?`, #1560):
  the client's mount sprint is column 3 of the same
  GameFormula rows (Mount Sprint 56476, Mount Sprint - Tier 2 80530), so Sprint mode out of
  combat and the key in Run mode cast it, and Run mode alone leaves the mount at its normal
  speed. A hoverboard has the mount sprint with its riding spells (its tests pin that), and
  sprint requests on one cast nothing; its key is remembered for its flame trail (Zone.BoardTrail). The Walatiki Temple carrier
  spells disable both: their Dash maximum modifier (-200) leaves no dash
  (`PlayerResources.clamp/2`) and they are immune to Sprint 1316.

  Actions for the instance: `{:cast, spell4_id}` (the player casts it, not
  user initiated: no global cooldown, no dismount) and `{:remove, [spell4_id]}`
  (remove the player's auras of those spells).
  """

  require Logger

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Auras

  @walk 0
  @run 1
  @sprint 2

  # ClientDash direction (NexusForever DashDirection) -> GameFormula row.
  @dash_formulas %{1 => 421, 2 => 422, 3 => 419, 4 => 420}
  @directions %{1 => :forward, 2 => :backward, 3 => :left, 4 => :right}

  # GameFormula rows with the sprint spells (dataint0 on foot, 01 hoverboard,
  # 02 spaceship, 03 mount).
  @combat_sprint_formula 415
  @free_sprint_formula 1227

  # Fallbacks if GameFormula isn't loaded (the rows' dataint0 values).
  @fallback_dash %{421 => 25_295, 422 => 25_296, 419 => 25_293, 420 => 25_294}
  @fallback_sprint %{415 => 1316, 1227 => 80_529}
  # Column 3 (a mount): Mount Sprint 56476 in combat, Mount Sprint - Tier 2 80530 out of it.
  @fallback_mount_sprint %{415 => 56_476, 1227 => 80_530}

  @type mode :: 0..2
  @type action :: {:cast, non_neg_integer()} | {:remove, [non_neg_integer()]}

  @doc "The movement modes (CodeEnumMoveSpeed)."
  def walk, do: @walk
  def run, do: @run
  def sprint, do: @sprint

  # A knocked-down player's dives, by GameFormula (`decide/4`, `:knockdown_break`).
  @fallback_dive %{479 => 28_772, 480 => 28_773, 477 => 28_770, 478 => 28_771}

  @doc "The dash spell for a ClientDash direction (1 forward, 2 back, 3 left, 4 right)."
  @spec dash_spell(integer()) :: {:ok, non_neg_integer()} | :error
  def dash_spell(direction) do
    case Map.fetch(@dash_formulas, direction) do
      {:ok, formula} -> {:ok, formula_spell(formula, @fallback_dash)}
      :error -> :error
    end
  end

  @doc "Is this one of the dives that end a knockdown (GameFormula 477 to 480: Spell4 28770 to 28773)?"
  @spec knockdown_dive?(non_neg_integer()) :: boolean()
  def knockdown_dive?(spell4_id),
    do: Enum.any?(@fallback_dive, fn {formula, _} -> formula_spell(formula, @fallback_dive) == spell4_id end)

  @doc "Sprint 1316: in combat, costs Endurance."
  def combat_sprint_spell, do: formula_spell(@combat_sprint_formula, @fallback_sprint)

  @doc "Sprint - Tier 2 80529: out of combat, free."
  def free_sprint_spell, do: formula_spell(@free_sprint_formula, @fallback_sprint)

  @doc "Mount Sprint (GameFormula 415, column 3): in combat, costs Endurance."
  def mount_combat_sprint_spell, do: formula_spell(@combat_sprint_formula, @fallback_mount_sprint, :dataint03)

  @doc "Mount Sprint - Tier 2 (GameFormula 1227, column 3): out of combat, free."
  def mount_free_sprint_spell, do: formula_spell(@free_sprint_formula, @fallback_mount_sprint, :dataint03)

  @doc """
  The sprint spells on foot (both rows' `dataint0`). The rows' other columns
  (hoverboard, spaceship, mount: Mount Sprint - Tier 2 80530 is a riding
  spell, `Zone.Mounts`) are never cast or removed here.
  """
  @spec sprint_spells() :: [non_neg_integer()]
  def sprint_spells, do: [combat_sprint_spell(), free_sprint_spell()]

  # The sprint spells a ground mount follows the movement mode with (`ctx.mount_sprint?`, #1560).
  defp mount_sprint_spells, do: [mount_combat_sprint_spell(), mount_free_sprint_spell()]
  defp all_sprint_spells, do: sprint_spells() ++ mount_sprint_spells()
  defp ride?(ctx), do: ctx[:mounted?] == true and ctx[:mount_sprint?] == true
  defp sprints_for(ctx), do: if(ride?(ctx), do: mount_sprint_spells(), else: sprint_spells())
  defp free_for(ctx), do: if(ride?(ctx), do: mount_free_sprint_spell(), else: free_sprint_spell())
  defp combat_for(ctx), do: if(ride?(ctx), do: mount_combat_sprint_spell(), else: combat_sprint_spell())

  @doc """
  Vitals whose regeneration an aura switches off: a UnitPropertyModifier on a
  ResourceRegenMultiplier with no value (Sprint 1316's effect 1923 on
  ResourceRegenMultiplier_0, 16: "Sprinting disables Endurance
  regeneration", text 456301).
  """
  @spec regen_blocked(map()) :: [non_neg_integer()]
  def regen_blocked(info) do
    for property <- valueless_properties(info),
        vital = regen_vital(property),
        vital != nil,
        uniq: true,
        do: vital
  end

  # HealthRegenMultiplier.
  @health_regen 8

  @doc """
  Does an aura stop the health the player regains out of combat: a UnitPropertyModifier on HealthRegenMultiplier (8)
  with no value? It is the only row of "Regeneration to Zero" (60876). To the Pain's drain (41137) has one, and the
  debuffs and poisons of the hazards (40192, 40375, 50276).
  """
  @spec health_regen_stopped?(map()) :: boolean()
  def health_regen_stopped?(info), do: @health_regen in valueless_properties(info)

  # The properties of the player's UnitPropertyModifier auras that have no value at all.
  defp valueless_properties(info) do
    for %{modifier: %{property: property, percentage: p, flat: f, per_level: l}} <-
          info |> Map.get(:auras, %{}) |> Map.values(),
        p == 0.0 and f == 0.0 and l == 0.0,
        do: property
  end

  defp regen_vital(property) do
    Enum.find([BezgelorWorld.Spell.Vital.endurance(), BezgelorWorld.Spell.Vital.dash(), 8, 9, 15], fn vital ->
      BezgelorWorld.Spell.Vital.regen_property(vital) == property
    end)
  end

  @doc """
  A request for player `info` in context `ctx` (`%{in_combat?, mounted?,
  dead?}`, and `now` for a knockdown break): `{info, actions}`. Requests:
  `{:dash, direction}`, `{:knockdown_break, direction}`, `{:sprint,
  pressed?}`, `{:stop_cast, cast_id}`, `{:move_speed, mode}`, `{:combat,
  in_combat?}`, `{:mount, false}` (the ride ended), `{:mount, true}` (it began).
  """
  @spec request(map(), map(), term()) :: {map(), [action()]}
  def request(info, ctx, request) do
    state = mobility(info)
    {state, actions} = decide(state, info, ctx, request)
    {Map.put(info, :mobility, state), actions}
  end

  @doc "A player's mobility state (`%{mode, held}`): its movement mode and the sprint spell it holds."
  @spec mobility(map()) :: map()
  def mobility(info), do: Map.get(info, :mobility) || %{mode: nil, held: nil, key: false}

  # -- dash --------------------------------------------------------------------

  defp decide(state, info, ctx, {:dash, direction}) do
    cond do
      ctx[:dead?] ->
        refuse(state, info, "dash", :dead)

      ctx[:mounted?] ->
        refuse(state, info, "dash", :mounted)

      true ->
        case dash_spell(direction) do
          {:ok, spell4_id} ->
            Logger.debug("[Mobility] #{guid(info)} dashes #{@directions[direction]} (spell #{spell4_id})")
            :telemetry.execute([:bezgelor, :mobility, :dash], %{count: 1}, %{direction: @directions[direction]})
            {state, [{:cast, spell4_id}]}

          :error ->
            refuse(state, info, "dash", {:direction, direction})
        end
    end
  end

  # -- knockdown break ---------------------------------------------------------

  # ClientCCStateKnockdownBreak: a knocked-down player pressed a direction. The
  # player dives that way (GameFormula 479 forward, 480 back, 477 left, 478
  # right); the dive costs a dash, and its CCStateBreak effect removes the
  # knockdown (spell_effect_overrides.json), so a dive that cannot be paid for
  # leaves the player down. The client sends nothing for a while after the
  # knockdown lands (GameFormula 614, 900 ms); the server holds it to that less
  # an allowance for latency.
  @knockdown 8
  @dive_formulas %{1 => 479, 2 => 480, 3 => 477, 4 => 478}
  @lockout_formula 614
  @lockout_ms 900
  @latency_allowance_ms 200

  defp decide(state, info, ctx, {:knockdown_break, direction}) do
    knocked = knockdowns(info, ctx[:now])

    cond do
      ctx[:dead?] ->
        refuse(state, info, "knockdown break", :dead)

      knocked == [] ->
        refuse(state, info, "knockdown break", :not_knocked_down)

      locked_out?(knocked, ctx[:now]) ->
        refuse(state, info, "knockdown break", :too_early)

      true ->
        case Map.fetch(@dive_formulas, direction) do
          {:ok, formula} ->
            spell4_id = formula_spell(formula, @fallback_dive)
            Logger.debug("[Mobility] #{guid(info)} breaks a knockdown #{@directions[direction]} (spell #{spell4_id})")
            {state, [{:cast, spell4_id}]}

          :error ->
            refuse(state, info, "knockdown break", {:direction, direction})
        end
    end
  end

  # -- sprint ------------------------------------------------------------------

  # A hoverboard's sprint key casts nothing, so its speed and Endurance stay as
  # they are: the key is remembered for the flame trail (Zone.BoardTrail).
  defp decide(state, _info, %{board?: true, dead?: false} = ctx, {:sprint, true}),
    do: {Map.put(state, :board_key, if(ctx[:in_combat?], do: :combat, else: :free)), []}

  defp decide(state, info, ctx, {:sprint, true}) do
    cond do
      ctx[:dead?] ->
        refuse(state, info, "sprint", :dead)

      ctx[:mounted?] and not ride?(ctx) ->
        refuse(state, info, "sprint", :mounted)

      true ->
        spell4_id = if ctx[:in_combat?], do: combat_for(ctx), else: free_for(ctx)
        Logger.debug("[Mobility] #{guid(info)} sprints (spell #{spell4_id}, in combat: #{ctx[:in_combat?] == true})")
        :telemetry.execute([:bezgelor, :mobility, :sprint], %{count: 1}, %{in_combat: ctx[:in_combat?] == true})
        {state |> Map.put(:held, spell4_id) |> Map.put(:key, true), [{:cast, spell4_id}]}
    end
  end

  defp decide(state, info, ctx, {:sprint, false}), do: let_go(state, info, ctx)

  # The client stops a sprint it knows of by cancelling its cast; other casts
  # are the caster's business. A cancel that names no sprint aura (the sprint
  # expired, say, from empty Endurance while the key was held) still means the
  # key is up: the cast id does not say which spell it was, so any unmatched
  # cancel clears the key (a cancel of another cast while Shift is held costs
  # only the resume after combat).
  defp decide(state, info, ctx, {:stop_cast, cast_id}) do
    sprint = MapSet.new(all_sprint_spells())

    if Enum.any?(Map.values(Map.get(info, :auras, %{})), &(&1[:cast_id] == cast_id and &1.spell4_id in sprint)),
      do: let_go(state, info, ctx),
      else: {Map.put(state, :key, false), []}
  end

  # -- movement mode -------------------------------------------------------------

  defp decide(state, info, ctx, {:move_speed, mode}) when mode in [@walk, @run, @sprint] do
    if state.mode != mode, do: Logger.debug("[Mobility] #{guid(info)} movement mode #{mode_name(mode)}")
    state = %{state | mode: mode}
    {state, mode_actions(state, info, ctx)}
  end

  defp decide(state, info, _ctx, {:move_speed, mode}), do: refuse(state, info, "movement mode", {:mode, mode})

  # -- mount ---------------------------------------------------------------------

  # The ride ended (Zone.Instance's dismount): the movement mode's sprint decision runs again, as
  # it does when the mode changes. Sprint mode out of combat sprints again; a sprint already on
  # is left alone (mode_actions checks for it). While mounted nothing is cast (mode_actions).
  # A mount sprint still on (Mount Sprint 56476, cast on the key in combat, is not one of the riding
  # spells the dismount removes) goes with the ride.
  defp decide(state, info, ctx, {:mount, false}) do
    ride = if has_any?(info, mount_sprint_spells()), do: [{:remove, mount_sprint_spells()}], else: []
    {drop_held(state, mount_sprint_spells()), ride ++ mode_actions(state, info, ctx)}
  end

  # The ride began (#1560): a ground mount sprints as the mode says, and the foot sprint ends. It ends on a vehicle its
  # pilot flies too (`ctx.flies?`), whose speed is told with the pilot's.
  defp decide(state, info, ctx, {:mount, true}) do
    off_foot? = ride?(ctx) or ctx[:flies?] == true
    foot = if off_foot? and has_any?(info, sprint_spells()), do: [{:remove, sprint_spells()}], else: []
    state = if off_foot?, do: drop_held(state, sprint_spells()), else: state
    {state, foot ++ mode_actions(state, info, ctx)}
  end

  # -- combat --------------------------------------------------------------------

  # Entering combat stops the free sprint (held or from Sprint mode); a held
  # combat sprint carries on.
  defp decide(state, info, ctx, {:combat, true}) do
    free = [free_for(ctx)]
    held = if state.held in [free_sprint_spell(), mount_free_sprint_spell()], do: nil, else: state.held
    state = if state[:board_key] == :free, do: Map.delete(state, :board_key), else: state

    if has_any?(info, free) do
      Logger.debug("[Mobility] #{guid(info)} entered combat: sprint stops")
      {%{state | held: held}, [{:remove, free}]}
    else
      {%{state | held: held}, []}
    end
  end

  defp decide(state, info, ctx, {:combat, false}), do: {state, mode_actions(state, info, Map.put(ctx, :in_combat?, false))}

  defp decide(state, info, _ctx, request), do: refuse(state, info, "request", {:unknown, request})

  # Let go of the sprint key: the held sprint ends; Sprint mode's own sprint
  # stays out of combat.
  defp let_go(state, info, ctx) do
    keep = if mode_sprint?(state, ctx), do: [free_for(ctx)], else: []
    remove = sprints_for(ctx) -- keep

    state =
      state
      |> Map.put(:held, nil)
      |> Map.put(:key, false)
      |> Map.delete(:board_key)

    cond do
      has_any?(info, remove) -> {state, [{:remove, remove}] ++ mode_actions(state, info, ctx)}
      true -> {state, mode_actions(state, info, ctx)}
    end
  end

  # Out of combat in Sprint mode, or with the sprint key still down (it was
  # held through a fight): the free sprint on (unless a sprint is already on).
  # Otherwise the free sprint off unless the key holds it.
  defp mode_actions(state, info, ctx) do
    free = free_for(ctx)

    cond do
      ctx[:dead?] or (ctx[:mounted?] and not ride?(ctx)) ->
        []

      mode_sprint?(state, ctx) or key_down_out_of_combat?(state, ctx) ->
        if has_any?(info, sprints_for(ctx)), do: [], else: [{:cast, free}]

      state.held == free ->
        []

      has_any?(info, [free]) ->
        [{:remove, [free]}]

      true ->
        []
    end
  end

  # A ground mount in a session that has not sent its mode yet counts as Sprint mode (the client's
  # default for every slot, 0x14093de2e).
  defp mode_sprint?(state, ctx) do
    (state.mode == @sprint or (state.mode == nil and ride?(ctx))) and not (ctx[:in_combat?] == true)
  end

  # The sprint key was held through a fight and is still down, in Run or Sprint mode (not Walk:
  # the client sends nothing for a key press there).
  defp key_down_out_of_combat?(state, ctx) do
    Map.get(state, :key, false) == true and state.mode in [@run, @sprint] and
      not (ctx[:in_combat?] == true)
  end

  @doc """
  Is the player sprinting as a cast's conditions mean it (Spell4Conditions bit 0x400, `Spell.Caster`)?
  Only the combat sprint on foot counts (Sprint 1316), while its aura is on the player and the sprint
  has not been let go.

  The free sprint (80529) does not: Sprint mode keeps it on a player all the time out of combat, who
  could then open no fight. Nor does any other speed buff or a dash. The client refuses such a press
  itself, by GameFormula 415's spell on the player (0x1403aff3d), and also counts the mount's combat
  sprint (56476); the server is more lenient there, as a press takes the rider off the mount first. Asking for both the aura and the hold keeps a player from being refused
  over an aura that lands just after a quick tap of the key was let go.
  """
  @spec combat_sprinting?(map()) :: boolean()
  def combat_sprinting?(info) do
    sprint = combat_sprint_spell()
    mobility(info).held == sprint and Map.get(info, :mount) == nil and has_any?(info, [sprint])
  end

  @doc "The player's sprint key is no longer down (focus lost, options, riding, death)."
  def release_key(info), do: Map.put(info, :mobility, Map.put(mobility(info), :key, false))

  defp drop_held(state, spells), do: if(state.held in spells, do: %{state | held: nil}, else: state)

  defp has_any?(info, spells) do
    spells = MapSet.new(spells)
    Enum.any?(Map.values(Map.get(info, :auras, %{})), &MapSet.member?(spells, &1.spell4_id))
  end

  defp refuse(state, info, what, reason) do
    Logger.warning("[Mobility] #{guid(info)}: #{what} refused (#{inspect(reason)})")
    {state, []}
  end

  defp guid(info), do: Map.get(info, :guid, "?")

  defp mode_name(@walk), do: "Walk"
  defp mode_name(@run), do: "Run"
  defp mode_name(@sprint), do: "Sprint"

  defp knockdowns(info, now) do
    for {_id, %{cc_state: @knockdown} = aura} <- Map.get(info, :auras, %{}),
        is_nil(now) or not Auras.expired?(aura, now),
        do: aura
  end

  # The newest knockdown's lockout.
  defp locked_out?(_knocked, nil), do: false

  defp locked_out?(knocked, now) do
    landed = knocked |> Enum.map(&Map.get(&1, :applied_at)) |> Enum.reject(&is_nil/1)
    landed != [] and now - Enum.max(landed) < lockout_ms() - @latency_allowance_ms
  end

  defp lockout_ms do
    case Store.get_game_formula(@lockout_formula) do
      {:ok, %{dataint0: ms}} when is_integer(ms) and ms > 0 -> ms
      _ -> @lockout_ms
    end
  end

  defp formula_spell(formula, fallback, column \\ :dataint0) do
    case Store.get_game_formula(formula) do
      {:ok, %{^column => id}} when is_integer(id) and id > 0 -> id
      _ -> Map.fetch!(fallback, formula)
    end
  rescue
    _ -> Map.fetch!(fallback, formula)
  end
end
