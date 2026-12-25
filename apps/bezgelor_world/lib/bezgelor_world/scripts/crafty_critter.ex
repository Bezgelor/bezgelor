defmodule BezgelorWorld.Scripts.CraftyCritter do
  @moduledoc """
  "Crafty Critter" (Quest2 8910, Fool's Hope in Wilderrun, GitHub #3324): what retail's server script ran, in the order
  and at the times of a recording from the live servers (Kirsti, "Let's Play WildStar [Part 91]", 2015-03-09,
  https://www.youtube.com/watch?v=ARysIPJ9RPw&t=1186; docs/design/designed-values.md, "Crafty Critter").

  The quest's objectives, by index: 0 "Speak to Lucy Lazarin" (15998, done by walking into her ring), 1 drink the
  Bubbling Polymorph Potion (16078), 2 trigger the Explosives near the ICI operatives (15999), 3 "Return to Lucy
  Lazarin" (16000, her ring again), 4 drink the Viscous Polymorph Potion (16079), 5 trigger the second Explosives
  (16002).

    * **Lucy** says two lines at step 0, one at each potion and two at step 3.
    * **The polymorphs** are the potions' own spells: 48570 casts the splorg (47545), 48571 the rowsdower (47578). Their
      rows last until removed, and the client has a spell for the end, "Pollymorph Disguise Remove Visuals" (64864), a
      visual with no effect row, which only a server script can have cast. In the recording the splorg ends as step 3 is
      done and the rowsdower at the hand-in, both with it. Dropping the quest ends either, also one whose potion was
      half drunk (our choice). Both also end
      when the player enters combat (Spell4 `prerequisiteIdTargetPersistence`); the potion can then be drunk
      again while its step or the next is open.
    * **The operatives**, two cloaked ones at each charge, speak as the player comes near it (`Charge`). Who sees them,
      and how they fall, is the client's data: Creature2 `prerequisiteIdVisibility` (their step is active) and the
      animation priorities (knocked down while the player is under 72391 or 72393, which the charge's spell casts 500 ms
      after it goes off). They aim their rifles, as in the recording (Emotes 88, 2HGun_Ready_Aim, a pose that holds).
      Nobody can fight them (our choice: a stray area spell of another player would take them from the quest).
    * **A charge goes off** (`Detonation`): one operative's line and the explosion (the Bomb Explosion 58473, whose
      attached visual is the red ring and the fire) at once, and the step 1.2 s later, the delay of the spell's own
      Activate row. The steps are this script's (`objectives:`): done with the cast, they would take the operatives from
      view before they fall.
  """
  use BezgelorWorld.Script, map: 22, objectives: [15_999, 16_002]

  alias BezgelorWorld.Script.Context

  @quest 8910
  @completed 3
  @under_way [1, 2]

  @lucy 49_385
  @splorg 47_545
  @rowsdower 47_578
  @remove_visuals 64_864
  @explosion 58_473

  # Lucy's lines by the step that was done: {ms after it, LocalizedText}.
  @lucy_lines %{
    0 => [{0, 455_534}, {5_500, 455_547}],
    1 => [{800, 546_433}],
    3 => [{0, 455_537}, {4_000, 455_616}],
    4 => [{1_700, 447_575}]
  }

  # The charges: step, objective, the operatives' lines as the player comes near ({ms, who, text}) and the one as it
  # goes off.
  @charges %{
    49_717 => %{
      spell: 47_537,
      index: 2,
      objective: 15_999,
      near: [{0, 49_549, 449_033}, {3_000, 49_553, 449_034}],
      off: {49_549, 452_122}
    },
    58_338 => %{
      spell: 47_749,
      index: 5,
      objective: 16_002,
      near: [{0, 49_556, 449_007}, {1_000, 49_551, 449_008}],
      off: {49_556, 452_121}
    }
  }

  @operatives [49_549, 49_551, 49_553, 49_556]
  # Emotes 88 (2HGun_Ready_Aim) holds StandState 7 until it changes.
  @aim {7, 88}

  # The step each polymorph's potion does.
  @potion_steps %{@splorg => 1, @rowsdower => 4}
  # A potion's cast (2.5 s) and the delay of its Disguise row (0.5 s), with a second for a zone that runs late.
  @late_potion_ms 4_000

  # The delay of the Activate rows of 47537 and 47749 (Spell4Effects 161722, 161723).
  @done_ms 1_200
  # Its attached visuals are over after 2.8 s (a 300 ms delay and 2.5 s of fire).
  @explosion_ms 3_500

  @doc "The charge a player sets off with Spell4 `spell4_id`: `{creature_id, charge}`, or nil."
  def charge_of(spell4_id),
    do: Enum.find(@charges, fn {_id, charge} -> charge.spell == spell4_id end)

  @doc "The charge of Creature2 `creature_id`."
  def charge(creature_id), do: Map.fetch!(@charges, creature_id)

  @doc "Is the player's open step of the quest the one at `index` (the steps before it done, it not)?"
  def open_step?(ctx, player, index) do
    with 1 <- Context.quest_state(ctx, player, @quest),
         progress when is_list(progress) <- Context.quest_objectives(ctx, player, @quest),
         true <- length(progress) > index do
      Enum.all?(Enum.take(progress, index), &(&1 >= 1)) and Enum.at(progress, index) == 0
    else
      _ -> false
    end
  end

  @impl true
  def on_load(_ctx) do
    {state, emote} = @aim

    Enum.flat_map(@operatives, fn operative ->
      who = {:creature_id, operative}

      [
        {:set_flags, who,
         %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
        {:stand_state, who, state, emote, :held}
      ]
    end)
  end

  # -- Lucy, the polymorphs ------------------------------------------------------------------------

  @impl true
  def on_objective_update(%{guid: player}, @quest, index, progress, ctx)
      when is_map_key(@lucy_lines, index) and progress >= 1 do
    # A player who drinks at once hears what became of it, not that it was never tested.
    ending =
      case index do
        1 -> [{:cancel_timer, {:line, player, 455_547}}]
        3 -> themselves_again(player, ctx)
        _ -> []
      end

    ending ++ Enum.flat_map(@lucy_lines[index], &line(player, @lucy, &1))
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, @completed, _old, ctx),
    do: themselves_again(player, ctx)

  # No longer running for another reason (dropped, failed). A potion half drunk can still take hold afterwards.
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new not in @under_way,
    do:
      themselves_again(player, ctx) ++
        cancel_lines(player) ++ [{:timer, {:late_potion, player}, @late_potion_ms}]

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  defp themselves_again(player, ctx, polymorphs \\ [@splorg, @rowsdower]) do
    case Enum.filter(polymorphs, &Context.has_aura?(ctx, player, &1)) do
      [] -> []
      worn -> Enum.map(worn, &{:remove_aura, player, &1}) ++ [{:visual, player, @remove_visuals}]
    end
  end

  # -- a charge goes off ---------------------------------------------------------------------------

  @impl true
  def on_signal(:charge_set_off, %{player: player, spell: spell}, ctx) do
    with {creature_id, %{index: index, objective: objective, off: {who, text}}} <-
           charge_of(spell),
         true <- open_step?(ctx, player, index),
         %{position: at} <- nearest(ctx, player, creature_id) do
      tag = {:explosion, player}

      [
        {:say, {:creature_id, who}, {:text_id, text}},
        {:spawn, @explosion, at, only_for: player, tag: tag, keep_height: true},
        {:timer, {:done, player}, @done_ms, {index, objective}},
        {:timer, {:explosion_over, player}, @explosion_ms}
      ]
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:line, _player, _text}, {who, text}, _ctx),
    do: [{:say, {:creature_id, who}, {:text_id, text}}]

  def on_timer({:done, player}, {index, objective}, ctx) do
    if open_step?(ctx, player, index),
      do: [{:advance_objective, player, objective, 1}],
      else: :ok
  end

  def on_timer({:explosion_over, player}, _data, ctx) do
    if Context.spawned(ctx, {:explosion, player}) != [],
      do: [{:despawn, {:spawned, {:explosion, player}}}],
      else: :ok
  end

  # The polymorphs of a quest that is gone, but not one drunk since it was taken again.
  def on_timer({:late_potion, player}, _data, ctx),
    do:
      themselves_again(
        player,
        ctx,
        for({spell, step} <- @potion_steps, not drunk?(ctx, player, step), do: spell)
      )

  def on_timer(_name, _data, _ctx), do: :ok

  defp drunk?(ctx, player, step) do
    Context.quest_state(ctx, player, @quest) in @under_way and
      Enum.at(Context.quest_objectives(ctx, player, @quest) || [], step, 0) >= 1
  end

  # -- helpers -------------------------------------------------------------------------------------

  @doc "The actions that have `who` say a line after `ms`, for what `player` did."
  def line(_player, who, {0, text}), do: [{:say, {:creature_id, who}, {:text_id, text}}]
  def line(player, who, {ms, text}), do: [{:timer, {:line, player, text}, ms, {who, text}}]

  defp cancel_lines(player) do
    for {_index, lines} <- @lucy_lines,
        {ms, text} <- lines,
        ms > 0,
        do: {:cancel_timer, {:line, player, text}}
  end

  defp nearest(ctx, player, creature_id) do
    with %{position: from} <- Context.player(ctx, player) do
      ctx
      |> Context.creatures(creature_id)
      |> Enum.min_by(&Context.distance(&1.position, from), fn -> nil end)
    end
  end

  defmodule Charge do
    @moduledoc """
    The two Explosives, 49717 and 58338: the operatives beside one speak as a player on its step comes near
    (`BezgelorWorld.Scripts.CraftyCritter`), once in 30 s for each player (our choice: the recording comes once).
    """
    use BezgelorWorld.Script, creature: [49_717, 58_338], range: 4.0

    alias BezgelorWorld.Script.Context
    alias BezgelorWorld.Scripts.CraftyCritter

    @again_ms 30_000

    @impl true
    def on_enter_range(%{guid: player}, ctx) do
      %{creature_id: creature_id} = Context.owner(ctx)
      %{index: index, near: lines} = CraftyCritter.charge(creature_id)
      now = Context.now(ctx)
      # (Who heard them longer ago is dropped, so the record stays small.)
      heard = Map.reject(Context.state(ctx) || %{}, fn {_player, at} -> now - at >= @again_ms end)

      if not is_map_key(heard, player) and CraftyCritter.open_step?(ctx, player, index),
        do:
          {Enum.flat_map(lines, fn {ms, who, text} ->
             CraftyCritter.line(player, who, {ms, text})
           end), Map.put(heard, player, now)},
        else: {[], heard}
    end

    # The charge goes off: what an operative has not said yet stays unsaid.
    @impl true
    def on_signal(:set_off, player, ctx) do
      %{near: lines} = CraftyCritter.charge(Context.owner(ctx).creature_id)
      for {ms, _who, text} <- lines, ms > 0, do: {:cancel_timer, {:line, player, text}}
    end

    def on_signal(_name, _data, _ctx), do: :ok

    @impl true
    def on_timer({:line, _player, _text}, {who, text}, _ctx),
      do: [{:say, {:creature_id, who}, {:text_id, text}}]
  end

  defmodule Detonation do
    @moduledoc """
    The charges' spells, 47537 and 47749, told to the charge (`BezgelorWorld.Scripts.CraftyCritter.Charge`) and to the
    quest's map script (`BezgelorWorld.Scripts.CraftyCritter`).
    """
    use BezgelorWorld.Script, spell: [47_537, 47_749]

    alias BezgelorWorld.Scripts.CraftyCritter

    @impl true
    def on_cast(player, spell4_id, _targets, _ctx) do
      {creature_id, _charge} = CraftyCritter.charge_of(spell4_id)

      [
        {:signal, {:creature_id, creature_id}, :set_off, player},
        {:signal, :map, :charge_set_off, %{player: player, spell: spell4_id}}
      ]
    end
  end
end
