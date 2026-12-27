defmodule BezgelorWorld.Scripts.CovertATron do
  @moduledoc """
  The Covert-A-Tron Detection Device (Spell4 28343 "Q5074/Q5075"), the quest ability of "Bug Sweep" (5074; GitHub #3742)
  and "Spy Hunter" (5075; GitHub #3741) in Thermock Hold, Whitevale: what its RavelSignals had retail's server script do.

  From the client tables:

    * the cast takes 1 s and works round the player, on at most 10 units within 10 m (Spell4AoeTargetConstraints 116) of
      TargetGroup 2266: the ICI Surveillance Units 19965, 21524 and 21525, one for each step of 5074, and the hidden
      Snowshadow Saboteur 19899 of 5075. Its signal to the player is for a holder of 5074 (prerequisite 17509) and names 10 m,
      the one to each target for a holder of 5075 (17510);
    * its circle is wider than that (TelegraphDamage 462: 20 m). Whoever has a unit in it gets the 10 s flag 43713, and
      whoever has not gets 43720 half a second later, whose signal comes after another half: the message that nothing is
      near (text 406772). That the circle sets 43713 is our reading of these rows, and the server
      casts neither (`Quest.ZoneAbilities.scripted_proxies/1`): this script does their work;
    * who sees the hidden units: their own `prerequisiteIdVisibility` (`Zone.VisibilityGates`): a holder of the quest,
      until the step is done. Their sparks, the crouch and the mark over the head are the client's.

  From three recordings (hVUE_kVAb2I 9:46 to 14:44, pMD7xT6GlF4 25:56 to 30:26, NuFSMnbOvRQ from the start):

    * the nearest listening device in reach blows up as the cast ends, counts and goes, one for each cast;
    * three of the 18 devices were a Skittering Destructobot instead: it stands there at once, without the explosion, and
      attacks as any foe does. Its kill gives experience and loot;
    * every saboteur in reach goes up in a cloud of dust as the cast ends, and the one who fights (21599) stands in his place,
      says one of four lines and attacks. Everybody sees him and may fight him;
    * the message comes 1 s after a cast with no unit near. It also came with the first device in two recordings, both
      times one that was a Destructobot: the device was gone before the circle was looked at (inferred).

  Ours (docs/design/designed-values.md, "The Covert-A-Tron"): the share of the Destructobots, how long a saboteur or a
  Destructobot nobody fights stays, and that a device blows up for its player alone, so that two players at the same one
  can both finish.
  """
  use BezgelorWorld.Script, spell: 28_343

  alias BezgelorProtocol.Packets.World.{
    ServerCinematicComplete,
    ServerCinematicNotify,
    ServerCinematicVisualEffectAdd,
    ServerStoryPanelCustomShow
  }

  alias BezgelorWorld.Script.Context

  @bug_sweep 5074
  @spy_hunter 5075
  @bugs [19_965, 21_524, 21_525]
  @hidden_saboteur 19_899
  @saboteur 21_599
  @destructobot 19_896

  @reach_m 10.0
  @circle_m 20.0
  @flag_ms 10_000
  @nothing_near 406_772
  @message_ms 1_000

  # Small_Detonation, and Earth_DirtGroundUp_BRN: picked by eye in the client against the recordings; no table names them.
  @explosion 3888
  @dust 495
  @effect_ms 4_000

  # "Shades! ...", "I'll leave no witnesses!", "Now you die!", "But that's impossible! ..."
  @lines [185_087, 188_332, 188_333, 188_334]

  # One device in so many is a Destructobot: 3 of 18 in the recordings, few cases.
  @destructobot_share 6
  # The last signal of the saboteurs' own disguise (28938) is due after 90 s.
  @stays_ms 90_000

  @accepted BezgelorWorld.Quest.QuestLog.state(:accepted)

  @doc "Is the next device a Destructobot? `random` is `fn n -> 1..n end`."
  @spec destructobot?((pos_integer() -> pos_integer())) :: boolean()
  def destructobot?(random \\ &:rand.uniform/1), do: random.(@destructobot_share) == 1

  # `%{player => when the flag 43713 on them runs out}`
  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_cast(player, _spell4_id, _hit, ctx) do
    case Context.player(ctx, player) do
      %{position: at} -> sweep(player, at, ctx)
      nil -> :ok
    end
  end

  defp sweep(player, at, ctx) do
    seen =
      for %{creature_id: id} = unit when id in [@hidden_saboteur | @bugs] <-
            Context.creatures_in_range(ctx, at, @circle_m),
          not Context.unseen?(ctx, player, unit.guid),
          do: unit

    # A device the player has used is in view again after a new login: it is no device for them, and goes.
    {used, seen} =
      Enum.split_with(
        seen,
        &(&1.creature_id in @bugs and Context.quest_unit_counted?(ctx, player, &1.guid))
      )

    in_reach = Enum.filter(seen, &(Context.distance(&1.position, at) <= @reach_m))

    # One device a cast, the nearest: the recordings count one each time, also with more of them round the player.
    bugs =
      if on_quest?(ctx, player, @bug_sweep),
        do:
          in_reach
          |> Enum.filter(&(&1.creature_id in @bugs))
          |> Enum.sort_by(&Context.distance(&1.position, at))
          |> Enum.take(1)
          |> Enum.map(&{&1, destructobot?()}),
        else: []

    saboteurs =
      if on_quest?(ctx, player, @spy_hunter),
        do: Enum.filter(in_reach, &(&1.creature_id == @hidden_saboteur)),
        else: []

    turned = for {%{guid: guid}, true} <- bugs, do: guid

    {message, flags} =
      message(
        player,
        Enum.reject(seen, &(&1.guid in turned)),
        Context.state(ctx),
        Context.now(ctx)
      )

    {Enum.map(used, &{:spent, player, &1.guid}) ++
       Enum.flat_map(bugs, &bug(player, &1, ctx)) ++
       Enum.flat_map(saboteurs, &reveal(player, &1, ctx)) ++ message, flags}
  end

  defp on_quest?(ctx, player, quest_id),
    do: Context.quest_state(ctx, player, quest_id) == @accepted

  defp message(player, [_ | _], flags, now),
    do: {[], Map.put(live(flags, now), player, now + @flag_ms)}

  defp message(player, [], flags, now) do
    flags = live(flags, now)

    if Map.has_key?(flags, player),
      do: {[], flags},
      else: {[{:timer, {:nothing_near, player}, @message_ms, player}], flags}
  end

  defp live(flags, now), do: Map.filter(flags, fn {_player, until} -> until > now end)

  # A name for the units of one cast: those an earlier one brought to the same place may still be there.
  defp free_tag(ctx, name) do
    Enum.find_value(Stream.iterate(1, &(&1 + 1)), fn n ->
      tag = {name, n}
      if Enum.all?(Context.spawned(ctx, tag), &(Context.creature(ctx, &1) == nil)), do: tag
    end)
  end

  defp bug(player, {%{guid: guid} = bug, true}, ctx) do
    tag = free_tag(ctx, {:destructobot, guid, player})

    [
      {:spawn, @destructobot, bug.position, tag: tag, loot: true},
      {:timer, {:stays, tag}, @stays_ms, tag} | counts(player, guid)
    ]
  end

  defp bug(player, {%{guid: guid}, false}, _ctx),
    do: own_effect(player, guid, @explosion) ++ counts(player, guid)

  defp counts(player, guid), do: [{:use_unit, player, guid}, {:spent, player, guid}]

  # As `{:visual_effect, ...}`, for this player alone.
  defp own_effect(player, guid, effect) do
    [
      {:packet, player, %ServerCinematicNotify{delay: @effect_ms}},
      {:packet, player,
       %ServerCinematicVisualEffectAdd{
         visual_effect_unique_id: guid,
         visual_effect_id: effect,
         unit_id: guid
       }},
      {:packet, player, %ServerCinematicNotify{delay: @effect_ms}},
      {:packet, player, %ServerCinematicComplete{}}
    ]
  end

  defp reveal(player, %{guid: guid, position: position, rotation: rotation}, ctx) do
    tag = free_tag(ctx, {:saboteur, guid})

    [
      {:spawn, @saboteur, position, tag: tag, yaw: elem(rotation, 0), loot: true},
      {:visual_effect, {:spawned, tag}, @dust},
      {:leave, guid},
      {:say, {:spawned, tag}, {:text_id, Enum.random(@lines)}},
      {:engage, {:spawned, tag}, player},
      {:timer, {:stays, tag}, @stays_ms, tag}
    ]
  end

  @impl true
  def on_timer({:nothing_near, _}, player, _ctx),
    do: [
      {:packet, player,
       ServerStoryPanelCustomShow.new(:default, @nothing_near, duration_ms: 5_000)}
    ]

  # Nobody fights them now: they go. A body is left alone.
  def on_timer({:stays, _}, tag, ctx) do
    units =
      for guid <- Context.spawned(ctx, tag),
          %{alive?: true} = unit <- [Context.creature(ctx, guid)],
          do: unit

    cond do
      units == [] -> :ok
      Enum.any?(units, & &1.in_combat?) -> [{:timer, {:stays, tag}, @stays_ms, tag}]
      true -> Enum.map(units, &{:despawn, &1.guid})
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defmodule HiddenSaboteur do
    @moduledoc """
    The hidden Snowshadow Saboteur (19899, "Stealthed No Combat"): nobody can hurt him before he is found, and he attacks
    nobody. His see-through look comes with the unit (`BezgelorProtocol.Packets.World.ServerEntityCreate`, IsStealthed).
    """
    use BezgelorWorld.Script, creature: 19_899

    @impl true
    def on_add_to_map(_ctx), do: [{:set_flags, :self, %{untargetable: true, passive: true}}]
  end
end
