defmodule BezgelorWorld.Scripts.CaretakerShowdown do
  @moduledoc """
  "Caretaker Showdown" (Quest2 6972, Celestion, Annihilator Silo N22; GitHub #2502): the two Avatars of the Caretaker,
  what the red one sends against the player, and how the green one ends him, in the order and at the times two recordings
  of the retail quest show ([StormGundam, 2014](https://www.youtube.com/watch?v=GR-B8PhloO4), who talks to him first;
  [Checkpoint, 2014](https://www.youtube.com/watch?v=dFeWpZwsSbQ&t=1735), who shoots a Power Core first;
  docs/design/designed-values.md, Quests).

  The objectives, by index: 0 "Find the elevators" (13012), 1 "Get to Annihilator Silo N22" (12842), 2 the optional talk
  with the Augmentation Avatar (12840), 3 "Destroy the Power Cores" (12919, open with step 2), 4 the second talk with him
  (12918), 5 the talk with the Safety Avatar (13061). The three talks are this script's (`objectives:`).

    * **The Avatars** (33720 red, 33887 green; the client calls both "Personal") are the player's own (`only_for`): the red
      one stands there once the silo is reached, the green one only comes for the end. Nobody else sees or hears them.
    * **The opening** is the talk, or the first hit on a Power Core: either does step 2, and he speaks; `prepare_ms/0`
      later he speaks again.
    * **Two waves** come out of the two Construct Spawners, the clones of Tomas and Ashella first, then two N22 Blasters.
      The next one comes at the player's first hit on a core, with his second line, and `again_ms/0` after that: so a
      player who talks and leaves the cores alone has them called after 6 s and 17 s, and one who shoots first, at once and
      after 6 s. Once step 3 is done no further wave is called, and a second line still due is not said. They are ordinary
      foes, with loot and experience as recorded. The clones speak while they fight, each their own lines in turn.
    * **The Power Cores** (33721) are units of the world, shared by all who are there. Each is counted by its kill,
      once in a player's quest (its checklist bit, `QuestLog.objective_update_unless_used/5`); it stands again after a few
      seconds (`creature_respawns.json`), out of the view of who has destroyed it (its own visibility gate), so a second
      player can destroy it too.
    * **The end** (step 4): he defies the player, the Safety Avatar appears beside him, reproaches him and burns him out,
      and the step is done as his projector is gone. After the farewell the Safety Avatar goes too, and step 5 is done.

  The Datachron calls 3369, 3347 and 3348 are the server's to start (CommunicatorMessages flag 1); 3346, about the cores,
  is rung by the client itself 4 s after step 2.

  A player who leaves the world, or wakes after a death, loses the waves; while the step of the cores is open, a hit or
  talk can open the scene again. A scene of the end that was cut off starts again with the talk.
  """
  use BezgelorWorld.Script, map: 51, objectives: [12_840, 12_918, 13_061]

  alias BezgelorWorld.Script.Context

  @quest 6972
  @accepted 1

  @elevator_index 0
  @silo_index 1
  @cores_index 3
  @cores 2

  @opening 12_840
  @reckoning 12_918
  @farewell 13_061

  @red 33_720
  @green 33_887
  @spawner 33_747
  @tomas 33_786
  @ashella 33_785
  @blaster 33_788

  # The steps' own markers, WorldLocation2 25544 and 26598, with their facings: the green one looks at the red one.
  @red_at {3224.573, -880.413, -1582.49}
  @red_yaw -0.21
  @green_at {3221.363, -880.58, -1585.392}
  @green_yaw 3.98

  # On the two spawners: WorldLocation2 26044 (west) and 26043 (east), rows no table names.
  @west {3208.8, -881.5, -1580.8}
  @east {3237.5, -881.4, -1574.1}
  @pad_yaw -0.09
  @level 10

  # The spawner's own animation AP_State0_Action (3.3 s): lightning, then the flash the wave comes in with.
  @spawner_flash 16_204

  @waves [[{@tomas, @west}, {@ashella, @east}], [{@blaster, @west}, {@blaster, @east}]]

  # What a clone says, in turn: the first line, ms after its wave is called, the pause, the texts. (A recording holds the
  # first three of his and the first four of hers; that the last of each follows is read from the texts' order.)
  @clone_lines %{
    @tomas => {3_400, 8_000, [485_498, 485_499, 485_502, 485_513]},
    @ashella => {5_400, 9_000, [485_524, 485_526, 485_528, 485_536, 485_540]}
  }

  @fool 302_624
  @prepare 302_625
  @failing 302_626
  @live_on 302_627
  @mine 317_727
  @impossible 317_700
  @disappointed 305_834
  @delete 305_835
  @thanks 305_853

  @silo_call 3369
  @nefarious_call 3347
  @meet_call 3348

  # From the recordings (the chat log at a quarter of a second).
  @prepare_ms 6_000
  @again_ms 11_000
  @meet_ms 2_250
  @green_in_ms 4_000
  @disappointed_ms 7_000
  @delete_ms 13_000
  @impossible_ms 18_000
  @gone_ms 21_500
  @hologram_out_ms 6_300
  @green_out_ms 7_200
  @farewell_ms 7_750

  # Ours: from the call of a wave, with the spawners' flash, to its foes standing there.
  @arrive_ms 1_750

  # The deletion, for 5 s: the Safety Avatar reaches out (Default_Cast_Channel_05) and a green shock with its lightning sits on
  # the other's chest; 2 s in he is thrown back, his arms wide (Default_Cast_Action_01), with more lightning about him. No
  # spell of the client's is this scene: the rows are chosen by their look beside the recordings.
  @reach_out 24_166
  @shock 35_074
  @thrown_back 677
  @lightning 30_904
  # (An effect shows about half a second after it is sent.)
  @thrown_ms 1_500
  @let_go_ms 17_800
  # The hologram goes out over the projector (AP_State1_State2), then the projector goes.
  @hologram_out 782

  # A foe follows its player over the whole roof.
  @leash 150.0

  @doc false
  def prepare_ms, do: @prepare_ms
  def again_ms, do: @again_ms
  def red, do: {@red, @red_at}
  def green, do: {@green, @green_at}
  def waves, do: @waves
  def clone_lines, do: @clone_lines

  # %{player => %{left: the waves still to come, hit?: a core was hit, scene: nil | :reckoning | :farewell}}
  @impl true
  def on_load(_ctx), do: {[], %{}}

  # -- who has the Avatars --------------------------------------------------------------------------

  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx), do: stand(ctx, player)
  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: take_away(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new != @accepted,
    do: take_away(ctx, player)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # Alive again after a death: the foes of the wave that still live go; while the step of the cores is open, a hit or talk
  # can call new ones. A scene of the end goes on.
  @impl true
  def on_wake(%{guid: player}, ctx) do
    if step(ctx, player) == :cores,
      do: {end_waves(ctx, player), Map.delete(state(ctx), player)},
      else: end_waves(ctx, player)
  end

  # The Avatar whose step it is, if he does not stand there.
  defp stand(ctx, player) do
    case step(ctx, player) do
      step when step in [:cores, :reckoning] -> avatar(ctx, player, @red, @red_at, @red_yaw)
      :farewell -> avatar(ctx, player, @green, @green_at, @green_yaw)
      nil -> []
    end
  end

  # (`birth: true`: the projector comes in first, and the hologram over it)
  defp avatar(ctx, player, creature, at, yaw, opts \\ []) do
    if Context.spawned(ctx, {creature, player}) == [],
      do: [
        {:spawn, creature, at,
         [only_for: player, tag: {creature, player}, yaw: yaw, level: @level, keep_height: true] ++
           opts},
        {:set_flags, {:spawned, {creature, player}}, %{passive: true, invulnerable: true}}
      ],
      else: []
  end

  # What the player is at, or nil: before the silo, or without the quest.
  defp step(ctx, player) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         [_elevator, silo, _talk, cores, reckoning, farewell] <-
           Context.quest_objectives(ctx, player, @quest) do
      cond do
        silo < 1 -> nil
        cores < @cores -> :cores
        reckoning < 1 -> :reckoning
        farewell < 1 -> :farewell
        true -> nil
      end
    else
      _ -> nil
    end
  end

  # -- the steps ------------------------------------------------------------------------------------

  @impl true
  def on_objective_update(%{guid: player}, @quest, @elevator_index, progress, _ctx)
      when progress >= 1,
      do: [{:talking_head, player, @silo_call}]

  def on_objective_update(%{guid: player}, @quest, @silo_index, progress, ctx)
      when progress >= 1,
      do: [{:talking_head, player, @nefarious_call} | stand(ctx, player)]

  def on_objective_update(%{guid: player}, @quest, @cores_index, 1, _ctx),
    do: say(player, @red, @failing)

  def on_objective_update(%{guid: player}, @quest, @cores_index, progress, ctx)
      when progress >= @cores,
      do:
        {say(player, @red, @live_on) ++
           cancel(player, [:prepare, :again]) ++ [{:timer, {:meet, player}, @meet_ms}],
         Map.delete(state(ctx), player)}

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_activate(%{guid: player}, %{creature_id: unit, guid: guid}, :interact, ctx)
      when unit in [@red, @green] do
    if Context.spawned(ctx, {unit, player}) == [guid],
      do: talk(unit, step(ctx, player), state(ctx)[player], player, ctx),
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp talk(@red, :cores, nil, player, ctx), do: open(ctx, player, false)

  defp talk(@red, :reckoning, nil, player, ctx) do
    beats = [
      {:green_in, @green_in_ms},
      {:disappointed, @disappointed_ms},
      {:delete, @delete_ms},
      {:thrown_back, @delete_ms + @thrown_ms},
      {:let_go, @let_go_ms},
      {:impossible, @impossible_ms},
      {:gone, @gone_ms}
    ]

    {say(player, @red, @mine) ++ timers(player, beats),
     Map.put(state(ctx), player, %{left: [], hit?: true, scene: :reckoning})}
  end

  defp talk(@green, :farewell, nil, player, ctx) do
    {say(player, @green, @thanks) ++
       timers(player, [
         {:hologram_out, @hologram_out_ms},
         {:green_out, @green_out_ms},
         {:farewell, @farewell_ms}
       ]), Map.put(state(ctx), player, %{left: [], hit?: true, scene: :farewell})}
  end

  defp talk(_unit, _step, _scene, _player, _ctx), do: :ok

  # -- the waves ------------------------------------------------------------------------------------

  @impl true
  def on_signal(:core_hit, %{player: player}, ctx) do
    case {step(ctx, player), state(ctx)[player]} do
      {:cores, nil} -> open(ctx, player, true)
      {:cores, %{hit?: false} = run} -> next_wave(ctx, player, %{run | hit?: true})
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp open(ctx, player, hit?) do
    opening =
      [{:advance_objective, player, @opening, 1} | say(player, @red, @fool)] ++
        timers(player, [{:prepare, @prepare_ms}])

    run = %{left: @waves, hit?: hit?, scene: nil}

    if hit? do
      {wave, runs} = next_wave(ctx, player, run)
      {opening ++ wave, runs}
    else
      {opening, Map.put(state(ctx), player, run)}
    end
  end

  # The spawners flash, and the wave stands on them a second later.
  defp next_wave(ctx, player, %{left: [wave | left]} = run) do
    lines =
      for {unit, _at} <- wave,
          {first_ms, _pause, _texts} <- List.wrap(@clone_lines[unit]),
          do: {:timer, {:line, player, unit}, first_ms, 0}

    {[{:timer, {:arrive, player, length(left)}, @arrive_ms, wave} | burst()] ++ lines,
     Map.put(state(ctx), player, %{run | left: left})}
  end

  defp next_wave(ctx, player, run), do: {[], Map.put(state(ctx), player, run)}

  defp burst, do: [{:visual_effect, {:creature_id, @spawner}, @spawner_flash}]

  defp arrive(player, wave) do
    for {{unit, at}, n} <- Enum.with_index(wave),
        tag = {:foe, player, unit, n},
        action <- [
          {:spawn, unit, at, tag: tag, yaw: @pad_yaw, level: @level},
          {:set_leash, {:spawned, tag}, @leash},
          {:engage, {:spawned, tag}, player}
        ],
        do: action
  end

  defp foes(ctx, player) do
    for wave <- @waves,
        {{unit, _at}, n} <- Enum.with_index(wave),
        guid <- Context.spawned(ctx, {:foe, player, unit, n}),
        do: guid
  end

  # The timers of the waves go, and the foes still standing; a body is left to its decay.
  defp end_waves(ctx, player) do
    cancel(player, [:prepare, :again]) ++
      for(n <- 0..1, do: {:cancel_timer, {:arrive, player, n}}) ++
      for(unit <- [@tomas, @ashella], do: {:cancel_timer, {:line, player, unit}}) ++
      for guid <- foes(ctx, player),
          match?(%{alive?: true}, Context.creature(ctx, guid)),
          do: {:despawn, guid}
  end

  # -- timers ---------------------------------------------------------------------------------------

  @impl true
  def on_timer({:prepare, player}, _data, ctx) do
    with %{} = run <- state(ctx)[player] do
      {wave, runs} = next_wave(ctx, player, run)
      {say(player, @red, @prepare) ++ wave ++ timers(player, [{:again, @again_ms}]), runs}
    else
      _ -> :ok
    end
  end

  def on_timer({:again, player}, _data, ctx) do
    with %{} = run <- state(ctx)[player], do: next_wave(ctx, player, run), else: (_ -> :ok)
  end

  def on_timer({:arrive, player, _left}, wave, _ctx), do: arrive(player, wave)

  # A clone speaks while it fights, keeps its line while it does not, and is silent once dead. (The body of an earlier
  # clone can still lie under the tag.)
  def on_timer({:line, player, unit}, n, ctx) do
    {_first, pause, texts} = @clone_lines[unit]
    n_in_wave = if unit == @tomas, do: 0, else: 1

    living =
      for guid <- Context.spawned(ctx, {:foe, player, unit, n_in_wave}),
          %{alive?: true} = clone <- [Context.creature(ctx, guid)],
          do: clone

    case living do
      [%{guid: guid, in_combat?: true} | _] ->
        text = Enum.at(texts, rem(n, length(texts)))
        [{:say, guid, {:text_id, text}}, {:timer, {:line, player, unit}, pause, n + 1}]

      [_ | _] ->
        [{:timer, {:line, player, unit}, pause, n}]

      [] ->
        :ok
    end
  end

  def on_timer({:meet, player}, _data, _ctx), do: [{:talking_head, player, @meet_call}]

  def on_timer({:green_in, player}, _data, ctx),
    do: avatar(ctx, player, @green, @green_at, @green_yaw, birth: true)

  def on_timer({:disappointed, player}, _data, _ctx), do: say(player, @green, @disappointed)

  def on_timer({:delete, player}, _data, _ctx),
    do:
      say(player, @green, @delete) ++
        [visual(player, @green, @reach_out), visual(player, @red, @shock)]

  def on_timer({:thrown_back, player}, _data, _ctx),
    do: [visual(player, @red, @thrown_back), visual(player, @red, @lightning)]

  def on_timer({:let_go, player}, _data, _ctx),
    do: [
      {:visual_effect_end, {:spawned, {@green, player}}, @reach_out},
      {:visual_effect_end, {:spawned, {@red, player}}, @shock},
      {:visual_effect_end, {:spawned, {@red, player}}, @lightning}
    ]

  # (nothing for a death nobody fought for)
  def on_timer({:impossible, player}, _data, _ctx) do
    red = {:spawned, {@red, player}}

    say(player, @red, @impossible) ++
      [
        {:set_flags, red, %{invulnerable: false, no_loot: true, no_experience: true}},
        {:kill, red}
      ]
  end

  def on_timer({:gone, player}, _data, ctx) do
    {[{:despawn, {:spawned, {@red, player}}}, {:advance_objective, player, @reckoning, 1}] ++
       look_at(ctx, player), Map.delete(state(ctx), player)}
  end

  def on_timer({:hologram_out, player}, _data, _ctx),
    do: [visual(player, @green, @hologram_out)]

  def on_timer({:green_out, player}, _data, _ctx), do: [{:despawn, {:spawned, {@green, player}}}]

  def on_timer({:farewell, player}, _data, ctx),
    do: {[{:advance_objective, player, @farewell, 1}], Map.delete(state(ctx), player)}

  def on_timer(_name, _data, _ctx), do: :ok

  # -- helpers --------------------------------------------------------------------------------------

  defp take_away(ctx, player) do
    beats = [
      :meet,
      :green_in,
      :disappointed,
      :delete,
      :thrown_back,
      :let_go,
      :impossible,
      :gone,
      :hologram_out,
      :green_out,
      :farewell
    ]

    avatars =
      for unit <- [@red, @green],
          Context.spawned(ctx, {unit, player}) != [],
          do: {:despawn, {:spawned, {unit, player}}}

    {end_waves(ctx, player) ++ cancel(player, beats) ++ avatars, Map.delete(state(ctx), player)}
  end

  # The green Avatar turns to the player for the farewell (the point at his own height: he turns and does not tilt).
  defp look_at(ctx, player) do
    with [guid] <- Context.spawned(ctx, {@green, player}),
         %{position: {x, _, z}} <- Context.player(ctx, player) do
      {_, y, _} = @green_at
      [{:face, guid, {x, y, z}}]
    else
      _ -> []
    end
  end

  defp timers(player, beats), do: for({name, ms} <- beats, do: {:timer, {name, player}, ms})
  defp cancel(player, names), do: for(name <- names, do: {:cancel_timer, {name, player}})

  defp visual(player, unit, id), do: {:visual_effect, {:spawned, {unit, player}}, id}

  # A line in the chat and over the speaker, with the gesture its text names (`$(self.visual=17005)`), which a chat line
  # would print.
  defp say(player, unit, text_id) do
    {:ok, text} = BezgelorData.get_text(text_id)
    gestures = for [_, id] <- Regex.scan(~r/\$\(self\.visual=(\d+)\)/, text), do: id
    words = text |> String.replace(~r/\$\(self\.visual=\d+\)/, "") |> String.trim()

    [{:say, {:spawned, {unit, player}}, words}] ++
      for id <- gestures, do: visual(player, unit, String.to_integer(id))
  end
end

defmodule BezgelorWorld.Scripts.CaretakerShowdown.Core do
  @moduledoc """
  A Power Core (33721) of `BezgelorWorld.Scripts.CaretakerShowdown`: whoever hits it, with a pet or a bot too, opens the
  scene or calls the next wave.
  """
  use BezgelorWorld.Script, creature: 33_721

  alias BezgelorWorld.Zone.Pets

  @impl true
  def on_damaged(attacker, _amount, ctx),
    do: [
      {:signal, :map, :core_hit, %{player: Pets.owner(ctx.z, attacker) || attacker}}
    ]
end
