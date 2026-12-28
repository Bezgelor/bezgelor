defmodule BezgelorWorld.Scripts.DoubleAgents do
  @moduledoc """
  "Kill the Double Agent" (Quest2 5080, Exile, Whitevale; GitHub #3322): Agent Zero (20306) and Agent Lazilo (20305) at
  the secret meeting location, as recordings of the retail quest show them ([Kirsti, Let's Play WildStar Part 54,
  November 2014](https://www.youtube.com/watch?v=NuFSMnbOvRQ&t=980); docs/design/designed-values.md, Quests).

    * They stand there as friends of the Exiles, silent. A player with the kill step still to do who
      comes to the place (the 16 m of its marker, WorldLocation2 15096, 1.6 m from Zero) surprises them: Zero, Lazilo
      and Zero again speak, 4.5 s apart. At the first line both turn to the player; at the second Zero turns to Lazilo.
    * 13.5 s after the first line both turn hostile and attack. What they shout then, and as they die, is their
      Creature2ActionText, which the client says by itself.
    * The step is done when both are dead, and both come back together 40 s later
      (`BezgelorWorld.Quest.KillClusters`, `creature_respawns.json`).

  Coming to the place is what starts it. In a recording of a group (<https://www.youtube.com/watch?v=pMD7xT6GlF4&t=2363>)
  a player took the quest there and stood beside the two for 95 s without a word from them, until a member of the group rode
  in. Designed: a player who waits there for their return surprises them as both are back; the two let it be when nobody
  on the step is near at the end of the talk; and after a fight nobody won they are friends again at their places. A
  talk that a death or a fight breaks off starts again from its first line, once both are free and a player on the step
  is near.
  """
  use BezgelorWorld.Script, creature: 20_306, range: 16.0, turns: [20_305, 20_306]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.EldanInformationConstruct

  @quest 5080
  @accepted 1
  # The kill step's index (objective 7409), after "Locate the secret meeting location" (7218).
  @kill_step 1
  @lazilo 20_305
  @range 16.0
  @both [:self, {:creature_id, @lazilo}]

  # {ms after the first line, who, LocalizedText id}
  @lines [{0, :self, 352_710}, {4_500, {:creature_id, @lazilo}, 352_711}, {9_000, :self, 352_712}]
  @attack_ms 13_500
  # `$(self.visual=131)` of the lines: their gesture, a VisualEffect. A chat line would print the tag.
  @gesture 131
  @say_range 155.0
  @turn_ms 500
  # How often it is looked whether both are back, after a death or a fight nobody won.
  @back_check_ms 1_000

  # The state: `:idle` (at peace, a player who comes starts the talk), `:talking`, `:fighting`.
  @impl true
  def on_load(_ctx), do: {[], :idle}

  @impl true
  def on_enter_range(%{guid: player}, ctx) do
    if state(ctx) == :idle and on_step?(ctx, player), do: talk(ctx, player), else: :ok
  end

  # The talk goes on while both are free: a death or a fight with somebody else breaks it off.
  @impl true
  def on_timer({:line, who, text_id}, _data, ctx) do
    if back?(ctx), do: turn_to(who, text_id, ctx) ++ line(who, text_id), else: broken_off()
  end

  def on_timer(:attack, _data, ctx) do
    player = nearest(ctx)

    cond do
      not back?(ctx) -> broken_off()
      player == nil -> {stand_as_before(ctx), :idle}
      true -> {for(who <- @both, do: {:turn_foes, who, player}), :fighting}
    end
  end

  def on_timer(:back, _data, ctx) do
    cond do
      state(ctx) != :idle -> :ok
      not back?(ctx) -> wait()
      player = nearest(ctx) -> talk(ctx, player)
      true -> stand_as_before(ctx)
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # What an end of the scene leaves behind, a line still due or the attack, goes with it.
  @impl true
  def on_death(_killer, _ctx), do: {[{:cancel_timers} | wait()], :idle}

  @impl true
  def on_reset(_ctx), do: {[{:cancel_timers}, {:turn_back, :self} | wait()], :idle}

  defp broken_off, do: {[{:cancel_timers} | wait()], :idle}

  # Both have to be there and at peace: Lazilo can still be fighting, on his way home, or dead when Zero is back.
  defp back?(ctx), do: at_peace?(owner(ctx)) and at_peace?(lazilo(ctx))

  defp at_peace?(%{alive?: true, ai_state: ai_state}), do: ai_state not in [:combat, :evade]
  defp at_peace?(_unit), do: false

  defp lazilo(ctx), do: ctx |> Context.creatures(@lazilo) |> List.first()

  defp wait, do: [{:timer, :back, @back_check_ms}]

  defp talk(ctx, player) do
    if back?(ctx) do
      [{0, first, text_id} | later] = @lines

      {[{:cancel_timers} | face_player(ctx, player)] ++
         line(first, text_id) ++
         for({ms, who, id} <- later, do: {:timer, {:line, who, id}, ms}) ++
         [{:timer, :attack, @attack_ms}], :talking}
    else
      wait()
    end
  end

  # At their own height: a unit tilts to a point higher or lower (`CreatureCombat.script_face/4`).
  defp face_player(ctx, player) do
    %{position: {x, _, z}} = Context.player(ctx, player)
    %{position: {_, y, _}} = owner(ctx)
    for who <- @both, do: {:face, who, {x, y, z}, @turn_ms}
  end

  # As they stood at first, turned to each other: a talk or a fight has left them looking elsewhere.
  defp stand_as_before(ctx) do
    for %{guid: guid, spawn_position: {x, y, z}, spawn_rotation: {yaw, _, _}} <- [
          owner(ctx),
          lazilo(ctx)
        ],
        do: {:face, guid, {x - 10 * :math.sin(yaw), y, z - 10 * :math.cos(yaw)}}
  end

  # Zero turns to Lazilo, who answers him.
  defp turn_to({:creature_id, @lazilo}, _text_id, ctx) do
    for %{position: at} <- [lazilo(ctx)], do: {:face, :self, at, @turn_ms}
  end

  defp turn_to(_who, _text_id, _ctx), do: []

  defp line(who, text_id) do
    case BezgelorData.get_text(text_id) do
      {:ok, text} ->
        [
          {:visual_effect, who, @gesture, @say_range},
          {:say, who, EldanInformationConstruct.line_text(text)}
        ]

      _ ->
        []
    end
  end

  defp nearest(ctx) do
    %{position: at} = owner(ctx)

    ctx
    |> Context.players_in_range(at, @range)
    |> Enum.filter(&on_step?(ctx, &1.guid))
    |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)
    |> then(&(&1 && &1.guid))
  end

  # The walk into the place does the step before in the same moment, so that one can still be open here.
  defp on_step?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @accepted and
      Enum.at(Context.quest_objectives(ctx, player, @quest) || [], @kill_step, 0) == 0
  end

  defmodule Lazilo do
    @moduledoc "Agent Lazilo's own end of a fight nobody won: a friend again (`BezgelorWorld.Scripts.DoubleAgents`)."
    use BezgelorWorld.Script, creature: 20_305

    @impl true
    def on_reset(_ctx), do: [{:turn_back, :self}]
  end
end
