defmodule BezgelorWorld.Scripts.Skullcano.Tugga do
  @moduledoc """
  Stew-Shaman Tugga (objective 321, optional; Creature2 24493 / 24898): the
  encounter block in `skullcano.json` (phases, rotation, tuning) plus what data
  can't say. Research: `docs/dungeons/skullcano.md`, `docs/research/2026-10-12-skullcano.md`.

    * **Into the Stew**: the cast (Spell4 63303, 1.5 s, interruptible through his
      interrupt armor) roots a random player in the pot (63304: Root and no abilities,
      20 s) when it completes; an interrupt that gets through stops it. The
      quick-time break of retail is not built (the root runs its 20 s: guess).
    * **Feeding Frenzy** (75%): his interrupt armor goes to 0 (Spell4 43556) and each
      interrupt that gets through raises it by one (74841), falling back after 20 s
      without one (74842 "Remove Increased Interrupt Armor": the 20 s is a guess).
    * **Devour Flesh** (41010): cast only when a piece of Flesh of the Fallen lies on the
      floor. When the cast completes the nearest piece still there is eaten (it
      goes, he is healed by the spell, challenge 941 "Stew-Shaman Tugga's Diet" is
      lost); an interrupt that gets through saves it. A piece a player used first
      (`Skullcano.Meat`) is not his.

  Both casts act when the pipeline completes them (`on_cast_completed`, #293): a fixed
  timer a little longer than the cast left a moment in which an interrupt found no cast.

  Signals to the map script: `boss_engaged` / `boss_reset` / `boss_down` (the JSON's) and
  `meat_eaten`. Events: `encounter.mechanic`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @stew 63_303
  @stew_root 63_304
  @stew_root_ms 20_000
  @devour 41_010
  @meat 32_616
  @armor_decay_ms 20_000

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{stew: nil, rooted: nil, interrupts: 0, frenzy: false, devour: nil})}
    end)
  end

  @impl true
  def on_damaged(attacker, amount, ctx) do
    result = super(attacker, amount, ctx)

    Encounter.chain(result, ctx, fn ctx ->
      if state(ctx).phase == 2 and not state(ctx).frenzy, do: {[], %{state(ctx) | frenzy: true}}, else: :ok
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    ability = Enum.at(args(ctx).abilities, index)
    result = super(name, data, ctx)

    case ability && ability.name do
      "Into the Stew" -> Encounter.chain(result, ctx, &stew_start(&1, result))
      "Devour Flesh" -> devour(ctx, result)
      _ -> result
    end
  end

  def on_timer(:stew_free, _data, ctx) do
    s = state(ctx)
    {free(s.rooted), %{s | rooted: nil}}
  end

  def on_timer(:armor_decay, _data, ctx) do
    s = state(ctx)
    if s.frenzy, do: {[{:set_interrupt_armor, :self, 0}], %{s | interrupts: 0}}, else: :ok
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # The casts that completed: Into the Stew roots its victim, Devour Flesh eats its piece.
  @impl true
  def on_cast_completed(@stew, _hit, ctx), do: stew_go(ctx)

  def on_cast_completed(@devour, _hit, ctx) do
    s = state(ctx)

    case s.devour do
      nil -> :ok
      piece -> {eat(piece, ctx), %{s | devour: nil}}
    end
  end

  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  defp stew_go(ctx) do
    s = state(ctx)

    case s.stew do
      guid when is_integer(guid) ->
        # (Not one who slipped into the Void meanwhile: the root has no caster.)
        case Context.reached(ctx, List.wrap(Context.player(ctx, guid))) do
          [%{alive?: true}] ->
            Logger.info("[Script] Tugga: player #{guid} is rooted in the stew", zone_id: ctx.world_id)
            mechanic("into_the_stew", "rooted")
            {[{:apply_aura, guid, @stew_root}, {:timer, :stew_free, @stew_root_ms}], %{s | stew: nil, rooted: guid}}

          _ ->
            {[], %{s | stew: nil}}
        end

      _ ->
        :ok
    end
  end

  defp eat(guid, ctx) do
    case Context.creature(ctx, guid) do
      %{alive?: true} ->
        Logger.info("[Script] Tugga eats a piece of meat", zone_id: ctx.world_id)
        mechanic("devour_flesh", "eaten")
        [{:despawn, guid}, {:signal, :map, "meat_eaten", %{"boss" => "tugga"}}]

      _ ->
        # a player used it first
        mechanic("devour_flesh", "denied")
        []
    end
  end

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    s = state(ctx)
    if @stew in spell4_ids and s.stew, do: mechanic("into_the_stew", "interrupted")
    if @devour in spell4_ids and s.devour, do: mechanic("devour_flesh", "interrupted")
    s = %{s | stew: if(@stew in spell4_ids, do: nil, else: s.stew), devour: if(@devour in spell4_ids, do: nil, else: s.devour)}

    if s.frenzy do
      n = s.interrupts + 1
      {[{:set_interrupt_armor, :self, n}, {:timer, :armor_decay, @armor_decay_ms}], %{s | interrupts: n}}
    else
      {[], s}
    end
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx -> {free(state(ctx).rooted), reset(state(ctx))} end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx -> {free(state(ctx).rooted), reset(state(ctx))} end)
  end

  defp reset(s), do: %{s | stew: nil, rooted: nil, interrupts: 0, frenzy: false, devour: nil}

  defp free(guid) when is_integer(guid), do: [{:remove_aura, guid, @stew_root}, {:cancel_timer, :stew_free}]
  defp free(_), do: [{:cancel_timer, :stew_free}]

  # The Into the Stew cast the rotation just made: the victim is the cast's target.
  defp stew_start(ctx, result) do
    case Enum.find(actions_of(result), &match?({:cast, :self, @stew, _}, &1)) do
      {:cast, :self, @stew, guid} when is_integer(guid) -> {[], %{state(ctx) | stew: guid}}
      _ -> :ok
    end
  end

  # Devour Flesh needs meat on the floor: without it the cast is dropped (the rotation goes on); with it the
  # nearest piece is eaten when the cast ends.
  defp devour(ctx, result) do
    meat = for c <- Context.creatures(ctx, @meat), c.alive?, do: c

    cast? = Enum.any?(actions_of(result), &match?({:cast, :self, @devour, _}, &1))

    case {meat, owner(ctx)} do
      {[], _} ->
        without_cast(result, @devour)

      {pieces, %{position: position}} when cast? ->
        piece = Enum.min_by(pieces, &Context.distance(&1.position, position))
        Encounter.chain(result, ctx, fn ctx -> {[], %{state(ctx) | devour: piece.guid}} end)

      _ ->
        # (he is busy: the rotation tries again)
        result
    end
  end

  defp without_cast({actions, st}, spell) when is_list(actions), do: {without_cast(actions, spell), st}
  defp without_cast(actions, spell) when is_list(actions), do: Enum.reject(actions, &match?({:cast, :self, ^spell, _}, &1))
  defp without_cast(other, _spell), do: other

  defp actions_of({actions, _state}) when is_list(actions), do: actions
  defp actions_of(actions) when is_list(actions), do: actions
  defp actions_of(_), do: []

  defp mechanic(mechanic, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Stew-Shaman Tugga", mechanic: mechanic, outcome: outcome})
end

defmodule BezgelorWorld.Scripts.Skullcano.Meat do
  @moduledoc """
  Flesh of the Fallen (Creature2 32616), the meat Tugga's Meat Wave spills in the
  frenzy: a player who uses it eats it (its activate spell 36024 casts Spell4 80371
  "Feeling... full?", +15% damage dealt, and takes the meat away) and Tugga does not.
  """
  use BezgelorWorld.Script, creature: 32_616

  @impl true
  def on_load(_ctx), do: {[{:set_flags, :self, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, :self, false}], %{}}
end
