defmodule BezgelorWorld.Scripts.ProtogamesAcademy.SeekNSlaughter do
  @moduledoc """
  Seek-N-Slaughter (objective 4497; Creature2 67668 / 71203): the encounter block in
  `protogames-academy.json` (Barrage, the Homing Missile circle, the Bomb-O-Tron spawns) plus the
  interrupt armor of Barrage. One phase; he swings in melee. Research: `docs/dungeons/protogames-academy.md`,
  `docs/research/2026-10-12-protogames-academy.md`.

    * **Barrage** (8 s cast aimed at the tank; veteran 4.5 s channel; the first 15 s into the fight, each next one
      `extra.barrage_every_ms` (25 s) after the cast finishes or, when it was interrupted, from the moment his Moment
      of Opportunity starts: the tester's reference videos, 2026-12-09): the walkthrough gives him interrupt
      armor 2 and says he "is only interruptable during Barrage". The module opens 2 points of armor when
      the cast begins and closes them when it ends or is interrupted (the same shape as Octog's Shred in
      Skullcano); an interrupt that gets through cancels it. Armor taken does not come back (the encounter's
      `interrupt_armor_recharge: false`).
    * **Homing Missile**: a unit casts the 5 m circle (76282, 6 s) at one player (`hazard.cast_at`): TelegraphDamage
      14093 is placed on the cast's primary target, so the client draws it on the player and it goes where they go;
      when it fills, its chain (76287, 76304) hurts whoever stands within 5 m of them. The player carries it out of
      the group.
    * **Spawn Battlebot**: at 75%, 50% and 25% of his health (`extra.bomb_at_health`) he puts down one Bomb-O-Tron
      in place of a swing (the tester's reference videos, 2026-12-09); not on a timer. A bomb waits while he cannot act
      (Barrage, a Moment of Opportunity) and there is only ever one waiting: thresholds the group pushes him past
      meanwhile, or in one hit, are skipped, as a phase is (the tester, 2026-12-09: "going straight from 75 to 25 in
      one MoO should only spawn one bomb").
    * **Bomb-O-Tron** (`protogames-academy.json`, trash kit): appears attacking, so its fuse (the 20 s Explosion cast)
      runs from the moment it appears, whoever is near; it explodes unless it is killed first (a 200 m circle,
      knockdown); challenge 4517 is lost when one does (the map script). Only its cast bar shows: its circle is not
      drawn (`draw_telegraphs: false`), since the group has to go to it, not away. On veteran it has a Short Fuse
      instead (`Scripts.ProtogamesAcademy.BombOTron`). A wipe and his death take the bombs
      and the missile's unit away (`on_reset`, `on_death`).

  He appears out of combat, the first time and after a wipe, and waits for an ordinary pull (the map script's
  `@pulled`): someone comes within his aggro range or strikes him.

  Signals to the map script: `boss_engaged` / `boss_reset` / `boss_down` (the JSON's).
  """
  use BezgelorWorld.Script.Encounter

  alias BezgelorWorld.Script.{Context, Encounter}

  @barrage [76_262, 81_647]

  @impl true
  def on_load(ctx),
    do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], state(ctx) |> Map.put(:barrage, false) |> Map.put(:bombs_at, []) |> Map.put(:bomb_due, false)} end)

  @impl true
  # A threshold of `extra.bomb_at_health` he reaches puts down a bomb, unless one is waiting already; each counts once a
  # fight.
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      state = state(ctx)

      case Context.owner(ctx) do
        %{health_pct: pct, alive?: true} when state.phase != nil ->
          passed = for at <- args(ctx).extra["bomb_at_health"] || [], pct <= at, at not in state.bombs_at, do: at

          cond do
            passed == [] -> :ok
            state.bomb_due -> {[], %{state | bombs_at: passed ++ state.bombs_at}}
            true -> {[{:timer, :bomb, 0}], %{state | bombs_at: passed ++ state.bombs_at, bomb_due: true}}
          end

        _ ->
          :ok
      end
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx) do
    ability = Enum.at(args(ctx).abilities, index)
    result = super(name, data, ctx)

    if ability && ability.name == "Barrage" && Enum.any?(actions_of(result), &match?({:cast, :self, id, _} when id in @barrage, &1)) do
      armor = args(ctx).extra["barrage_armor"] || 2
      ms = args(ctx).extra["barrage_ms"] || 8_200

      Encounter.chain(result, ctx, fn ctx ->
        {[{:set_interrupt_armor, :self, armor}, {:timer, :barrage_end, ms}], %{state(ctx) | barrage: true}}
      end)
    else
      result
    end
  end

  # The cast is over: the next Barrage comes `extra.barrage_every_ms` later.
  def on_timer(:barrage_end, _data, ctx),
    do: {[{:set_interrupt_armor, :self, -1}] ++ next_barrage(ctx), %{state(ctx) | barrage: false}}

  # The bomb: the Spawn Battlebot ability's own actions. While he cannot act it waits (the ability's retry, under this
  # timer's name, so that it stays the one bomb waiting).
  def on_timer(:bomb, data, ctx) do
    index = Enum.find_index(args(ctx).abilities, &(&1.name == "Spawn Battlebot"))

    if index do
      result = super({:ability, index}, data, ctx)

      case Encounter.chain(result, ctx, fn _ctx -> [] end) do
        # he cannot act yet: the ability's retry, alone
        {[{:timer, {:ability, ^index}, ms}], state} ->
          {[{:timer, :bomb, ms}], %{state | bomb_due: true}}

        # the bomb is down; the thresholds, not the ability's own cadence, bring the next
        {actions, state} ->
          {Enum.reject(actions, &match?({:timer, {:ability, ^index}, _}, &1)), %{state | bomb_due: false}}
      end
    else
      {[], %{state(ctx) | bomb_due: false}}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    if state(ctx).barrage and Enum.any?(spell4_ids, &(&1 in @barrage)) do
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: args(ctx).name, mechanic: "barrage", outcome: "interrupted"})
      # (the next one `extra.barrage_every_ms` from now, as his Moment of Opportunity starts)
      {[{:cancel_timer, :barrage_end}, {:set_interrupt_armor, :self, -1}] ++ next_barrage(ctx), %{state(ctx) | barrage: false}}
    else
      :ok
    end
  end

  @impl true
  def on_evade(ctx), do: Encounter.chain(super(ctx), ctx, fn ctx -> {[], %{state(ctx) | barrage: false, bombs_at: [], bomb_due: false}} end)

  @impl true
  def on_death(killer, ctx), do: Encounter.chain(super(killer, ctx), ctx, fn ctx -> {[], %{state(ctx) | barrage: false, bombs_at: [], bomb_due: false}} end)

  defp next_barrage(ctx) do
    case Enum.find_index(args(ctx).abilities, &(&1.name == "Barrage")) do
      nil -> []
      index -> [{:timer, {:ability, index}, args(ctx).extra["barrage_every_ms"] || 25_000}]
    end
  end

  defp actions_of({actions, _state}) when is_list(actions), do: actions
  defp actions_of(actions) when is_list(actions), do: actions
  defp actions_of(_), do: []
end
