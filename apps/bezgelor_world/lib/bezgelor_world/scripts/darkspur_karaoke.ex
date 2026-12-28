defmodule BezgelorWorld.Scripts.DarkspurKaraoke do
  @moduledoc """
  "Darkspur Karaoke" (7154, Malgrave, #1407): using the Darkspur Microphone on the stage of the Speakeasy makes the
  player sing. The song is a scene (`BezgelorWorld.Cinematic.DarkspurKaraoke`) with a line every 5 s, said by the player;
  when it is over the step "Rock the Speakeasy" (13273) is done, which starts the bar brawl
  (`BezgelorData.QuestHoldouts`, 13274), and the player asks who cut the music.

  Four recordings of the released game show it. Three players sing "If I stay here with you, Earl..." and one "There's a
  Lopp chief who knows..."; the client's texts have a third, of a Granok, with a complaint of its own (428363) beside
  the other two's. Which one a player sings is drawn here: no recording tells whether it was.

  A player who uses the microphone while they sing, or whose step is done, or who has not taken the quest, does not start
  another. One who drops the quest or leaves stops, and says no more of it.
  """
  use BezgelorWorld.Script, map: 1061, objectives: [13_273]

  alias BezgelorWorld.Cinematic.DarkspurKaraoke, as: Scene
  alias BezgelorWorld.Script.Context

  @quest 7154
  @step 13_273
  @microphone 34_783
  @accepted 1
  @achieved 2
  @completed 3

  # The first line comes as the scene fades in, and each next one 5 s later, past its end.
  @first_line_ms 1_500
  @line_ms 5_000
  @who_cut_the_music 423_745
  # A client that does not say the scene is over (the packet was lost): the step is done this long after.
  @grace_ms 3_000

  @songs [
    %{scene: Scene.ThreeLines, lines: [546_899, 546_900, 546_902], complaint: 428_365},
    %{scene: Scene.FourLines, lines: [546_903, 546_904, 546_905, 546_906], complaint: 428_364},
    %{scene: Scene.FourLines, lines: [546_908, 546_910, 546_911, 546_912], complaint: 428_363}
  ]

  @doc "The songs: their scene, their lines and what the player says when nobody wants to hear it (LocalizedText ids)."
  def songs, do: @songs

  @doc "The actions of a player's song, from its start."
  def sing(player, song) do
    lines =
      for {text_id, i} <- Enum.with_index(song.lines ++ [@who_cut_the_music, song.complaint]),
          do: {:timer, {:line, player, i}, @first_line_ms + i * @line_ms, text_id}

    [{:cinematic, player, song.scene} | lines] ++
      [{:timer, {:song_over, player}, song.scene.ms() + @grace_ms, nil}]
  end

  # The state: who sings now, `%{player => scene}`.
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @microphone}, _kind, ctx) do
    s = state(ctx)

    if open?(ctx, guid) and not is_map_key(s, guid) do
      song = Enum.random(@songs)
      {sing(guid, song), Map.put(s, guid, song.scene)}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:line, player, _i}, text_id, _ctx), do: [{:say, player, {:text_id, text_id}}]
  def on_timer({:song_over, player}, _data, ctx), do: over(ctx, player)
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_cinematic_end(player, scene, ctx) when scene in [Scene.ThreeLines, Scene.FourLines],
    do: over(ctx, player)

  def on_cinematic_end(_player, _cinematic, _ctx), do: :ok

  # Dropped: what is left of the song is not said, also when the song is over (its last lines come after the scene).
  # Handed in or achieved, it goes on: a player who joins a running brawl can win it before their last line.
  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, new, _old, ctx) when new not in [@accepted, @achieved, @completed] do
    case stop(ctx, guid) do
      :ok -> lines(guid)
      stopped -> stopped
    end
  end

  def on_quest_state_change(%{guid: guid}, @quest, new, _old, ctx) when new != @accepted,
    do: stop(ctx, guid)

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx), do: stop(ctx, guid)
  def on_remove_from_map(_entity, _ctx), do: :ok

  defp over(ctx, player) do
    s = state(ctx)

    if is_map_key(s, player),
      do:
        {[{:cancel_timer, {:song_over, player}}, {:advance_objective, player, @step, 1}],
         Map.delete(s, player)},
      else: :ok
  end

  # (a line that is still to come is not said)
  defp stop(ctx, player) do
    s = state(ctx)

    if is_map_key(s, player),
      do: {[{:cancel_timer, {:song_over, player}} | lines(player)], Map.delete(s, player)},
      else: :ok
  end

  defp lines(player), do: for(i <- 0..5, do: {:cancel_timer, {:line, player, i}})

  defp open?(ctx, player),
    do:
      Context.quest_state(ctx, player, @quest) == @accepted and
        match?([0 | _], Context.quest_objectives(ctx, player, @quest))
end
