defmodule BezgelorWorld.Scripts.CrowningCeremony do
  @moduledoc """
  "Attend the Crowning Ceremony" of "Crowning Ceremony" (Quest2 8759, Exile, Sylvan Glade in Celestion; GitHub #4913): what
  retail's server script ran, after a recording from the live servers (2015, https://www.youtube.com/watch?v=3DfuGzYL_cc;
  docs/design/designed-values.md, "Crowning Ceremony").

  The objectives, by index: 0 "Meet Consort Yaenna" (15674), 1 "Attend the Crowning Ceremony" (15675).

    * **Queen Myala Everstar** (34662) and **Consort Yaenna** (45250) stand in the ring of stones from the quest's acceptance,
      each player's own pair: the client's rows give them no condition, and call Myala's "Personal".
    * **The ceremony** starts with step 0: seven lines, one every 4 s. With the last, "I'm honored!", Yaenna turns to the
      player, and the confetti (45335) falls. Step 1 is done 30.5 s after step 0. Hence it is this script's (`objectives:`).
    * **After it** the client's own conditions bring Matria Yaenna (45255), who takes the quest, in the Consort's place, with
      the light, the fireworks and the flowers (`designed_scenery.json`). Myala stays until the quest is handed in.
  """
  use BezgelorWorld.Script, map: 51, objectives: [15_675]

  alias BezgelorWorld.Script.Context

  @quest 8759
  @meet 0
  @attend_objective 15_675
  @accepted 1
  @achieved 2

  @myala 34_662
  @yaenna 45_250
  @confetti 45_335

  # WorldLocation2 37128 and 37131: they face each other.
  @myala_at {2762.073, -927.484, -2319.569}
  @myala_yaw 0.0546
  @yaenna_at {2762.078, -927.093, -2323.857}
  @yaenna_yaw 3.1559

  # {ms after step 0, who, LocalizedText}
  @lines [
    {0, :myala, 416_729},
    {4_000, :myala, 417_341},
    {8_000, :yaenna, 417_338},
    {12_000, :myala, 417_342},
    {16_000, :yaenna, 417_339},
    {20_000, :myala, 417_343},
    {24_000, :yaenna, 417_340}
  ]
  @honored 417_340
  @crowned_ms 30_500

  # The state: the players whose ceremony is under way.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, state, _old, ctx)
      when state in [@accepted, @achieved],
      do: if(state == @accepted, do: cast(player, state, ctx), else: finish(player, ctx))

  # Handed in, dropped or failed.
  def on_quest_state_change(%{guid: player}, @quest, _state, _old, ctx), do: clear(player, ctx)
  def on_quest_state_change(_player, _quest, _state, _old, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: player}, @quest, @meet, progress, ctx) when progress >= 1,
    do: start(player, ctx)

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # Here with the quest in hand: they stand there again, and a ceremony that was broken off starts again.
  @impl true
  def on_enter_zone(%{guid: player}, _world_zone_id, ctx) do
    cast = cast(player, Context.quest_state(ctx, player, @quest), ctx)

    if attending?(ctx, player) do
      case start(player, ctx) do
        {actions, running} -> {cast ++ actions, running}
        :ok -> cast
      end
    else
      cast
    end
  end

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: clear(player, ctx)
  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer({:line, player, text}, who, ctx) do
    [say(player, who, text) | if(text == @honored, do: honored(player, ctx), else: [])]
  end

  def on_timer({:crowned, player}, _data, _ctx),
    do: [{:advance_objective, player, @attend_objective, 1}]

  def on_timer(_name, _data, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  defp start(player, ctx) do
    running = Context.state(ctx)

    if is_map_key(running, player) do
      :ok
    else
      lines =
        for {ms, who, text} <- @lines do
          if ms == 0,
            do: say(player, who, text),
            else: {:timer, {:line, player, text}, ms, who}
        end

      {lines ++ [{:timer, {:crowned, player}, @crowned_ms}], Map.put(running, player, true)}
    end
  end

  defp say(player, who, text), do: {:say, {:spawned, {who, player}}, {:text_id, text}}

  defp honored(player, ctx) do
    turn =
      case Context.player(ctx, player) do
        %{position: at} -> [{:face, {:spawned, {:yaenna, player}}, at}]
        nil -> []
      end

    turn ++
      [
        {:spawn, @confetti, @yaenna_at,
         only_for: player, tag: {:confetti, player}, birth: true, keep_height: true}
      ]
  end

  # Who stands in the ring for a player whose quest is in `state`, without those who are there already.
  defp cast(player, state, ctx) do
    who =
      case state do
        @accepted -> [:myala, :yaenna]
        @achieved -> [:myala]
        _ -> []
      end

    for name <- who, Context.spawned(ctx, {name, player}) == [] do
      {creature, at, yaw} = place(name)
      {:spawn, creature, at, only_for: player, tag: {name, player}, yaw: yaw}
    end
  end

  defp place(:myala), do: {@myala, @myala_at, @myala_yaw}
  defp place(:yaenna), do: {@yaenna, @yaenna_at, @yaenna_yaw}

  # The step is done: the Matria stands in the Consort's place.
  defp finish(player, ctx), do: stop(player, [:yaenna, :confetti], ctx)
  defp clear(player, ctx), do: stop(player, [:myala, :yaenna, :confetti], ctx)

  defp stop(player, who, ctx) do
    running = Context.state(ctx)

    timers =
      if is_map_key(running, player),
        do: [
          {:cancel_timer, {:crowned, player}}
          | for({ms, _, text} <- @lines, ms > 0, do: {:cancel_timer, {:line, player, text}})
        ],
        else: []

    gone =
      for name <- who,
          Context.spawned(ctx, {name, player}) != [],
          do: {:despawn, {:spawned, {name, player}}}

    {timers ++ gone, Map.delete(running, player)}
  end

  defp attending?(ctx, player),
    do:
      Context.quest_state(ctx, player, @quest) == @accepted and
        match?([met, 0 | _] when met >= 1, Context.quest_objectives(ctx, player, @quest))
end
