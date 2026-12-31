defmodule BezgelorWorld.Scripts.EldanDecryption do
  @moduledoc """
  "Observe the effects of the A37 Augmentor" of "Eldan Decryption" (Quest2 5918, Dominion, Leviathan's Rest in Deradune;
  GitHub #1337): what retail's server script ran, after a recording of the live game (2016,
  https://www.youtube.com/watch?v=uCEjFGrkKlc&t=1885; docs/design/designed-values.md, "Eldan Decryption").

  The objectives by index: 0 use the Inactive A37 Augmentor (8903), 1 observe its effects (9002), 2 a hidden count to 2
  (9003), which stands for the beam.

    * With step 0 the inactive machine (26254) goes, by the client's own condition, and the A37 Augmentor (26436) stands in
      its place. It hovers towards the bones, stops 5 m short of them and works on them with "Augment Skeletons" (31948) for 4 s.
    * **The bones** (26446) are the client's: they lie on the ground until the hidden count is 2 and stand from then until step
      1 is done (Prerequisites 9093 and 9092, by the player's own quest log). The spell's cast group (TargetGroup 2864) is
      the invisible 26467 alone, so that is what the beam is aimed at.
    * 2 s later the machine breaks down, and with it step 1 is done.

  The machine and the beam's target are the player's own (`only_for`): two players at the bones see a scene each.
  A player who comes to the bones with the step still to do sees the scene from its beginning.
  Nobody can fight the machine or the bones: nobody does in the recording.
  """
  use BezgelorWorld.Script, map: 22, objectives: [9002, 9003]

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @quest 5918
  @activate 0
  @observe 9002
  @beam_step 9003
  @beam_index 2

  @artemis 26_200
  @machine 26_436
  @target 26_467
  @beam 31_948

  # Where the inactive machine stands, and its facing (captured).
  @start {-5119.936, -977.4528, 40.85015}
  @facing 0.7794687
  # The bones' own place (captured; the step's marker, WorldLocation2 19699, is there too).
  @bone_pile {-5135.776, -977.4205, 57.3641}
  # It goes straight at the bones and stops 5 m short of them, about 2.6 s later (the recording).
  @beside_bones {-5132.31, -977.7, 53.76}
  @speed 7.0

  # Ms from each part of the scene to the next: it sets off, the beam, the bones stand, it breaks down.
  @off_ms 2_000
  @beam_ms 3_450
  @raised_ms 4_000
  @overload_ms 2_050

  # "You did it! I think. Wait, where's it going?"
  @where_to 238_729
  # "Augmentation of subject complete."
  @complete 228_809
  # "Scions above, did you see that? It reanimated that skeleton!"
  @reanimated 238_731
  # "Warning! Power systems failing! Overload imminent!"
  @overload 239_047

  @unhurt %{passive: true, stationary: true, invulnerable: true, untargetable: true}

  @doc "Is the player to observe the Augmentor (it is activated, and the step not done)?"
  @spec observing?(Context.t(), integer()) :: boolean()
  def observing?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == QuestLog.state(:accepted) and
      match?([activated, 0 | _] when activated > 0, Context.quest_objectives(ctx, player, @quest))
  end

  @doc "Flags of a unit of the scene: it does not fight, and nobody can hurt it."
  def unhurt, do: @unhurt

  @impl true
  def on_objective_update(%{guid: player}, @quest, @activate, progress, ctx) when progress > 0,
    do: begin(ctx, player)

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # A player came to the bones with the step still to do (`Bones`).
  @impl true
  def on_signal(:came, player, ctx),
    do: if(running?(ctx, player), do: :ok, else: begin(ctx, player))

  def on_signal(_name, _data, _ctx), do: :ok

  # Dropped, or failed.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) do
    if new in [QuestLog.state(:accepted), QuestLog.state(:achieved), QuestLog.state(:completed)],
      do: :ok,
      else: clear(ctx, player)
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: clear(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer({:scene, player}, part, ctx) do
    if observing?(ctx, player) and running?(ctx, player),
      do: part(part, player),
      else: clear(ctx, player)
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- the scene -----------------------------------------------------------------------------------

  # The hidden count goes back to 0 for a player who left in the middle of the scene: the bones lie there again.
  defp begin(ctx, player) do
    if observing?(ctx, player) do
      clear(ctx, player) ++
        if(beamed?(ctx, player), do: [{:reset_objective, player, @quest, @beam_index}], else: []) ++
        [
          {:spawn, @machine, @start, only_for: player, tag: {:machine, player}, yaw: @facing},
          {:set_flags, machine(player),
           Map.merge(@unhurt, %{no_loot: true, no_experience: true})},
          next(player, @off_ms, :off)
        ]
    else
      []
    end
  end

  defp part(:off, player) do
    [
      {:say, {:creature_id, @artemis}, {:text_id, @where_to}},
      {:move_to, machine(player), @beside_bones, @speed},
      next(player, @beam_ms, :beam)
    ]
  end

  defp part(:beam, player) do
    [
      {:spawn, @target, @bone_pile, only_for: player, tag: {:target, player}},
      {:cast, machine(player), @beam, target(player)},
      {:advance_objective, player, @beam_step, 1},
      next(player, @raised_ms, :raised)
    ]
  end

  defp part(:raised, player) do
    [
      {:advance_objective, player, @beam_step, 1},
      {:say, machine(player), {:text_id, @complete}},
      next(player, @overload_ms, :overload)
    ]
  end

  # (its wreck goes as every body does)
  defp part(:overload, player) do
    [
      {:say, {:creature_id, @artemis}, {:text_id, @reanimated}},
      {:say, machine(player), {:text_id, @overload}},
      {:advance_objective, player, @observe, 1},
      {:clear_flags, machine(player), [:invulnerable]},
      {:kill, machine(player)},
      {:despawn, target(player)}
    ]
  end

  defp next(player, ms, part), do: {:timer, {:scene, player}, ms, part}

  # -- helpers -------------------------------------------------------------------------------------

  defp machine(player), do: {:spawned, {:machine, player}}
  defp target(player), do: {:spawned, {:target, player}}

  defp clear(ctx, player) do
    gone =
      for {_, tag} = unit <- [machine(player), target(player)],
          Context.spawned(ctx, tag) != [],
          do: {:despawn, unit}

    [{:cancel_timer, {:scene, player}} | gone]
  end

  defp running?(ctx, player), do: Context.spawned(ctx, {:machine, player}) != []

  defp beamed?(ctx, player),
    do: (ctx |> Context.quest_objectives(player, @quest) |> Enum.at(@beam_index) || 0) > 0

  defmodule Bones do
    @moduledoc """
    The bone pile (Creature2 26446, one in Leviathan's Rest). Its row is a hostile Skeledroid, which fought.
    It never fights here, and it tells the scene's script of a player who comes to it with the step still to do, once their
    client has the bones (not behind the loading screen).
    """
    use BezgelorWorld.Script, creature: 26_446, range: 30.0

    alias BezgelorWorld.Script.Context
    alias BezgelorWorld.Scripts.EldanDecryption

    @look_ms 500

    @impl true
    def on_load(_ctx), do: [{:set_flags, :self, EldanDecryption.unhurt()}]

    @impl true
    def on_enter_range(%{type: :player, guid: player}, ctx), do: look(ctx, player)
    def on_enter_range(_entity, _ctx), do: :ok

    @impl true
    def on_timer({:look, player}, _data, ctx), do: look(ctx, player)
    def on_timer(_name, _data, _ctx), do: :ok

    defp look(ctx, player) do
      cond do
        not Context.in_range?(ctx, player) or not EldanDecryption.observing?(ctx, player) -> :ok
        Context.sees?(ctx, player, ctx.owner) -> [{:signal, :map, :came, player}]
        true -> [{:timer, {:look, player}, @look_ms}]
      end
    end
  end
end
