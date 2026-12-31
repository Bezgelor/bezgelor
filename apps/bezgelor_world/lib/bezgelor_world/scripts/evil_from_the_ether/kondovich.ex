defmodule BezgelorWorld.Scripts.EvilFromTheEther.Kondovich do
  @moduledoc """
  Security Chief Kondovich (Creature2 71287, veteran 71288; expedition Evil from the Ether): the encounter block in
  `evil-from-the-ether.json`, plus how his Security Sweep strikes.

  Security Sweep (Spell4 87229, a bar of 9 s) proxies a whirlwind (87230) and a slide (87232) onto him. The whirlwind's rows
  (derived, Spell4Effects): damage every 0.5 s and a knockback (87231) every second to whoever is in its 10 m circle, and a
  movement speed of 0 on himself. Cast as a plain proxy, the damage and the knockback were left as auras on the players who stood
  in the circle when it began: both went on for 9 s wherever those players went, after an interrupt too, and a
  knockback stops what its target casts (GitHub #2559, #3808). Whoever walked in later was never hit. So here:

    * the whirlwind is a field (`field: true`): each half second it strikes whoever stands in the circle then;
    * the knockback, which has a pace of its own, is cast each second at the players in the circle then (at players only,
      not at their pets);
    * he stands still for the 9 s (the ability's `stand_ms`), as his spell's own speed row says;
    * his Moment of Opportunity (88376) ends all of it: the client's rows take the whirlwind and the slide off him, and the
      field stops with them. So does a reset.

  The slide (effect type 142, VectorSlide) does nothing on this server yet.
  """
  use BezgelorWorld.Script.Encounter

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @sweep 87_229
  @whirlwind 87_230
  @knockback 87_231
  @slide 87_232
  @moment 88_376

  # The whirlwind: its duration, its circle (TelegraphDamage) and the tickTime of its knockback row.
  @whirl_ms 9_000
  @circle [2_435]
  @beat_ms 1_000

  @impl true
  def on_timer({:ability, _index} = name, data, ctx) do
    Encounter.chain(super(name, data, ctx), ctx, fn _ctx -> :ok end) |> whirl(ctx)
  end

  def on_timer(:whirl_beat, _data, ctx) do
    until = ctx.state[:whirl_until]

    # (the clock may be negative: only a time that is set counts)
    if is_integer(until) and ctx.now < until,
      do: knock_back(ctx) ++ [{:timer, :whirl_beat, @beat_ms}],
      else: :ok
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  # The Moment of Opportunity an interrupt gives has gone off: the whirlwind is over.
  # (not on the interrupt itself, when his Moment of Opportunity still waits to go off and would be stopped too)
  @impl true
  def on_cast_completed(@moment, _hit, ctx) do
    {[{:cancel_timer, :whirl_beat}, {:stop_casting, :self}, {:hold, :self, 0}],
     Map.delete(ctx.state, :whirl_until)}
  end

  def on_cast_completed(_spell4_id, _hit, _ctx), do: :ok

  # A wipe or a leash: the runner stops his timers and the zone his casts, the field with them. The whirlwind and the slide
  # on himself are taken off here: the zone clears a creature's auras when it runs home, but not when it gives up where it
  # was spawned (`Zone.Creatures.tick/4`), and he would whirl on and not move for the rest of the 9 s.
  @impl true
  def on_evade(ctx) do
    with {actions, state} <- super(ctx) do
      {actions ++ [{:remove_aura, :self, @whirlwind}, {:remove_aura, :self, @slide}],
       Map.delete(state, :whirl_until)}
    end
  end

  # The runner's sweep, its whirlwind cast apart as a field.
  defp whirl({actions, state}, ctx) do
    case Enum.split_while(actions, &(elem(&1, 0) != :cast or elem(&1, 2) != @sweep)) do
      {before, [cast | rest]} ->
        target = elem(cast, 3)
        opts = if tuple_size(cast) == 5, do: elem(cast, 4), else: []

        field =
          {:cast, :self, @whirlwind, :self,
           [field: true, skip_proxies: [@knockback]] ++ Keyword.take(opts, [:stand_ms])}

        sweep = {:cast, :self, @sweep, target, [skip_proxies: [@whirlwind]] ++ opts}

        {before ++ [sweep, field, {:timer, :whirl_beat, @beat_ms}] ++ rest,
         Map.put(state, :whirl_until, ctx.now + @whirl_ms)}

      _ ->
        {actions, state}
    end
  end

  defp knock_back(ctx) do
    case Context.owner(ctx) do
      %{position: {_, _, _} = position} = owner ->
        for p <-
              BossKit.players_inside(ctx, BossKit.shapes(@circle), position, BossKit.yaw(owner)),
            do: {:apply_aura, p.guid, @knockback, :self, keep_cast: true}

      _ ->
        []
    end
  end
end
