defmodule BezgelorWorld.Scripts.SideEffects do
  @moduledoc """
  "Side Effects" (Quest2 8076 Exile, 7752 Dominion; the Abandoned Research Camp of Twilight Grove, Wilderrun; GitHub
  #3164): Researcher Anton gives up, and two Containment Specialists take him away. After two recordings of the retail quest,
  which agree to a quarter of a second:

    * 8076: Kirsti, "Let's Play WildStar [Part 100]" (2015), https://www.youtube.com/watch?v=y8lFgsju0HY&t=701
    * 7752: FlamingGnats, "Playthrough 38" (2018), https://www.youtube.com/watch?v=MjqQkQkxHg0&t=2110

  The objectives of both, by index: 0 subdue Anton (15927, 15931), 1 hand him over (18007, 14316), 2 the four Field Journal
  Pages, 3 a hidden count of them.

    * **He does not die.** The hit that would kill him ends the fight: his health is whole, "Subdue Researcher Anton" is
      done and he speaks. His name turns green and he goes down on one knee. No experience, no loot.
    * **The specialists** come with his second line, 4 s after the hit, and run to him from WorldLocation2 44986, which
      no table names and which faces him. The man speaks as they stand before him; 1.9 s later the woman's gun strikes
      Anton, and the lightning stays on him; 5.9 s after his first words the man says they will take over; 10.8 s after them
      the three are teleported out, which does "Hand over Researcher Anton".
    * **Whose they are**: each faction has its own two (Creature2 `prerequisiteIdVisibility`, Prerequisites 18
      and 19), so those of the factions
      that beat him come, hidden from the players of the other one.
    * **A page** shows its text in a window below the character and in the chat ([Datachron]), by how many the player has read.

  Designed (docs/design/designed-values.md, "Researcher Anton gives up"): when he is back (`return_ms/0`), and that a player
  who is not in the zone at the hand-over fights him again for it.

  What he cries as a fight starts, or over a player he killed, is his Creature2ActionText (970), which the client says by
  itself.
  """
  use BezgelorWorld.Script, map: 22, objectives: [15_927, 18_007, 15_931, 14_316]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  @quests [8076, 7752]
  @subdue [15_927, 15_931]
  @hand_over [18_007, 14_316]
  @pages_step 2

  @anton 58_772
  # Where he was captured.
  @place {2082.295, -762.3344, -4318.049}
  @yaw -1.727687
  # Creature2 `factionId` of the specialists: a friend of both sides.
  @friend 219

  @dominion 166
  # The man leads, the woman has the gun.
  @specialists %{
    exile: %{man: 58_980, woman: 58_983, zap: 560_344, yes: 560_394, good: 560_393},
    dominion: %{man: 59_173, woman: 59_174, zap: 563_007, yes: 563_010, good: 563_008}
  }
  # WorldLocation2 44986.
  @from {2108.071533, -763.819519, -4341.819824}
  @run_speed 7.0
  # How far from him they stop, and how far apart they set out (m).
  @man_stops 1.0
  @woman_stops 3.2
  @apart 2.0

  @please 560_160
  @no_cure 563_479
  @cannot_move 640_268

  # After the hit.
  @friend_ms 750
  @kneel_ms 2_000
  @call_ms 4_000
  # From the man's last step to his first words, and after these.
  @speak_ms 550
  @zap_ms 1_900
  @lower_ms 4_600
  @good_ms 5_900
  @leave_ms 10_800
  @gone_ms 12_700

  @return_ms 60_000

  # Emotes 20 (kneel): he stays down until he is gone. (One who gave up takes no aura.)
  @kneel 20
  # The visuals of "Electric", what the two quests' guns do to a target (Spell4 69371 and 69511): the strike, and the
  # lightning. It stays on him until he is gone; sent by itself it lasts 4 s in the client, so it is sent again.
  @strike 34_224
  @lightning 34_225
  @lightning_ms 3_500
  # The pose of whoever fires that gun (Spell4 41093 and 69507).
  @aim 34_215
  @see_range 155.0
  # "Generic Quest Teleport": the glow on the ground, the figure in pieces, the streaks going up.
  @teleport 41_121

  # A page's text by the number of pages read.
  @pages {562_825, 562_835, 562_837, 562_842}
  @page_ms 6_000

  @doc "How long after he was taken away Anton stands in the camp again (ms)."
  def return_ms, do: @return_ms

  # The state: who gets the credit of the hand-over while he is being taken away, nil otherwise.
  @impl true
  def on_load(ctx) do
    # In place of the captured one, who would die.
    {for(%{guid: guid} <- Context.creatures(ctx, @anton), do: {:despawn, guid}) ++ [stand()], nil}
  end

  defp stand do
    {:spawn, @anton, @place,
     %{tag: :anton, yaw: @yaw, keep_height: true, experience: false, yields_at: 1}}
  end

  # The hit that would have killed him.
  @impl true
  def on_unit_yield(%{guid: guid, creature_id: @anton, credited: players}, attacker, ctx) do
    if guid in Context.spawned(ctx, :anton) do
      {[{:set_health, guid, {:pct, 100}}, say(:anton, @please)] ++
         credit(players, @subdue) ++
         [
           {:timer, :friend, @friend_ms},
           {:timer, :kneel, @kneel_ms},
           {:timer, :call, @call_ms, sides([attacker | players], ctx)}
         ], players}
    else
      :ok
    end
  end

  def on_unit_yield(_unit, _attacker, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: player}, quest, @pages_step, read, _ctx)
      when quest in @quests and read in 1..4 do
    text_id = elem(@pages, read - 1)

    [
      {:packet, player, ServerStoryPanelCustomShow.new(:center, text_id, duration_ms: @page_ms)}
    ]
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  # Who comes into the zone while he is being taken away does not see the other side's specialists either.
  @impl true
  def on_enter_zone(%{guid: guid} = player, _world_zone_id, ctx) do
    for {side, _} <- @specialists,
        side != side(player),
        who <- [:man, :woman],
        unit <- Context.spawned(ctx, {who, side}),
        not Context.hidden_from?(ctx, guid, unit),
        do: {:hide_from, guid, unit}
  end

  @impl true
  def on_timer(:friend, _data, _ctx), do: [{:set_faction, {:spawned, :anton}, @friend}]
  def on_timer(:kneel, _data, _ctx), do: [{:emote, {:spawned, :anton}, @kneel, :silent}]

  def on_timer(:call, sides, ctx) do
    case anton(ctx) do
      %{position: at} ->
        run_ms = round((Context.distance(@from, at) - @man_stops) / @run_speed * 1000)
        speak = max(run_ms, 0) + @speak_ms

        steps =
          for {step, ms} <- [
                zap: 0,
                strike: @zap_ms,
                lower: @lower_ms,
                good: @good_ms,
                leave: @leave_ms
              ],
              do: {:timer, step, speak + ms, sides}

        [say(:anton, @no_cure)] ++
          Enum.flat_map(sides, &come(&1, at, ctx)) ++ steps ++ [{:timer, :gone, speak + @gone_ms}]

      nil ->
        gone()
    end
  end

  def on_timer(:zap, sides, _ctx), do: lines(sides, :man, :zap)

  def on_timer(:strike, sides, _ctx) do
    for(side <- sides, do: {:visual_effect, {:spawned, {:woman, side}}, @aim, @see_range}) ++
      [{:visual_effect, {:spawned, :anton}, @strike, @see_range} | lightning()] ++
      lines(sides, :woman, :yes) ++ [say(:anton, @cannot_move)]
  end

  def on_timer(:lightning, _data, ctx),
    do: if(state(ctx) != nil and anton(ctx) != nil, do: lightning(), else: :ok)

  def on_timer(:lower, sides, _ctx),
    do: for(side <- sides, do: {:visual_effect_end, {:spawned, {:woman, side}}, @aim})

  def on_timer(:good, sides, _ctx), do: lines(sides, :man, :good)

  def on_timer(:leave, sides, ctx) do
    who = [:anton | for(side <- sides, one <- [:man, :woman], do: {one, side})]

    for(tag <- who, do: {:cast, {:spawned, tag}, @teleport, :self, [visual_only: true]}) ++
      credit(state(ctx) || [], @hand_over)
  end

  def on_timer(:gone, _data, _ctx), do: gone()
  def on_timer(:return, _data, ctx), do: if(anton(ctx) == nil, do: [stand()], else: :ok)
  def on_timer(_name, _data, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  # The factions of those who beat him.
  defp sides(players, ctx) do
    for(
      guid <- players,
      guid != nil,
      %{} = player <- [Context.player(ctx, guid)],
      do: side(player)
    )
    |> Enum.uniq()
  end

  defp side(%{faction: @dominion}), do: :dominion
  defp side(_player), do: :exile

  # The client does not hide the other side's two by their rows (as with the beacons of `Scripts.Housing.BlastedLandscape`):
  # `come/3` and `on_enter_zone/3` do.
  # The two set out side by side and stop one behind the other on the way to him.
  defp come(side, {x, y, z} = at, ctx) do
    {fx, fy, fz} = @from
    away = max(Context.distance({fx, y, fz}, at), 0.1)
    {dx, dz} = {(fx - x) / away, (fz - z) / away}
    yaw = :math.atan2(dx, dz)
    half = @apart / 2
    others = for p <- Context.players(ctx), side(p) != side, do: p.guid

    for {who, turn, stops} <- [{:man, 1, @man_stops}, {:woman, -1, @woman_stops}],
        tag = {who, side},
        action <-
          [
            {:spawn, @specialists[side][who], {fx + turn * half * dz, fy, fz - turn * half * dx},
             %{tag: tag, yaw: yaw}},
            {:set_flags, {:spawned, tag},
             %{passive: true, invulnerable: true, untargetable: true}},
            {:move_to, {:spawned, tag}, {x + dx * stops, y, z + dz * stops}, @run_speed}
          ] ++ for(player <- others, do: {:hide_from, player, {:spawned, tag}}),
        do: action
  end

  defp lightning do
    [
      {:visual_effect, {:spawned, :anton}, @lightning, @see_range},
      {:timer, :lightning, @lightning_ms}
    ]
  end

  defp gone do
    taken = [:anton | for(side <- [:exile, :dominion], who <- [:man, :woman], do: {who, side})]

    {for(tag <- taken, do: {:despawn, {:spawned, tag}}) ++
       [{:cancel_timer, :lightning}, {:timer, :return, @return_ms}], nil}
  end

  defp anton(ctx), do: Enum.find_value(Context.spawned(ctx, :anton), &Context.creature(ctx, &1))

  defp credit(players, objectives),
    do: for(player <- players, id <- objectives, do: {:advance_objective, player, id, 1})

  defp lines(sides, who, line),
    do: for(side <- sides, do: say({who, side}, @specialists[side][line]))

  defp say(tag, text_id), do: {:say, {:spawned, tag}, {:text_id, text_id}}
end
