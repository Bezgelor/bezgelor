defmodule BezgelorWorld.Scripts.BloodfireBloodRitual do
  @moduledoc """
  The Bloodfire Blood Ritual (PublicEvent 96, Deradune, Bloodfire Village): "Place Skulls on Pikes" (objective 232, count
  40) at the ten Draken Pikes of Bloodfeast Spire (Creature2 9993 and 10041), and the rite that follows.

  **Seen on recordings** (March 2014 from the beta, July 2014 and October 2015 from retail, the last on the free-to-play
  client):

    * a pike takes four skulls, from anybody: ten pikes are the forty. Each skull shows on it, the fourth covers it in
      blood, and then nobody can use it;
    * a skull is used up; a Dominion character gets 20 reputation with The Deradune Watch and a count for the achievement
      "Headhunter" for it;
    * the trophy of The Bloodfeast (quest 3320) counts like a skull, takes none from the bags, and shows the client's StoryPanel 1842;
    * the fortieth skull ends the event. Some 4 s later the spire smokes and the sky over the village turns red, after
      10 s lightning strikes the spire; it clears from 23 s on, and 26 s after its end the event is there again with bare
      pikes. With it everybody in the village has Strength of the Bloodfeast (Spell4 8310, 30 min), whoever placed the
      skulls;
    * nobody speaks: a player who stood by Bloodshaman Akilos through a rite saw no line of his.

  **From the client's tables:** the skulls (VisualEffects 5555 to 5558 the animal's, 5573 to 5576 the humanoid's, each for
  one of the four attachments of the pike's model), the two looks of the pikes' and the spire's models (State0, State1)
  and the sky: ClientEvents 18 ("Deradune Bloodsky") and 26 start it in the village
  while scheduled event 37 runs (`ServerScheduledEvent`).

  The event's area and its pause are in `public_event_definitions.json`; the objective is this script's (`script_only`).
  Designed values: docs/design/designed-values.md, "Bloodfire Blood Ritual".
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorProtocol.Packets.World.{ServerScheduledEvent, ServerStoryPanelCustomShow}
  alias BezgelorWorld.Script.Context

  @event 96
  @objective 232
  @pikes [9_993, 10_041]
  @spire 10_042

  # Bloodfire Village and the WorldZones inside it.
  @village [484, 621, 1_173, 1_174, 1_357]

  @animal_skull 6_167
  @humanoid_skull 6_200
  # What a pike shows, the lowest place first.
  @animal_looks [5_555, 5_556, 5_557, 5_558]
  @humanoid_looks [5_573, 5_574, 5_575, 5_576]
  # The sound the captures list with the skulls.
  @full_sound 8_086
  @places 4

  # The Bloodfeast; its step is the trophy, its text the panel's (StoryPanel 1842: window 3, 10 s).
  @quest 3_320
  @panel_text 262_188
  @panel_window 3
  @panel_ms 10_000

  @deradune_watch 609
  @reputation 20
  @dominion 166
  # "Headhunter": 1, 10, 20, 40 and 100 skulls. "Bloodfire Revelry": the Bloodfeast begun.
  @headhunter [342, 1_897, 1_898, 1_899, 3_563]
  @revelry 346

  # StandStates that play a model's State0 and State1.
  @plain 3
  @bloody 4

  # The scheduled event whose ClientEvents turn the village's sky red.
  @bloodfeast 37
  @strength_of_the_bloodfeast 8_310
  # From the fortieth skull: the client starts the sky 1 s after it is told and fades it in and out; the spire's model takes
  # 12 s from State0 to State1 (smoke, then lightning).
  @rite_ms 2_500
  @spire_clears_ms 20_000
  @sky_clears_ms 22_000
  @again_ms 26_000

  @impl true
  def on_load(ctx) do
    pikes =
      for id <- @pikes, %{guid: guid} <- Context.creatures(ctx, id), into: %{}, do: {guid, []}

    # (State0 from the start: from it alone the client plays the change to State1, the spire's smoke before the lightning)
    {[
       {:keep_visual_effects, pikes(), []},
       {:keep_stand_state, [{:creature_id, @spire} | pikes()], @plain}
     ], %{new_state() | pikes: pikes}}
  end

  defp new_state,
    do: %{
      pikes: %{},
      open?: true,
      trophies: MapSet.new(),
      placed: MapSet.new(),
      red_sky?: false
    }

  @doc "Is the creature one of the Draken Pikes? They stay in view for who has used them."
  @spec pike?(non_neg_integer()) :: boolean()
  def pike?(creature_id), do: creature_id in @pikes

  @doc "Asked before a pike's cast: nobody uses a full one, nor any while the rite is held."
  def refuses_unit?(_player, unit, %{pikes: pikes, open?: open?}) do
    case pikes do
      %{^unit => looks} -> not open? or length(looks) >= @places
      _ -> false
    end
  end

  # The trophy's step is done by the use that puts it on the pike: that use takes no skull from the bags.
  @impl true
  def on_objective_update(%{guid: guid}, @quest, 0, progress, ctx) when progress > 0 do
    s = script_state(ctx)

    {[
       {:packet, guid,
        ServerStoryPanelCustomShow.new(@panel_window, @panel_text, duration_ms: @panel_ms)}
     ], %{s | trophies: MapSet.put(s.trophies, guid)}}
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_activate(%{guid: guid} = player, %{creature_id: id, guid: pike}, :activate, ctx)
      when id in @pikes do
    s = script_state(ctx)
    trophy? = MapSet.member?(s.trophies, guid)
    s = %{s | trophies: MapSet.delete(s.trophies, guid)}
    on_it = Map.get(s.pikes, pike, [])

    skull =
      if trophy?,
        do: :trophy,
        else: Enum.find([@animal_skull, @humanoid_skull], &Context.holds_item?(ctx, guid, &1))

    if skull != nil and s.open? and length(on_it) < @places and
         Context.public_event_running?(ctx, @event) do
      on_it = on_it ++ [look(skull, length(on_it))]
      s = %{s | pikes: Map.put(s.pikes, pike, on_it), placed: MapSet.put(s.placed, guid)}

      # (the count last: the fortieth skull ends the event, and the script hears it with this skull placed)
      {used_up(skull, guid) ++
         shown(pike, on_it) ++
         favor(player) ++ [{:public_event, :advance, @event, {@objective, 1, guid}}], s}
    else
      {[], s}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp look(@humanoid_skull, place), do: Enum.at(@humanoid_looks, place)
  defp look(_animal_or_trophy, place), do: Enum.at(@animal_looks, place)

  defp used_up(:trophy, _guid), do: []
  defp used_up(item_id, guid), do: [{:take_item, guid, item_id, 1}]

  defp shown(pike, on_it) when length(on_it) == @places,
    do: [
      {:keep_visual_effects, pike, on_it ++ [@full_sound]},
      {:keep_stand_state, pike, @bloody},
      {:keep_in_use, pike, true}
    ]

  defp shown(pike, on_it), do: [{:keep_visual_effects, pike, on_it}]

  # (The Deradune Watch and the achievements are the Dominion's: Prerequisite 18.)
  defp favor(%{guid: guid, faction: @dominion}),
    do: [
      {:give_reputation, guid, @deradune_watch, @reputation}
      | for(id <- @headhunter, do: {:award_step, guid, id})
    ]

  defp favor(_player), do: []

  @impl true
  def on_public_event_finish(@event, :success, ctx) do
    s = script_state(ctx)

    revelry =
      for guid <- s.placed,
          %{faction: @dominion} <- [Context.player(ctx, guid)],
          do: {:award, guid, @revelry}

    {[
       {:keep_in_use, pikes(), true},
       {:timer, :rite, @rite_ms},
       {:timer, :spire_clears, @spire_clears_ms},
       {:timer, :sky_clears, @sky_clears_ms},
       {:timer, :again, @again_ms}
       | revelry
     ], %{s | open?: false}}
  end

  # Stopped with no result (nobody came for long): the pikes are bare again.
  def on_public_event_finish(@event, _result, ctx), do: bare_pikes(script_state(ctx))
  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_timer(:rite, _data, ctx),
    do:
      {[{:keep_stand_state, {:creature_id, @spire}, @bloody}, sky(:players, true)],
       %{script_state(ctx) | red_sky?: true}}

  def on_timer(:spire_clears, _data, _ctx),
    do: [{:keep_stand_state, {:creature_id, @spire}, @plain}]

  def on_timer(:sky_clears, _data, ctx),
    do: {[sky(:players, false)], %{script_state(ctx) | red_sky?: false}}

  def on_timer(:again, _data, ctx) do
    {actions, s} = bare_pikes(script_state(ctx))

    {actions ++ for(guid <- village(ctx), do: {:apply_aura, guid, @strength_of_the_bloodfeast}),
     s}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Who comes to the map is told how it stands, and who leaves it under the red sky that it is over: a client keeps the event
  # it was told of on its way to other maps, and ClientEvent 26 names no zone in its condition.
  @impl true
  def on_add_to_map(%{guid: guid}, ctx), do: [sky(guid, script_state(ctx).red_sky?)]

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx),
    do: if(script_state(ctx).red_sky?, do: [sky(guid, false)], else: :ok)

  def on_remove_from_map(_unit, _ctx), do: :ok

  defp sky(who, red?),
    do: {:packet, who, %ServerScheduledEvent{event_id: @bloodfeast, ended: not red?}}

  defp bare_pikes(s) do
    {[
       {:keep_visual_effects, pikes(), []},
       {:keep_stand_state, pikes(), @plain},
       {:keep_in_use, pikes(), false}
     ],
     %{
       new_state()
       | pikes: Map.new(s.pikes, fn {guid, _} -> {guid, []} end),
         red_sky?: s.red_sky?
     }}
  end

  defp village(ctx),
    do:
      for(
        %{guid: guid} <- Context.players(ctx),
        Context.world_zone(ctx, guid) in @village,
        do: guid
      )

  defp pikes, do: for(id <- @pikes, do: {:creature_id, id})

  defp script_state(ctx), do: Context.state(ctx) || new_state()
end
